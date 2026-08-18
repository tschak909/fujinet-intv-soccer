# Networked NASL Soccer (Intellivision) over FujiNet

Two-player head-to-head **NASL Soccer** (Mattel, 1979) across the internet:
two real Intellivisions, each with a FujiNet, playing the original cartridge
in delay-based lockstep through a TCP relay.

**This repo is mid-port, not finished.** See *Status* below for what is
actually verified and what is not.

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

## Status

| gate | state |
|---|---|
| `verify-org` | **pass** — byte-identical rebuild |
| everything below | not yet run |

Nothing else should be assumed working yet.
