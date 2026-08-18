#!/usr/bin/env python3
"""M7a off-console protocol gate: simulated consoles against the v2
room-based relay server.  Covers, in order:

  1. hello v2 (and a v1 reject), empty lobby
  2. occupancy statuses: solo=1, forming room counts, bit7 when full/started
  3. join -> ROOM broadcasts to every member, seat order = join order;
     joining a GUEST of a forming room redirects into that room
  4. host GO -> per-seat STARTs (seat/count/seed/delay/roster); a guest's
     GO is ignored
  5. INPUT/CRC/STATE fanout to all-others, verbatim (4 players)
  6. N-way CRC log: agree path and mismatch path (4 players)
  7. join refusals: full room, started room
  8. pre-start guest leave -> reseat + ROOM rebroadcast
  9. pre-start host leave -> ROOM count 0 (dissolved) to guests
 10. started drop -> PEER_LEFT(seat, name) to every survivor + dissolve
 11. --auto-go N starts the room automatically at N members

Exit 0 = all assertions pass.  Run: python3 tools/bbnet_client_sim.py
"""
import socket
import subprocess
import sys
import time

PORT = 9139

T = dict(HELLO=0x01, LIST=0x02, LOBBY=0x03, JOIN=0x04, START=0x05,
         INPUT=0x06, CRC=0x07, STATE=0x08, RESYNC=0x09, BYE=0x0A,
         PEER_LEFT=0x0B, PING=0x0C, PONG=0x0D, ROOM=0x0E, GO=0x0F)


def frame(t, payload=b""):
    body = bytes([t]) + payload
    return bytes([len(body)]) + body


def pad(name):
    return name.encode()[:8].ljust(8, b"\0")


class Cli:
    def __init__(self, name, ver=2):
        self.s = socket.create_connection(("127.0.0.1", PORT), timeout=5)
        self.s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.buf = b""
        self.name = name
        self.send(frame(T["HELLO"], bytes([ver]) + name.encode()))

    def send(self, data):
        self.s.sendall(data)

    def recv_frame(self, timeout=5):
        self.s.settimeout(timeout)
        while True:
            if self.buf and len(self.buf) >= self.buf[0] + 1:
                n = self.buf[0] + 1
                body, self.buf = self.buf[1:n], self.buf[n:]
                return body[0], body[1:]
            chunk = self.s.recv(4096)
            if not chunk:
                raise EOFError
            self.buf += chunk

    def expect(self, ftype, timeout=5):
        t, p = self.recv_frame(timeout)
        assert t == T[ftype], f"{self.name}: expected {ftype}, got ${t:02X} {p!r}"
        return p

    def drain_lobby(self):
        """Consume any queued LOBBY frames, return the last payload seen."""
        last = None
        try:
            while True:
                t, p = self.recv_frame(timeout=0.3)
                if t == T["LOBBY"]:
                    last = p
                else:
                    self.buf = frame(t, p) + self.buf   # push back
                    break
        except socket.timeout:
            pass
        return last

    def lobby(self):
        self.send(frame(T["LIST"]))
        return self.expect("LOBBY")

    def close(self):
        try:
            self.s.close()
        except OSError:
            pass


def lobby_status(payload, name):
    n = payload[0]
    for i in range(n):
        e = payload[1 + 9 * i: 1 + 9 * (i + 1)]
        if e[:8].rstrip(b"\0").decode() == name:
            return e[8]
    return None


def roster_names(raw):
    return [raw[i * 8:(i + 1) * 8].rstrip(b"\0").decode() for i in range(4)]


def start_server(*extra):
    srv = subprocess.Popen(
        [sys.executable, "server/intv_relay_server.py", "--port", str(PORT),
         *extra],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(0.4)
    return srv


def scenario_main():
    srv = start_server()
    try:
        # -- 1: hello v2 works, v1 is rejected ------------------------------
        a = Cli("ALICE")
        p = a.expect("LOBBY")
        assert p[0] == 0, f"expected empty lobby, got {p!r}"
        v1 = Cli("OLDGUY", ver=1)
        try:
            v1.recv_frame(timeout=2)
            raise AssertionError("v1 hello was not rejected")
        except (EOFError, ConnectionResetError, socket.timeout):
            pass
        v1.close()

        b = Cli("BOB"); b.expect("LOBBY")
        c = Cli("CAROL"); c.expect("LOBBY")
        d = Cli("DAVE"); d.expect("LOBBY")

        # -- 2/3: joins build a room; ROOM broadcast; occupancy -------------
        assert lobby_status(b.lobby(), "ALICE") == 1, "solo status != 1"
        b.send(frame(T["JOIN"], pad("ALICE")))
        for cli in (a, b):
            p = cli.expect("ROOM")
            assert p[0] == 2 and roster_names(p[1:33])[:2] == ["ALICE", "BOB"], \
                f"bad ROOM after first join: {p!r}"
        assert lobby_status(c.lobby(), "ALICE") == 2, "forming status != 2"
        assert lobby_status(c.lobby(), "BOB") == 2, "guest shares room status"

        # -- 3b: joining a GUEST redirects into the room --------------------
        c.send(frame(T["JOIN"], pad("BOB")))
        for cli in (a, b, c):
            p = cli.expect("ROOM")
            assert p[0] == 3 and roster_names(p[1:33])[:3] == \
                ["ALICE", "BOB", "CAROL"], f"guest-join redirect failed: {p!r}"

        d.send(frame(T["JOIN"], pad("ALICE")))
        for cli in (a, b, c, d):
            p = cli.expect("ROOM")
            assert p[0] == 4, f"bad ROOM at 4: {p!r}"

        # -- 7a: a full room is unjoinable ----------------------------------
        e = Cli("EVE"); e.expect("LOBBY")
        st = lobby_status(e.lobby(), "ALICE")
        assert st == (0x80 | 4), f"full status != $84: {st:#x}"
        e.send(frame(T["JOIN"], pad("ALICE")))
        e.expect("LOBBY")

        # -- 4: host GO -> per-seat STARTs ----------------------------------
        # (a non-host GO first: must be ignored)
        b.send(frame(T["GO"]))
        a.send(frame(T["GO"]))
        seeds = set()
        for seat, cli in enumerate((a, b, c, d)):
            p = cli.expect("START")
            assert p[0] == seat, f"seat mismatch: {p!r}"
            assert p[1] == 4, f"count mismatch: {p!r}"
            seeds.add((p[2], p[3]))
            assert p[4] >= 1, "delay missing"
            assert roster_names(p[5:37]) == ["ALICE", "BOB", "CAROL", "DAVE"], \
                f"roster mismatch: {p!r}"
        assert len(seeds) == 1, "seed differed between seats"

        # -- 2b: started room shows bit7 ------------------------------------
        st = lobby_status(e.lobby(), "ALICE")
        assert st == (0x80 | 4), f"started status != $84: {st:#x}"

        # -- 7b: joining into a started room is refused ---------------------
        e.send(frame(T["JOIN"], pad("ALICE")))
        e.expect("LOBBY")

        # -- 5: INPUT fanout to all-others, verbatim ------------------------
        inp = bytes([0, 5, 0, 0x44, 0])         # seat 0, tick 5
        a.send(frame(T["INPUT"], inp))
        for cli in (b, c, d):
            p = cli.expect("INPUT")
            assert p == inp, f"INPUT not verbatim: {p!r}"
        try:
            a.recv_frame(timeout=0.3)
            raise AssertionError("sender got its own INPUT back")
        except socket.timeout:
            pass

        # STATE fanout (host push)
        stt = bytes([0, 0xFF, 9, 0])            # BEGIN-ish
        a.send(frame(T["STATE"], stt))
        for cli in (b, c, d):
            assert cli.expect("STATE") == stt

        # -- 6: 4-way CRC agree, then mismatch ------------------------------
        def crc(cli, seat, tick, val):
            cli.send(frame(T["CRC"], bytes([seat, tick & 0xFF, tick >> 8,
                                            val & 0xFF, val >> 8])))
        for rnd in range(4):                    # 4 agreed rounds -> log line
            tick = 64 * (rnd + 1)
            for seat, cli in enumerate((a, b, c, d)):
                crc(cli, seat, tick, 0xBEEF)
            # each console sees the other three's CRCs (fanout)
            for cli in (a, b, c, d):
                cli.expect("CRC"); cli.expect("CRC"); cli.expect("CRC")
        crc(a, 0, 320, 0x1111)
        crc(b, 1, 320, 0x2222)
        crc(c, 2, 320, 0x1111)
        crc(d, 3, 320, 0x1111)
        for cli in (a, b, c, d):
            cli.expect("CRC"); cli.expect("CRC"); cli.expect("CRC")

        # -- 10: started drop -> PEER_LEFT(seat,name) to all survivors ------
        b.close()                               # seat 1 walks out
        for cli in (a, c, d):
            p = cli.expect("PEER_LEFT")
            assert p[0] == 1 and p[1:9].rstrip(b"\0") == b"BOB", \
                f"bad PEER_LEFT: {p!r}"
        # room is gone; everyone solo again
        time.sleep(0.2)
        assert lobby_status(e.lobby(), "ALICE") == 1, "not solo after dissolve"
        assert lobby_status(e.lobby(), "CAROL") == 1
        e.close()

        # -- 8: pre-start guest leave -> reseat + rebroadcast ---------------
        c.send(frame(T["JOIN"], pad("ALICE")))
        a.expect("ROOM"); c.expect("ROOM")
        d.send(frame(T["JOIN"], pad("ALICE")))
        for cli in (a, c, d):
            cli.expect("ROOM")
        c.close()                               # seat 1 leaves pre-start
        p = a.expect("ROOM")
        assert p[0] == 2 and roster_names(p[1:33])[:2] == ["ALICE", "DAVE"], \
            f"reseat failed: {p!r}"
        d.expect("ROOM")

        # -- 9: pre-start host leave -> dissolved (count 0) -----------------
        a.close()
        p = d.expect("ROOM")
        assert p[0] == 0, f"expected dissolved ROOM, got {p!r}"

        d.close()
        print("scenario 1-10 OK")
    finally:
        srv.terminate()
        out = srv.communicate(timeout=5)[0]
        for want in ("match: room", "CRC MISMATCH tick 320",
                     "(4 rounds)", "peer left"):
            assert want in out, f"server log missing {want!r}:\n{out}"


def scenario_autogo():
    srv = start_server("--auto-go", "2")
    try:
        a = Cli("EVE"); a.expect("LOBBY")
        b = Cli("FRANK"); b.expect("LOBBY")
        b.send(frame(T["JOIN"], pad("EVE")))
        a.expect("ROOM"); b.expect("ROOM")
        pa = a.expect("START"); pb = b.expect("START")
        assert pa[0] == 0 and pb[0] == 1 and pa[1] == pb[1] == 2, \
            f"auto-go STARTs wrong: {pa!r} {pb!r}"
        a.close(); b.close()
        print("scenario auto-go OK")
    finally:
        srv.terminate()
        srv.communicate(timeout=5)


def scenario_four():
    srv = start_server("--auto-go", "4")
    try:
        clis = [Cli(n) for n in ("P1AA", "P2BB", "P3CC", "P4DD")]
        for c in clis:
            c.expect("LOBBY")
        for c in clis[1:]:
            c.send(frame(T["JOIN"], pad("P1AA")))
        # drain ROOM broadcasts until STARTs arrive
        for seat, c in enumerate(clis):
            while True:
                t, p = c.recv_frame()
                if t == T["START"]:
                    break
            assert p[0] == seat and p[1] == 4, f"4p START wrong: {p!r}"
            assert roster_names(p[5:37]) == ["P1AA", "P2BB", "P3CC", "P4DD"]
        # a 5th player cannot join a full/started room
        e = Cli("P5EE"); e.expect("LOBBY")
        e.send(frame(T["JOIN"], pad("P1AA")))
        e.expect("LOBBY")
        # 4-way input fanout: each send reaches exactly 3 others
        msg = bytes([2, 7, 0, 0x40, 0])
        clis[2].send(frame(T["INPUT"], msg))
        for i, c in enumerate(clis):
            if i == 2:
                continue
            assert c.expect("INPUT") == msg
        for c in clis + [e]:
            c.close()
        print("scenario 4-player OK")
    finally:
        srv.terminate()
        srv.communicate(timeout=5)


if __name__ == "__main__":
    scenario_main()
    scenario_autogo()
    scenario_four()
    print("SERVER PROTOCOL GATE PASS")
