#!/bin/sh
# M3 behavioral gate: drive the HOOK build (relocated timer table + shims,
# no virtualization) through the real registration flow and one delivery,
# by forcing the EXEC scan's left-port read (b $1527, force R2 with the
# raw ACTIVE-LOW byte -- PORTING.md §7.12).  Verifies:
#   - the registration step machine advances (relocated table + MASTER_TICK
#     dispatching = the game runs at all)
#   - the timer shims work (approach/roll/pin/sweep entries arm, fire, and
#     disarm across a delivery -- BW_ARM0-4 / BW_CNT2-4)
#   - the turn rotates ($01B2 advances after the delivery completes)
# This is a smoke gate, not the human feel-test -- run `make run-hook`
# interactively for that.  Breakpoint-forced injection is not run-to-run
# deterministic (§7.17): assert coarse outcomes only, never exact ticks.
# Usage: run_hookcheck.sh [hook|virt]
#   hook (default): the real-dispatch build -- the M3 gate.
#   virt: the same injected presses through the RING+ARBITER replay path
#         (SPIKE_VIRT, d=0) -- the M5 virt==hook equivalence check.  The
#         '# BOWLERS' presses are skipped: ARB_INJECT answers that prompt
#         in virtualized builds.  Identical outcome cells across both
#         modes confirm the replay path is timeline-equivalent to the
#         real scan (PORTING.md §5.7's check, adapted).
set -e
cd "$(dirname "$0")/.."
BUILD=build
JZINTV=${JZINTV:-$HOME/Workspace/jzintv-20200712-src/bin/jzintv}
MODE=${1:-hook}
BIN=$BUILD/soccer_$MODE.bin
make -s $BIN >/dev/null

# raw ACTIVE-LOW port bytes (port value = $FF XOR pressed-bits)
K5=BD; K2=BE; K8=BB; K9=DB; KE=D7      # keypad 5/2/8/9/ENTER
DN=FB                                   # disc north (pressed $04)
BL=9F; BR=3F                            # bottom-left $60, bottom-right $C0

press() {  # $1 = active-low byte, $2 = held stops (default 4)
    n=${2:-4}
    printf 'b 1527\nr 1000000\ng 2 %s\n' "$1"
    i=1
    while [ "$i" -lt "$n" ]; do printf 'r 20000\ng 2 %s\n' "$1"; i=$((i+1)); done
    printf 'n 1527\nr 80000\n'          # release: ~8 idle passes
}
pressR() {  # same, at the RIGHT port read ($152C -> stop at $152E):
    n=${2:-4} # seat 1's input in the virt/arbiter model
    printf 'b 152E\nr 1000000\ng 2 %s\n' "$1"
    i=1
    while [ "$i" -lt "$n" ]; do printf 'r 20000\ng 2 %s\n' "$1"; i=$((i+1)); done
    printf 'n 152E\nr 80000\n'
}
waitp() {  # $1 = approx passes to run without forcing
    printf 'r %d\n' $(( $1 * 10000 ))
}
# the game's live handler table: real $035D in hook mode; the adopted
# GAME_TBL ($80C0/1) in virt mode ($035D reads as the null table there)
dumptbl() {
    if [ "$MODE" = hook ]; then printf 'm 358 8\n'; else printf 'm 80C0 8\n'; fi
}

{
    printf 'b 14D5\nr 10000000\ng 7 14D7\nn 14D5\n'
    waitp 40                             # .START, SELECT GAME: up
    printf 'm 170 8\n'                   # step/flag/gametype/nbowl (pre)
    press $K5;  press $KE                # BOWLING -> step 1 (# BOWLERS)
    if [ "$MODE" = hook ]; then
        press $K2;  press $KE            # 2 bowlers -> step 2 (SLICKNESS)
    else
        waitp 30                         # ARB_INJECT answers the count
    fi
    press $K5;  press $KE                # slickness 5 -> BOWLER 1
    printf 'm 170 8\nm 1B0 4\n'          # step>=3, reg idx
    press $K8;  press $KE                # weight
    press $K9;  press $KE                # hand RIGHT -> BOWLER 2
    printf 'm 170 8\nm 1B0 4\n'
    if [ "$MODE" = hook ]; then
        press $K8;  press $KE            # bowler 2 weight (either pad works
        press $K9;  press $KE            #  through the real dispatch)
    else
        pressR $K8; pressR $KE           # bowler 2 = SEAT 1: the arbiter
        pressR $K9; pressR $KE           #  only accepts the right pad here
    fi
    waitp 60                             # alley draw, rack, first gong
    printf 'm 170 8\nm 1A0 4\n'; dumptbl
    press $DN 3                          # disc: pick up ball
    waitp 10
    dumptbl                              # expect the aim table ($5047)
    press $BL 4                          # step position once
    press $BR 14                         # hold aim; release starts approach
    waitp 8
    printf 'm 8100 8\nm 100 8\n'         # BW_ARM0 armed? $0103 = 4?
    press $DN 3                          # disc edge: set curve
    waitp 900                            # approach (~180 passes at len 4) +
                                         # roll + pins + sweep + scoring
    printf 'm 1B0 8\nm 8100 8\n'; dumptbl
    # --- ball 2 (same bowler unless ball 1 was a strike) ---
    press $DN 3                          # pick up
    waitp 10
    press $BR 14                         # aim hold + release
    waitp 900                            # full second delivery
    printf 'm 1A0 8\nm 1B0 8\nm 8100 8\nm 8196 8\nm 200 F0\n'; dumptbl
    printf 'q\n'
} > $BUILD/hookcheck.scr

SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy \
    timeout 300 "$JZINTV" -d --script=$BUILD/hookcheck.scr \
    -e rom/exec.bin -g rom/grom.bin "$BIN" \
    > $BUILD/hookcheck_$MODE.log 2>&1 || true

MODE="$MODE" python3 - "$BUILD/hookcheck_$MODE.log" <<'EOF'
import os, re, sys
log = open(sys.argv[1]).read()
# collect memory dumps in order: {addr: [words...]} appearances
dumps = re.findall(r'^([0-9A-F]{4}):((?:\s+[0-9A-F]{4}\*?){1,8})\s*#', log, re.M)
seq = [(int(a,16), [int(w.rstrip('*'),16) for w in b.split()]) for a,b in dumps]
def nth(addr, n):
    hits = [w for a,w in seq if a == addr]
    return hits[n] if n < len(hits) else None
fail = []
# $0170 dumps: pre-registration, after slickness, after bowler 1.
# ($0170/$0171 are REUSED as scratch during play -- 10th-frame path reads
# them -- so no assertions on the post-play dump.)
pre  = nth(0x170, 0); mid1 = nth(0x170, 1); mid2 = nth(0x170, 2)
if not pre or pre[0] != 0:           fail.append(f"initial step != 0: {pre}")
if not mid1 or mid1[0] < 3:          fail.append(f"step after slickness < 3: {mid1}")
if not mid1 or mid1[3] != 1:         fail.append(f"game type != BOWLING: {mid1}")
if not mid1 or mid1[4] != 1:         fail.append(f"# bowlers-1 != 1: {mid1}")
# $01B0 dumps during registration: [., regidx, ...]
reg1 = nth(0x1B0, 0); reg2 = nth(0x1B0, 1)
if not reg1 or reg1[1] != 1:         fail.append(f"BOWLER 1 reg idx != 1: {reg1}")
if not reg2 or reg2[1] != 2:         fail.append(f"BOWLER 2 reg idx != 2: {reg2}")
# handler tables: real $035D (word 5 of m 358 8) in hook mode; adopted
# GAME_TBL lo/hi ($80C0/1) in virt mode
if os.environ.get("MODE") == "virt":
    tbls = [(w[0] & 0xFF) | ((w[1] & 0xFF) << 8) for a,w in seq if a == 0x80C0]
else:
    tbls = [w[5] for a,w in seq if a == 0x358]
if not tbls or tbls[0] != 0x503D:    fail.append(f"gong-wait table != $503D: {tbls[:1]}")
if len(tbls) > 1 and tbls[1] != 0x5047: fail.append(f"post-pickup table != $5047 (aim): {tbls[1]:04X}")
# shim evidence: BW_ARM0 ($8102 = word 2 of m 8100 8) armed during approach
arms = [w[2] for a,w in seq if a == 0x8100]
if not arms or arms[0] != 1:         fail.append(f"BW_ARM0 not armed during approach: {arms[:1]}")
# $0103 == 4 during the aim/approach phase (game-written pass length)
p103 = nth(0x100, 0)
if not p103 or p103[3] != 4:         fail.append(f"$0103 != 4 during approach: {p103}")
# after BOTH balls of frame 1: bowler-up advanced to 1 (a strike advances
# after ball 1; otherwise ball 2 ends the frame -- either way it moved)
post = nth(0x1B0, 3)
if not post or post[2] != 1:         fail.append(f"bowler-up did not advance to 1: {post}")
if len(tbls) < 3 or tbls[-1] != 0x503D: fail.append(f"final table != $503D: {tbls}")
if len(arms) < 2 or arms[-1] != 0:   fail.append(f"BW_ARM0 not disarmed after delivery: {arms}")
if fail:
    print("HOOKCHECK FAIL"); [print("  -", f) for f in fail]
    sys.exit(1)
print("HOOKCHECK PASS: registration walked, delivery completed, turn rotated,")
print("  shims exercised (ARM0 armed mid-approach, $0103=4 in aim, final table $503D)")
EOF
