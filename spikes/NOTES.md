# NASL Soccer netplay port — engineering log

Eighth port of the engine (Baseball → Auto Racing → Football → Armor Battle →
Utopia → Frog Bog → Bowling → **Soccer**). Scaffolded from
`fujinet-intv-bowling` at its close-out commit. Read `PORTING.md` first; this
file is only this cart's evidence.

Cart: NASL Soccer, Mattel 1979, 4096 words at `$5000-$5FFF`.
Assignments: symbol prefix `SC_*`, relay port **9109**, Lobby appkey **17**,
maxplayers **2**.

---

## M0 — recon

`tools/recon.py rom/NASLSoccer.bin`:

```
header: timer tbl $501C | start-of-game $506A | GRAM init $5358
        $500D = $01 border ext | $500E = $00 COLOUR STACK
        $500F-$5013 = $04 x5   (all dark green -- the pitch)
timer:  e0 $1A71 int $8001 [EXEC music, stopped/one-shot]
        e1 $5042 int $0001     e2 $5AB8 int $0002
        e3 $505F int $0005     e4 $503A int $0014
        timer arm/stop call sites: NONE
RNG:    $594F $5BC9 $5FF0 -> X_RAND1 ($167D)
        $58E7 $5BD1       -> X_RAND2 ($169E)
input:  $011F @ $57F1(MVII R2) $5818(MVII R1) $5884(MVI R4)
        $0120 @ $588A(MVI R4)
        $0122 @ $54C2(XORI R5)          <- false positive, see below
$035D:  one install, $50A2, value $5869
STIC:   $5616 MVO R0,$0030   $5618 MVO R0,$0020      GRAM writes: 0
```

Cross-port position: **four game timer entries but zero arm/stop sites** — the
second-busiest dispatcher after Frog Bog, with none of Frog Bog's or Bowling's
shim surface. Both RNG entries are used (third port after Armor Battle and
Frog Bog). Colour-stack display, so `src/ui/text.asm` comes from the
Utopia/Baseball lineage, **not** from the Bowling scaffold (Bowling's header
is `$500E = $01`, fg/bg, and it ships the Auto Racing variant).

---

## M2 — dis1600 confirmation

`dis1600` listing regenerated with `make dis`. Findings, in the order they
change the design.

### 1. Recon false positives confirmed (classes 1 and 2)

`$54C1 DECLE $03FD, $0122, $0120, $0114` and `$551D DECLE $0124, $00B8, …`
are **data**, not instructions. No patch at `$54C2`; no `$0122`/`$0124`
handling anywhere in the cart. The real input surface is exactly four operand
words.

### 2. Hybrid poll + dispatch, with a walking pointer

`L_57E1` (called from timer entry 1) reads **both** seats through one
incremented pointer:

```
57F0  MVII #$011F,R2        <- patch operand $57F1
57F2  MVII #$031D,R3        ; MOB record, seat 0
57F4  CLRR R4
57F5  MVI@ R2,R0            ; [$011F], then [$0120] on the second pass
…
580D  INCR R2               ; -> $0120
580E  ADDI #$0018,R3        ; -> $0335, seat 1's MOB record
```

So `SHADOW_CTRL`/`SHADOW_CTRL_R` **must stay consecutive** (`$8140`/`$8141`
in the inherited `ram.asm` — they already are), and one patched immediate
serves both seats. `$5817` is the same idiom for the restart poll. `$5883` /
`$5889` are a direct consecutive pair inside the shared action handler,
selected on the controller index the dispatch passes in R1 — so **this cart's
handlers do use the controller index**, unlike Bowling's.

§7.20 therefore applies from day one: `LS_PASS` needs `SHADOW_FROM_RINGS`
alongside `UPDATE_SHADOW`, and it must be **seat-absolute** (seat 0 always
feeds `SHADOW_CTRL`/`$031D`, seat 1 always `SHADOW_CTRL_R`/`$0335`, on both
consoles).

### 3. The cart scrolls AND installs its own ISR

`L_55B6`, called from timer entry 1 at `$5046`, is a scroll engine:

```
55B7  MVII #$015D,R4        ; scroll velocity / accumulator block
55BF  SDBD ADD@ R4,R0       ; accumulate
55CB  MVII #$0163,R5        ; row-shift deltas
55D3  MVO@ R3,R5            ; $0166 := 3
55D4  MVII #$0100,R5 / SDBD MVI@ R5,R0
55D8  MVO@ R0,R4 / SWAP / MVO@ R0,R4   ; SAVE EXEC ISR vector -> $0160/$0161
55DB  MOVR R7,R0 / ADDI #$0013,R0
55DE  MVO R0,$0100 / 55E1 MVO R0,$0101 ; INSTALL own body at $55EF
55E3  EIS / MVI $0166,R2 / SARC R2,2 / BC 55E3     ; spin on the ISR
```

The installed body at `$55EF` shifts BACKTAB rows over `$031D…`, then:

```
5613  MVI $015F,R0
5615  MVO R0,$0030          ; STIC horizontal delay  = the scroll
5617  MVO R0,$0020          ; display enable strobe
5619  MVII #$0160,R4 / SDBD MVI@ R4,R0
561D  MVO R0,$0100 / 5620 MVO R0,$0101   ; restore the saved EXEC vector
```

Consequences: §7.5 (scroll is sim state; `RS_DISPLAY_RESET` must never touch
`$0030`/`$0031`), §7.10 (`DANCE_SETTLE`, watching `$0101` for `$55`), §2.1
(the pass is longer than 3 frames — **measure at M1, do not assume**).

`$0160`/`$0161` holds a **saved interrupt vector**. The ISR body copies it
into `$0100`/`$0101` unconditionally. It sits inside the `$015D-$01EF` CRC
and image range by construction, so it will be transported — which makes it
the most dangerous two bytes in the image (§7.2's class, but for a code
pointer, past every bounds check because the *position* is legal). Clamp it
to the EXEC default in `RS_REBASE` on both sides.

### 4. Timer entry 1 calls `X_SCAN` itself — new hazard, no prior port has this

```
5042  PSHR R5 / CLRR R0 / MVO R0,$0180
5046  JSR L_55B6            ; scroll + ISR dance
5049  JSR L_577A
504C  JSR L_57E1            ; the polled $011F/$0120 read
504F  JSR L_5B48
5052  JSR L_5BE2
5055  JSR L_5DD5
5058  JSR $14F1             ; <-- X_SCAN, the EXEC controller scan
505B  JSR L_5E1D
```

`$14F1` is `X_SCAN`, confirmed against every sibling's `exec_equ.asm`. The
scan therefore runs **twice per pass** — once here, once in the EXEC main
loop. With the engine's stock ordering (install the real `$035D` table,
replay, run the tick, null afterwards) the cart's own scan would dispatch
**real local input straight into game code from inside our tick**, breaking
isolation and desyncing on the very first press.

Fix: re-null `$035D` *before* calling `SC_GAME_TICK`, not only after. This is
safe here because the cart installs `$035D` exactly once, at `$50A1`, before
any dispatch runs — `GAME_TBL` is the constant `$5869`. If instrumentation
ever shows the post-tick adopt picking up a non-null table, fall back to
Armor Battle's `NET_SCAN_WRAP` precedent and patch `$5059`/`$505A` (2 more
words).

### 5. A real quiescent point exists, and the cart supplies its own predicate

`$035D` is useless as a phase read here (installed once, never changed). The
phase lives in **`$0179`**, and `$5915` in the possession routine masks it
with the cart's own "play is not live" mask:

```
5912  MVI  $0179,R0
5914  SDBD
5915  ANDI #$007B,R0
5918  BNEQ L_599F           ; bail: free-running play is not live
```

So the §7.6 gate is `($0179 AND $007B) != 0`. (The input gate at `$57E8`
uses the closely-related mask `$0079`.) Bit meanings to confirm on screen at
M2b: `$02` kickoff/restart hold, `$40` period over, `$10` goal, `$01`/`$20`
whistle, `$08` unattached to a write site yet. This is better quiescent
coverage than Auto Racing had (none).

### 6. A hard park at `$5122` — a false-PASS generator

```
511C  MVI  $0177,R0
511E  CMP  $0178,R0         ; scores equal?
5120  BEQ  L_5123
5122  DECR R7               ; <-- one-instruction self-loop: FREEZE FOREVER
```

End of game with unequal scores parks the CPU permanently. Every dump is
stable and identical, so **every CRC gate passes** with both consoles frozen.
The det/rig/m4 verdicts must assert the parked PC is not `$5122` and that
`$0179 != $0040` (§5.5, §7.25).

### 7. §7.15 census clean

No `$108F` clone, no SP reset, no cart globals in `$02F0-$031C`. Standard
EXEC-main-loop cart apart from finding 4.

### Open, to settle before `RS_PENDING` and `SCRIPT_TBL` are written

1. Is the key-3 shortcut at `$58F9` (`$0179 == $0040`, `$017A != 0`,
   `R0 == 3` → `L_512C`) **required** to leave period-over, or a shortcut?
   Masked `$3F` disc fuzz can never press it (§7.25). Force
   `$0179 = $0040`, `$017B = 1` and watch whether the game proceeds unaided.
2. Which of `$0174`/`$0175` is the descending match clock (`$0174` starts
   `$2D`)? The destination-phase assertion needs the right one.
3. `$0179` bit 3 (`$08`) — no write site found yet.
4. Does `$1A62` (called at `$5114`) use the R4/R5 skip-return convention? If
   so §7.8 applies at the period boundary.
5. Empirical seat → colour: `L_50CD` XORs `$0006` into seat 0's three MOB
   records from `$031D` and `$0017` into seat 1's from `$0335`. Which team is
   which on screen?

### Decoding note worth recording

`SARC Rx,2` flag mapping (bit0 → Carry vs bit1 → Carry) determines whether
`$0166` is a 3-frame counter or a 2-bit field, and therefore whether the pass
is 4 frames or 6. **Do not resolve this from the manual — the M1 two-point
cycle sample settles it empirically**, and every delay-budget number depends
on it.

---

## M1 — numbers (measured, hook build)

Breakpoint on `MASTER_TICK` (`$6058`), consecutive cycle samples during live
play:

```
2778624 2839996 2897908 2956699 3016566 3076323 3136059 3195643
deltas:   61372   57912   58791   59867   59757   59736   59584
```

The first few are the transient after the forced-input exploration; the
steady state converges on **59,736 cycles = exactly 4.000 NTSC frames
(4 x 14,934) = 66.8 ms = 14.97 Hz**.

```
$0103 (EXEC pass length)   3        <- the EXEC's own count
real frames per pass       4        <- MEASURED
tick period                66.8 ms
d = 3 costs                ~200 ms  (not the 150 ms a 20 Hz reading implies)
```

**The header's interval-1 entry is NOT 20 Hz on this cart.** `$0103` says 3
frames, but the cart's scroll routine installs its own ISR body, and that
body does not decrement `$0102`, so one whole frame per pass is invisible to
the EXEC's pass accounting. Every delay-budget number has to come from the
66.8 ms figure, not from the header (PORTING.md §2.1 exists for exactly this
class of mistake).

This also settles the `SARC Rx,2` flag-mapping question empirically, without
appealing to the manual: **the dance costs exactly one extra frame**, so
`$0166` is a 2-bit field whose bit 0 is the "pending" bit the `BC` spins on,
not a 3-frame counter. A 3-frame counter would make the pass 6 frames; the
measurement says 4.

### Boot state confirmed (hook build, before any input)

```
$035D = $5869        handler table installed and live
$0160/$0161 = $0026/$0011 = $1126     the EXEC default ISR, saved as expected
$0100/$0101 = $1126                   not mid-dance at a mainline dump
$0103 = 3
$0174/$0175 = $2D/$00                 match clock parked at 45:00
$0179 = $0002                         kickoff / restart hold
$017A = $0001                         restart armed
$015D-$0166 all zero                  scroll idle
SC_CNT2/3/4 ($8196-$8198) cycling 1..2 / 3..5 / 4..$0D
```

The four virtualized countdowns cycle inside their intervals, so
`SC_GAME_TICK` is dispatching all four original entries correctly.

### Play starts, and what actually moves

Forcing disc-north at the left port read (`b 1527`, §7.12) takes `$0179`
from `$0002` to `$0004` and the match clock starts: 45:00 → 44:55 → 44:41.

**Correction to the plan's destination-phase assertion.** The match clock is
the reliable "real play happened" signal, not the scroll accumulator:
`$015D-$015F` stayed at zero through both forced-input runs even while the
clock advanced, so the pitch does not scroll merely because a player moves.
Assert on `($0174, $0175) != ($2D, $00)`. Whether `$015D` ever leaves zero
(and under what condition) is still open — it does not block the gate, but
it does mean the scroll's role in the CRC/image is unproven so far.

---

## M2b — event codes, MEASURED at the live scan

Forced raw ACTIVE-LOW port bytes at `b 1527` on the hook build, then dumped
`$011F-$0122`. §5.5 says measure, never extrapolate; Utopia's false PASS came
from guessing one of these.

```
 raw  what        $011F  $0121        raw  what      $011F
  FB  disc N        $04    -           7E  key 1      $81
  F7  disc S        $08    -           BE  key 2      $82
  FE  disc E        $0C    -           DE  key 3      $83   <- the one that matters
  FD  disc W        $00    -           BD  key 5      $85
  5F  top button    $40    1           DD  key 6      $86
  9F  bottom-left   $40    2           BB  key 8      $88
  3F  bottom-right  $40    3           D7  ENTER      $8B
      idle          $40    0
```

Two things worth stating because they are not what the generic table implies:

- **The action buttons do not appear in `$011F` at all.** They land in the
  keypad cell as classes 1/2/3 and leave the decoded cell at idle. The
  shared action handler at `$587D` is reached through handler slots 4/6/8.
- A held value reads `value OR $40`, so a disc event only fires on a
  *change* with bit 6 clear. The demo script alternates directions rather
  than holding one.

Key 3's raw byte was derived from the measured pairs — the port's row bits
are `$01/$02/$04/$08` (rows 1-4) and its column bits `$80/$40/$20`
(columns 1-3), so key 3 = row 1, column 3 = `$21` cleared = raw `$DE` — and
then confirmed by measurement rather than left as arithmetic.

## M4 — interception proof: PASS

`make lagcheck`, same `SCRIPT_TBL` at d=0 and d=20, cross-correlating the two
runs' game-state timelines:

```
best alignment: shift = 20 ticks (36/85 = 42% agree)
baseline      : median shift score 7%, shift=0 30%
top shifts    : 20:42%, 19:40%, 21:34%, 18:33%
```

A sharp, isolated peak at exactly the delay depth. It is a peak test, not an
absolute-agreement test: the sampled cells are ISR-integrated within a tick
and the two runs do not sample at identical instants inside a tick, so even a
perfectly aligned pair cannot agree on every sample.

### Two corrections this gate forced

1. **`$0179` is NOT input-driven out of the kickoff hold.** The first
   attempt keyed the verdict on the phase leaving `$02`, and got a shift of
   **zero** — because the hold releases on its own timer at tick 45 in *both*
   builds. The disc press is not what starts play. Anything asserting "input
   reached the sim" must not key on `$0179`.

2. The right observable is **`$0321`/`$0339`** — object-record field +4 of
   the two controlled players, which is where the polled read at `L_57E1`
   writes the decoded direction. That is one step past the shadow pair, so
   it proves the *cart consumed* the intercepted input rather than merely
   that the ring shifted. Confirmed separately: `SHADOW_CTRL` itself first
   goes non-idle at tick 33 (d=0) vs tick 52 (d=20).

The delay ring is therefore proven on the polled surface, which on this cart
is the surface that matters — handler slot 0 is null, so no disc event ever
reaches the sim through the dispatch.

---

## M5 — determinism: PASS

```
$ make det
run a: parked at TRACE_DONE      (STALL_N = 0)
run b: parked at TRACE_DONE      (STALL_N = 9 frames every 64 passes)
run A parked at tick 1024, run B at tick 1024
settled-state check: object table + scratch identical at park
DETERMINISM PASS: all 256 compared ticks have identical checksums
DEST-PHASE OK: phase $04, match clock 29:2D (from 45:00), pitch populated
```

Both runs end byte-identical:

```
phase $04 | clock 29:45 | score 0-0 | period 0 | possession $00
scroll ($015D,$015E,$015F) = 0, 224, 1 | $0160/$0161 = $1126
```

### Correction to the M4 note: the scroll DOES move

`$015E/$015F` reached `224, 1` over a full scripted run. The earlier
observation that the scroll stayed at zero came from forced-input runs that
were too short and too constrained. So the scroll accumulator is genuine sim
state after all, and its place in the CRC range and image section 1 is
load-bearing, not incidental. It is still *not* a good liveness assertion
(it lags real play), which is why `check_dest_phase.py` keys on the match
clock instead.

### §7.21 SFX audit

- **Zero `$035E` references in the entire cart** — the "grep for unwrapped
  `$035E` before theorising" step comes back clean, so there is no RNG leak
  path outside the five wrapped call sites.
- **No `$0149`** — this cart does not use the EXEC sound gate, so §7.8 does
  not apply.
- Sound calls present: `$1A62` (`$5114`), `$19BB`, `$19AD` (×2), `$1A2F`
  (×3), `$19A3`, `$19A8`, `$19B9`. Nothing downstream reads their outcome.
- `make det` passes 256/256 **with a 9-frame stall injected every 64
  passes**, which is the condition that exposed Frog Bog's leak. No leak is
  detectable here.

**Honest coverage gap:** the det run finished 0-0, so the goal → whistle →
cheer transition was never reached, and that is precisely where a §7.21 leak
would live if there is one. 1024 ticks covers ~15 minutes of game clock but
the script does not reliably score. Re-check at the rig, which runs longer
under fuzz; do not treat the SFX surface as cleared until a run actually
scores.

### §5.7 replay order — confirmed as far as this engine can express it

`run_hookcheck.sh hook` and `run_hookcheck.sh virt` drive the same forced
presses through the real dispatch and through the ring-replay path. Final
state agrees on every cell:

```
possession 3 | clock 43:30 vs 43:28 | period 0 | score 0-0 | phase $04
scroll 0,0,0 | $0160/$0161 = $1126
```

The only difference is 2 units of clock seconds, which is sampling jitter,
not divergence: breakpoint-forced injection is not run-to-run deterministic
(§7.17), so the two runs reach the dump point after slightly different
instruction counts.

A strict bit-compare is **not expressible with the current build matrix** —
`SPIKE_SCRIPT` only feeds the rings, which only exist under `SPIKE_VIRT`, so
there is no scripted build that drives the *real* scan. Every prior port has
the same limitation and used the same coarse comparison. Recorded here so it
is not mistaken for a stronger result than it is.

Replay-before-the-tick is therefore kept (the §5.7 default for a new cart),
supported by: the coarse virt==hook agreement above, and the cart's own
ordering inside entry 1 — scroll, sprites, the polled read, then `X_SCAN` at
`$5058` — which means the values the poll consumes are the previous scan's
output.

---

## M6-M9 — transport, lockstep, recovery, drop

### M6 transport: PASS
`make echo-test` — 100 clean echo rounds through `jzintv --fujinet` →
fujinet-pc, `$8120 = $AA`, avg inter-arrival ~39-43 ms.

### M7 rig: PASS, first run
```
console 1: seat=0 count=2 active=1 dropped=0 tick=1603 diag=[0,0,0,0]
           phase=$04 clock=27:31 score=0-0 roster=['GUEST47','GUEST25']
console 2: seat=1 count=2 active=1 dropped=0 tick=1607 diag=[0,0,0,0]
           phase=$04 clock=27:30 score=0-0 roster=['GUEST47','GUEST25']
server: match crc_mismatches=0 crc_rounds=24
```
Two real consoles in lockstep, zero CRC mismatches, all four DIAG counters
zero on both. The seat-absolute `SHADOW_FROM_RINGS`, the re-null-before-tick
fix for the in-tick `X_SCAN`, and the §7.24 countdown semantics all held on
the first two-console run — which is the test none of the single-process
gates can stand in for.

The two consoles' clocks read one second apart only because console 2 is
dumped four ticks later; the CRC rounds agree.

The rig verdict now carries the destination-phase assertion (§7.25). Note
that `GAME_TBL` is **useless** for this on this cart — it is the constant
`$5869` — so the check reads game state directly, same as
`check_dest_phase.py`.

### M7b lobby: PASS, both seats
Menu, dimming of started rooms, "ALREADY IN A GAME", cursor movement,
waiting room, GO, and the seat line all render and decode correctly.
Seat colours are **YELLOW (seat 0) / WHITE (seat 1)** — derived from the
cart's own init (`L_50CD` XORs `$0006` into seat 0's three MOB records from
`$031D` and `$0017` into seat 1's from `$0335`) and corroborated against the
live MOB attribute registers. **Still worth one human look via
`make run-hook`** before shipping; it is the one UI fact taken from
disassembly plus register inspection rather than from a manual, since no
NASL Soccer manual is available locally.

### M8 desync recovery: PASS, and a finding about the gate

Fault: rewrite console 2's own score `$0177` (inside the CRC range,
unambiguously game state, and a divergence a player would actually notice).

```
console 1: active=1 dropped=0 hold=0 tick=1829 diag=[0,0,0,0]
           resync gate: -> cap expired at 60 ticks (pushed mid-motion)
server: mismatches=2 crc-ok-lines=6 recovered-after-fault=True
```

Detected, repaired, both consoles healthy — **but the push took the cap, not
the quiescent gate.** The reason is real and worth stating: under fuzz input
nobody ever scores, so `$0179` sits at `$04` for the entire run and no
dead-ball bit is ever set. The gate is not broken; it is simply never
reachable in an automated fuzz game.

That would have left the whole §7.6 branch untested, so `run_m4.sh` gained a
`QUIESCE=1` mode that forces the host's phase cell to the kickoff hold two
seconds after the fault:

```
console 1: resync gate: -> QUIESCENT (dead ball, $0179 AND $7B) after 1 ticks
QUIESCE run: the dead-ball branch of RS_PENDING fired as intended
server: mismatches=1 crc-ok-lines=7 recovered-after-fault=True
```

So both branches are proven. In real play dead balls are frequent (every
kickoff, goal, whistle and period break), so the gate should be the normal
path and the 60-tick (~4 s) cap the exception.

### M9 drop handling: PASS, both branches
```
clean:   PEER_SCR=1 PEER_WHY=1 left_name='GUEST25' diag=[0,0,0,0]
         | PLAYER LEFT | GUEST25 | PRESS RESET | SLIP REJ TMO ERR | 00 00 00 00 |
timeout: PEER_SCR=1 PEER_WHY=0 left_name=''      diag=[0,0,0,0]
         | CONNECTION LOST | PRESS RESET | SLIP REJ TMO ERR | 00 00 00 00 |
```

The terminal screens now call **`UI_DISPLAY_NORMALIZE`** rather than
`RS_DISPLAY_RESET`. The latter is the correct scrolling-cart routine
*during play* — it deliberately leaves `$0030`/`$0031` alone because the
scroll is live sim state — but it also reasserts the header colour stack,
and this cart's header is `$04 x5`, the pitch green. Using it before a text
screen would leave white text on a green field, shifted horizontally by
whatever the last scroll value was. At the terminal screen the sim is dead
and `DANCE_SETTLE` has already forced the EXEC default ISR back, so nothing
repaints any of it: the scroll can be zeroed, the stack blacked, and the MOB
shadow collapsed so the players do not float over the message.

### Still open

**The goal / whistle / cheer transition has never been reached** in any
automated run. det finished 0-0, both rig runs finished 0-0, and two
deliberate attempts to reach it failed:

1. *Play for it.* Drove seat 0 hard toward one goal with periodic shoot
   buttons for ~2.5 minutes of game clock. Score stayed 0-0 and `$0173`
   (possession) stayed at 3 the entire time — seat 0 never got the ball, so
   the shots were no-ops. Scoring in this game needs actual skilled play,
   not a blind direction stream.
2. *Force the phase.* Poking `$0179 = $0010` (goal) from the kickoff hold
   parks the machine there permanently: the phase never advances and the
   clock never starts. `$10` is only meaningful as a transition *out of*
   live play, so a synthetic poke is not a valid way to exercise the path.

What this does and does not mean:

- The §7.21 *mechanism* Frog Bog found cannot recur here. That leak was the
  EXEC sound engine churning the shared LFSR at `$035E` from ISR context
  while a game path read it. **This cart contains zero `$035E` references**,
  so there is nothing to read. There is also no `$0149` sound gate (§7.8).
- Timing perturbation is separately covered: `make det` is clean with a
  9-frame stall injected every 64 passes, which is a far larger disturbance
  than a sound effect.
- What remains genuinely unproven is that the goal → whistle → kickoff
  sequence itself runs correctly under the virtualized dispatcher. Nothing
  in the static picture suggests it would not — there are no timer-API calls
  anywhere in the cart, so the goal path cannot arm or stop an entry behind
  our backs — but it has not been observed.

**Treat this as the first thing to watch in human play**, alongside the
seat→colour confirmation. Both are `make run-hook` / hardware items.

---

## The C relay (server/c/)

A second implementation of the protocol-v2 relay, in C, game-agnostic via
`--max-seats`. The Python stays canonical; this is held to it by
`tools/server_diff.py`.

**Motive, stated honestly.** The shared host runs one relay process per game
on ports 9100-9109. Measured under 32 idle lobby clients plus one live match
pumping INPUT+CRC at 20 Hz (`test/run_soak.sh`, 90 s):

| | RSS start | RSS end | high-water | growth |
|---|---|---|---|---|
| `intv_relay_server.py` | 27048 K | 27056 K | 27056 K | +4 K |
| `server/c/intv-relay` | 2896 K | 2896 K | 2896 K | +0 K |

9.3x, 23.6 MB per relay, ~236 MB across the fleet. Throughput and latency are
**not** improved and the README says so: two consoles trading 7-byte frames at
~20 Hz is under 300 frames/second, which is a rounding error in either
language. The binary links only libc and pthreads — the Lobby POST is
hand-rolled plain HTTP to the Go server's `:8080` (the same approach as
`servers/examples/two-players/src/lobby-update.c`), so there is no TLS and no
dependency to install on the host.

**A real defect found and fixed.** `intv_relay_server.py:333-348` has no
partial-frame guard — no `if len(client.rx) < need: return`. Every pre-v2
sibling has one (`fujinet-intv-armor-battle/server/intv_relay_server.py:258`);
the v2 room rewrite dropped it. `tools/server_diff.py --scenario framing`
demonstrates the consequence: a single PING frame written one byte at a time
with 20 ms gaps produces, on the Python,

```
log ERROR unexpected error serving <ALICE>
log INFO  drop <ALICE>: internal protocol error
```

and the connection dies. `body[0]` raises `IndexError` when only the length
byte has arrived; that is not a `ProtocolError`, so it escapes to the event
loop's bare `except Exception`. The same scenario is handled correctly by the
C. Most likely to bite in production on the 99-byte STATE chunks during
resync, which are the largest frames on the wire. **The Python is still the
reference and this is still unfixed there** — the differential reports the
divergence rather than failing on it (`--strict` flips that).

**Two stale gates repaired on the way.** `tools/bbnet_client_sim.py` and
`tools/test_lobby_pub.py` were byte-identical copies of Bowling's 4-seat
versions and both failed against this game — the first asserting a forming-room
status of 2 where a full 2-seat room returns `$82`, the second asserting
`maxplayers == 4` against a server that hardcodes 2. Both are now parameterised
by `SEATS`/`SERVER`. `bbnet_client_sim.py` was already listed on CLAUDE.md's
gate ladder while red.

**Evidence.**

| gate | result |
|---|---|
| `make -C server/c strict` | clean at `-Wall -Wextra -Wshadow -Wvla -Wpointer-arith -Werror` |
| `make -C server/c asan` + full differential | no ASan/UBSan/LSan reports |
| `server_diff` roster / rooms / start / relay / drops | **byte-identical**, 40 / 26 / 23 / 107 / 53 records |
| `server_diff` framing | diverges — the documented Python defect above |
| `server_diff` limits | multiset-identical (19 records; accept-vs-read order is racy by nature in both) |
| `SEATS=2 SERVER=py bbnet_client_sim.py` | PASS (the gate that was red) |
| `SEATS=2 SERVER=c bbnet_client_sim.py` | PASS |
| `SEATS=4 SERVER=c bbnet_client_sim.py` | PASS — one build covers Bowling's shape |
| `SERVER=py` / `SERVER=c test_lobby_pub.py` | PASS; the C body is byte-identical to `json.dumps` |
| `test/run_soak.sh` | PASS, table above |
| `make rig SERVER=c` | PASS — tick 1629/1633, clock 27:2C, phase `$04`, DIAG all zero, 24 CRC rounds, 0 mismatches |
| `make m4 SERVER=c` | PASS — mismatches=2, crc-ok-lines=6, recovered; cap branch (expired at 60 ticks, pushed mid-motion) |
| `QUIESCE=1 make m4 SERVER=c` | PASS — dead-ball branch fired after 1 tick, phase `$02`, mismatches=1, recovered |
| `LEAVE_MODE=clean make peerleft SERVER=c` | PASS — "PLAYER LEFT" + name, DIAG zero |
| `LEAVE_MODE=timeout make peerleft SERVER=c` | PASS — "CONNECTION LOST" (the console's own gate, not the server's PEER_LEFT) |
| `make lobby SERVER=c` | PASS — host and guest; GO started seat=0 count=2 |
| the same five with `SERVER=py` | PASS — identical verdicts, so `test/serverlib.sh` changed nothing |
| `server_diff --proto 1` vs Baseball's `bbnet_server.py` | PASS — roster/pairing/relay/drops/framing byte-identical (35/26/101/29/23 records), ASan clean |
| Baseball's OWN `test/run_rig.sh` against `intv-relay --proto 1` | PASS — 2 consoles NET_ACTIVE, tick 1547/1551, DIAG all zero, 24 CRC pairs, 0 mismatches |
| `RELAY=py` vs `RELAY=c server/run_production.sh` | registration bodies byte-identical with real defaults (appkey 17, `TCP://fujinet.online:9109/`) |

### Protocol v1 (`--proto 1`) — the other six games

The first attempt to use the C relay for Baseball failed in the most confusing
possible way: the console connected, and then nothing. The TCP connect
succeeds, and the server drops the session on the HELLO
(`drop ...: protocol version 1, want 2`), so from the couch it reads as a
lobby nobody ever joins. **"Game-agnostic" was the wrong claim** — `--max-seats`
generalises seat *count* within v2 and says nothing about protocol generation.

v1 (Baseball, Auto Racing, NFL Football, Armor Battle, Utopia, Frog Bog) and
v2 (Bowling, Soccer) differ throughout, not just in seat count:

| | v1 | v2 |
|---|---|---|
| HELLO version byte | **never inspected** — `on_hello` reads `payload[1:]` and ignores `payload[0]` | must be 2 |
| matchmaking | JOIN pairs and starts at once | JOIN builds a room; host GOes |
| START body | `role seed_lo seed_hi delay opponent(8)` = 13 | `seat count seed lo/hi delay roster(32)` = 38 |
| INPUT / CRC | 4 bytes, untagged | 5 bytes, seat-tagged |
| CRC comparator | per-client logs; the second reporter POPS the partner's entry | per-room tick table, N-way |
| CRC log line | `(%d pairs)`, and `match ended: %d CRC pairs verified` reads the **partner's** counter | `(%d rounds)` |
| PEER_LEFT | empty payload | `seat(1) name(8)` |
| LOBBY status | `0` idle / `1` busy | member count, bit7 unjoinable |
| GO `$0F` | not a case in `handle()` → **drops the connection** as an unknown type | starts the match |

`--proto` is a per-port flag and is deliberately never inferred from the
HELLO: a relay serves one game per port, and a v1 console can never be paired
with a v2 one, so guessing would turn a clean rejection into a corrupt match.
All six v1 servers are within two cosmetic lines of Baseball's, so one
implementation covers them.

**The framing scenario is the tell.** Under `--proto 2` it diverges (the v2
Python has no partial-frame guard); under `--proto 1` it passes byte-for-byte,
because `bbnet_server.py:254` still has `if len(client.rx) < need: return`.
That contrast is the cleanest available proof that the guard belongs there and
the v2 room rewrite simply lost it.

Evidence: `server_diff --proto 1` against Baseball's own `bbnet_server.py`
passes all five scenarios byte-for-byte (35/26/101/29/23 records), ASan clean;
and **Baseball's own `test/run_rig.sh`, pointed at `intv-relay --proto 1`,
gives RIG PASS** — two consoles NET_ACTIVE, tick 1547/1551, DIAG all zero,
24 CRC pairs, 0 mismatches.

**Traps that cost time, for the next port.**

- `by_name` must be an insertion-ordered array, never a hash. `on_list` slices
  the first 8 entries, so Python's dict order *is* the lobby a console
  displays, and three operations have three different order semantics
  (append on a new key, keep-position on an existing key, preserve-order on
  delete). No console gate would attribute a scrambled lobby to the server;
  `server_diff` scenario `roster` exists solely to catch it.
- The epoll tag must carry a generation counter. A client can be dropped and
  its slot reused by an `accept()` *inside the same `epoll_wait` batch*;
  Python is immune by object identity and C is not. The `dead` flag alone is
  not sufficient, and neither is the generation alone.
- `log_crc` must insert **before** evicting, and the evicted row can be the
  one just touched — Python's local `entry` reference survives the `pop`, so
  the completion check still runs against it.
- Four log lines take a `%r` *before* the state change it describes
  (`rename` shows the old name; `join:` shows the room including the joiner;
  `dissolved (host left)` shows the room with the host already removed).
  Reproduce them deliberately or the transcripts diverge.
- v1's `log_crc` is not a smaller v2 `log_crc`. It is per-client with a
  pop-from-the-partner comparator, so whoever reports *second* does the
  comparison, and the agreed path bumps BOTH counters while testing only the
  reporter's for the every-fourth line. Writing it as "v2 with the seat byte
  removed" produces a server that never logs a CRC line at all.
- Adding a helpful log line to the C is not free: the log format is a
  contract, so the wrong-`--proto` warning had to become once-per-process and
  get an explicit entry in `server_diff.py`'s `C_ONLY_LINES`, which reports
  its own filter count so the list cannot grow unnoticed.
- The differential harness must sync after **every** connect. Two connects in
  flight at once make the interleaving of `accept()` against the first
  client's readable data genuinely timing-dependent in both implementations —
  that is a harness race, not a server difference, and it cost one false FAIL
  before being cornered.
