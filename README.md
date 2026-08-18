# Networked NASL Soccer (Intellivision) over FujiNet

Two-player head-to-head **NASL Soccer** (Mattel, 1979) across the internet:
two real Intellivisions, each with a FujiNet, playing the original cartridge
in delay-based lockstep through a TCP relay.

Every automated gate passes and the hardware images are built. Two things
still need a human at the console — see *Status* below.

The original ROM is not modified in any interesting sense: 18 words of
`$5000-$5FFF` are rewritten (the EXEC timer-table pointer, the start-of-game
vector, five RNG call sites and four controller-read operands), and a netcode
segment is linked in above it. Everything else is the 1979 cartridge, byte
for byte — `make verify-org` proves the unpatched dump reassembles identically,
and `make verify-patch` proves only the declared words differ.

## How it works

Both consoles run the same simulation and exchange only inputs. The EXEC's
timer table is relocated so a `MASTER_TICK` of ours is dispatched every pass;
it reproduces the cart's four original timer entries at their own cadences,
replays both seats' inputs from delay rings, and checksums the result. A CRC
mismatch triggers a state resync, deferred to a quiescent moment (kickoff,
whistle, goal, period break) so the pitch does not visibly jump.

This is the eighth port of a shared engine — Baseball, Auto Racing, NFL
Football, Armor Battle, Utopia, Frog Bog and PBA Bowling came first.
`PORTING.md` is the accumulated methodology; `spikes/NOTES.md` is this cart's
evidence.

### What made this cart different

- **It scrolls.** The pitch is wider than the screen; the cart drives STIC
  `$0030` from a scroll accumulator at `$015D-$015F` via its own interrupt
  handler. Scroll is simulation state, and the display reassert must leave it
  alone. Only Auto Racing had this before.
- **It runs its own ISR and spins on it.** The 20 Hz entry installs a handler
  at `$55EF`, waits for it, and restores the EXEC's. Interrupts must be
  enabled on every path into the game tick or the console hard-locks.
- **It calls `X_SCAN` from inside its own timer entry** (`$5058`), so the
  controller scan runs twice per pass. The handler table has to be nulled
  *before* the tick as well as after, or real local input reaches game code
  from inside the netplay tick. No previous port had this.
- **It polls and dispatches.** Both seats are read through one incremented
  pointer at `$57F0`, so the shadow pair must be consecutive and one patched
  immediate serves both.
- **Zero timer arm/stop sites**, so no shims — the smallest patch map of any
  port so far.

## Build and test

Requires the jzIntv SDK (`as1600`, `dis1600`, `bin2rom`, `jzintv`) and, for
the network gates, a `fujinet-pc-rs232` dist.

```
make verify-org     # unpatched dump reassembles to the original, byte for byte
make hook           # patched build + verify-patch
make run-hook       # play it; must feel identical to stock
make lagcheck       # input interception proof (d=0 vs d=20)
make det            # determinism: two runs, one stalled, checksums must match
make echo-test      # transport through jzintv --fujinet -> fujinet-pc
make rig            # two consoles, auto-matched, CRC-compared
make m4             # desync injected, detected, repaired
make peerleft       # opponent walks out, both branches
make rom SRV_HOST=… # hardware image for PiRTO II
```

`make recon ROM=…` prints the port map for any EXEC cart — hook points, tick
rate, sites to patch. It is how this port started.

## Server

`server/intv_relay_server.py` is a single-file, stdlib-only relay and
matchmaker (the console connects *outbound* through FujiNet `N:TCP`, so a
relay is mandatory — there is no listener or NAT story). Production runs use
`server/run_production.sh`, which registers the room with the FujiNet Lobby.

Assignments: relay port **9109**, Lobby appkey **17**, maxplayers **2**.

`server/c/` is a C port covering **every** game in the series: `--proto 2`
with `--max-seats 2|4` for Soccer and Bowling, `--proto 1` for the six earlier
ports (Baseball, Auto Racing, NFL Football, Armor Battle, Utopia, Frog Bog),
whose wire format is different throughout — untagged INPUT/CRC, a 13-byte
START, and JOIN starting the match with no ROOM/GO. It exists for footprint: it
holds the same load in **2.9 MB RSS against the Python's 27.1 MB**
(`test/run_soak.sh`), links nothing but libc and pthreads, and fixes a real
defect — the v2 rewrite dropped the partial-frame guard that every pre-v2
sibling still has, so a TCP segment boundary mid-frame corrupts or kills a
Python connection. It buys nothing on throughput or latency, and does not
claim to.

The Python stays canonical. `make server-diff` drives both through identical
scripted scenarios and compares every received frame and log line byte for
byte; the gates select an implementation with `SERVER=py` (default) or
`SERVER=c`. The v1 differential is opt-in, since its oracle lives in a sibling
repo:

```sh
tools/server_diff.py --proto 1 \
    --python-server ../intv-baseball-experiment/server/bbnet_server.py
```

See `server/c/README.md`.

## Status

Every automated gate passes.

| gate | state |
|---|---|
| `verify-org` | **pass** — byte-identical rebuild |
| `verify-patch` | **pass** — 18 declared sites, 18 changed |
| `check-7000` | **pass** — no segment maps `$7000` |
| `run_hookcheck.sh hook` / `virt` | **pass** — kickoff → live play, clock running, all four countdowns in range, both teams' polled input reaching the sim, ISR dance clean |
| `lagcheck` | **pass** — input lands in game state exactly 20 ticks later (peak 42% vs 7% baseline) |
| `det` | **pass** — 256/256 ticks identical with a 9-frame stall injected, destination phase asserted |
| `echo-test` | **pass** — 100 clean rounds |
| `lobby` | **pass** — both host and guest |
| `rig` | **pass** — 2 consoles, 24 CRC rounds, 0 mismatches, all DIAG zero |
| `m4` | **pass** — fault detected and repaired; both the quiescent branch (`QUIESCE=1`) and the cap branch exercised |
| `peerleft` | **pass** — clean and timeout branches |
| `rom` | built — `N:TCP://fujinet.online:9109/` |
| `server-diff` (v2) | **pass** — 5 scenarios byte-identical py vs c; `framing` diverges by design (see below) |
| `server-diff --proto 1` | **pass** — all 5 scenarios byte-identical against Baseball's `bbnet_server.py`, `framing` included |
| `bbnet_client_sim` | **pass** — `SEATS=2` against both servers, `SEATS=4` against the C |
| `test_lobby_pub` | **pass** — both servers; the C body is byte-identical to `json.dumps` |
| `soak` | **pass** — 2.9 MB vs 27.1 MB RSS, no growth in either |

The console gates (`lobby`, `rig`, `m4` ×2, `peerleft` ×2) were run against
**both** servers and give the same verdicts.

### What is NOT proven

Two things need a human at the console, and a third is a known open defect.
None should be assumed away:

1. **Hardware play.** No two-PiRTO-II session has been run. The images
   exist and every emulated gate is green, but that is not the same thing.
2. **The goal / whistle / cheer path has never executed.** No automated run
   has ever scored — `det` and both rig runs finished 0-0, driving blindly
   toward a goal for 2.5 game-minutes did not score, and forcing the phase
   cell synthetically just deadlocks the state machine. The §7.21 sound-leak
   *mechanism* cannot recur here (this cart contains zero `$035E`
   references and no `$0149` gate) and `det` is clean under stall injection,
   but the sequence itself is unobserved. Watch it first in real play.

3. **A live defect in the Python relay.** `intv_relay_server.py:333-348` is
   missing the partial-frame guard every pre-v2 sibling has, so a TCP segment
   boundary mid-frame either relays a truncated payload or kills the
   connection with "internal protocol error". `make server-diff` demonstrates
   it. The C relay fixes it; the Python has **not** been patched, because it
   is the reference the C is diffed against and changing both at once would
   destroy the oracle. Fix it there before the next port copies it forward.

Also worth one look: the seat→team colours (yellow for seat 0, white for
seat 1) were derived from the cart's own init constants and the live MOB
registers, not from a manual — no NASL Soccer manual was available.
