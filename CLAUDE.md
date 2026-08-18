# Claude guidance for fujinet-intv-soccer

Eighth FujiNet netplay port (NASL Soccer, Mattel 1979), scaffolded from the
Bowling tree. **Read `PORTING.md` before touching anything** — it is the
accumulated methodology of all eight ports; `spikes/NOTES.md` has this cart's
evidence trail (M2 dis1600 confirmations, the `X_SCAN` hazard, the `$0179`
phase mask, the open questions).

Soccer is **strictly 2-player** — two teams, no third seat. The inherited
engine is seat-generalized and stays that way on the wire, but `MAX_SEATS` is
2 and Bowling's turn arbiter is **removed**: soccer's handlers branch on the
controller index (`$5886 TSTR R1`), both seats act simultaneously, and there
is nothing to arbitrate. `ARB_SEAT` survives only as a display input for
`NAME_DRAW` (who has the ball), derived from `$0173`, never gating the sim.

Hard rules, most of them learned the expensive way elsewhere:

- Never let any segment map `$7000`: the EXEC boot EXECUTES the word there.
  `make check-7000` guards it; the session block ORGs at `$D000`.
- Never put netcode RAM below `$8080` (STIC alias).
- **Interrupts must be enabled on every path reaching `SC_GAME_TICK`.** The
  cart's scroll routine `L_55B6` spins on its own ISR (`$55E3: EIS / MVI
  $0166 / SARC / BC`). Enter that with interrupts off and the console hard-
  locks. No prior port has a mainline spin that depends on the ISR — audit
  every `DIS` you add.
- **Re-null `$035D` before `SC_GAME_TICK`, not only after.** Timer entry 1
  calls `X_SCAN` itself at `$5058`; with the real table live, that scan
  dispatches real local input into game code from inside our tick.
- The four game timer entries (intervals 1/2/5/20) use EXACT EXEC reload
  semantics — fire on countdown `== 0`, reload the full interval. Entry 2
  paces ball motion and entry 3 the clock, so the fire-on-negative form is a
  visible 33% / 20% slowdown. There are **zero** timer arm/stop sites in this
  cart, so no shims and no arm flags.
- The cart scrolls (`$015F` → STIC `$0030`, via its own ISR body at `$55EF`).
  `RS_DISPLAY_RESET` reasserts colour/border only and must never touch
  `$0030`/`$0031` (§7.5, Auto Racing's form). Terminal screens use
  `UI_DISPLAY_NORMALIZE` instead, which *can* kill the scroll because the sim
  is dead there.
- `$0160`/`$0161` is the cart's **saved interrupt vector**, inside the CRC and
  image range by construction. The ISR body copies it into `$0100`/`$0101`
  unconditionally, so a corrupted wire byte installs an arbitrary handler —
  past every bounds check, because the position is legal. Clamp it to the EXEC
  default in `RS_REBASE`.
- `SHADOW_FROM_RINGS` is **seat-absolute** (seat 0 → `SHADOW_CTRL`/`$031D`,
  seat 1 → `SHADOW_CTRL_R`/`$0335`, on both consoles) and must be called from
  **both** `MASTER_TICK`'s virt path and `LS_PASS`. Omitting the `LS_PASS`
  call passes `make det` clean and only fails on a real two-console rig
  (§7.20 — the bug Frog Bog paid for).
- `r N` in jzIntv scripts counts INSTRUCTIONS (~200k/emulated second);
  breakpoint-forced injection is exploration-only (§7.17); exact-tick gates
  use the in-ROM `SCRIPT_TBL`.
- Rig scripts `pkill -f 'fujinet -u 127.0.0.1:1808'` — never type that pattern
  in an interactive shell (it matches your own shell and kills it).

Two false-PASS traps specific to this cart, both of which make **every** CRC
gate agree while nothing happens (§5.5, §7.25):

- `$5122 DECR R7` is a one-instruction self-loop at end-of-game with unequal
  scores. The console freezes forever and every dump is stable.
- Period-over (`$0179 == $0040`) may need a keypad **3** to advance, which
  masked `$3F` disc fuzz can never produce.

Verdicts for `det`, `rig` and `m4` all assert the destination phase, not just
checksums: the **match clock** `$0174`/`$0175` must have left 45:00,
`$0179` is neither `$02` (kickoff hold) nor `$40` (period over), and the
parked PC is not `$5122`.

The clock is the assertion because it only advances while `$0179 == $0004`,
so "it moved" means real play actually ran. Two tempting alternatives are
both wrong here and were tried: `$0179` releases the kickoff hold on its own
timer at tick 45 regardless of input, and the scroll accumulator lags real
play badly enough to read as zero through a short run. `GAME_TBL` is useless
too — it is the constant `$5869`.

Gate ladder (each must pass before the next): verify-org → verify-patch →
run_hookcheck.sh hook|virt → lagcheck → det (+ dest-phase) → echo-test →
server-diff → bbnet_client_sim.py → lobby → rig → m4 (run BOTH plain and
QUIESCE=1) → peerleft → hardware.  Everything through peerleft is green; hardware play
and the goal/whistle path are unproven — see README's "What is NOT proven"
and spikes/NOTES.md before claiming otherwise.

`make m4` alone reports the CAP, not the quiescent gate, and that is
correct: under fuzz nobody scores, so $0179 never shows a dead-ball bit.
`QUIESCE=1 make m4` forces the host's phase to the kickoff hold after the
fault and requires RS_GATE=1, which is the only automated test that
executes the quiescent branch at all.

Assignments: production port 9109, FujiNet Lobby appkey 17, maxplayers 2.
The server (`server/intv_relay_server.py`) is protocol v2 (seat-tagged,
rooms); `MAX_SEATS` is room capacity (2) while `ROSTER_SLOTS` stays 4 because
the client pins START at 38 bytes.

There are now **two** servers. The Python is canonical; `server/c/` is a C port
that holds the same load in 2.9 MB RSS instead of 27.1 MB and links only libc.
It covers **every** game across both protocol generations:

- `--proto 2` (default), `--max-seats 2|4` — Soccer, Bowling. Reference:
  `server/intv_relay_server.py`.
- `--proto 1` — Baseball, Auto Racing, NFL Football, Armor Battle, Utopia,
  Frog Bog. Reference: any of those repos' `server/bbnet_server.py` (all six
  are within two cosmetic lines of each other).

v1 is a different wire format, not a seat count: untagged 4-byte INPUT/CRC,
13-byte START naming one opponent, JOIN starts the match with no ROOM/GO (GO
is an unknown type and drops the connection), empty PEER_LEFT, LOBBY status
0/1, per-client CRC logs that the *second* reporter pops from the partner, and
**HELLO's version byte is not checked at all**. `--proto` is never inferred
from the HELLO: one game per port, and pairing a v1 console with a v2 one
would turn a clean rejection into a corrupt match. Running the wrong one is
silent from the couch — the console connects, then gets dropped — so the C
says so in the log once per process.

Rules for touching either:

- `SERVER=py` (default) / `SERVER=c` selects the implementation in every gate,
  via `test/serverlib.sh`. `RELAY=py|c` does the same in `run_production.sh`.
- **Any protocol change must be made in both and re-proven with `make
  server-diff`**, which compares every received frame and log line byte for
  byte across five scenarios. Two implementations only stay in sync if the
  diff between them is mechanical — that is why the C keeps the Python's
  function names and their order in the file.
- v1 has its own differential, opt-in because the oracle is in a sibling repo:
  `tools/server_diff.py --proto 1 --python-server
  ../intv-baseball-experiment/server/bbnet_server.py`. Re-run it after ANY
  edit to the shared paths, not just the v1 ones.
- Under `--proto 2` the `framing` scenario is EXPECTED to diverge and is
  reported, not failed: `intv_relay_server.py:333-348` is missing the
  partial-frame guard, so dribbled frames kill a Python connection. Under
  `--proto 1` that same scenario PASSES, because the v1 servers still have the
  guard — that contrast is the proof the v2 rewrite dropped it. `--strict`
  fails on the v2 divergence if you ever repair the Python.
- `tools/server_diff.py` has a `C_ONLY_LINES` list: log lines the C emits with
  no Python equivalent. It currently holds exactly one (the wrong-`--proto`
  warning) and every run prints how many lines it filtered, so it cannot grow
  unnoticed. Adding to it is a last resort.
- The log lines are a contract (`run_rig.sh`, `run_m4.sh` and
  `bbnet_client_sim.py` grep them), including four `%r`-evaluation-order
  quirks the C reproduces on purpose — see `server/c/README.md`.
- C has no `log.exception` net: a bug the Python would log and shrug off takes
  the relay down. Bounds-check every wire-derived index, and re-run
  `make -C server/c asan` plus the differential after any edit.
- The C's Lobby POST is plain HTTP to the Go server's `:8080`, not the TLS
  proxy, so its `--lobby-url` takes an `http://` URL.

`tools/bbnet_client_sim.py` and `tools/test_lobby_pub.py` are parameterised by
`SEATS`/`SERVER`. Both were stale 4-seat copies from Bowling and failed
against this game until the C port work; `SEATS=2 SERVER=py` is the honest
2-seat gate, `SEATS=4 SERVER=c` proves the one-binary claim.
