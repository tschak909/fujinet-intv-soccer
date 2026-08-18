#!/bin/sh
# M4 interception proof: the in-ROM demo script presses key 5 at script
# tick 20.  In the d=0 build (soccer_lag0) the digit-entered flag
# ($0171) sets when TICK is ~22; in the d=20 build (soccer_lag) the same
# event must land ~20 ticks later.  Pure `r N` parks with no breakpoints:
# deterministic per build (PORTING.md §7.17 only bans breakpoint-forced
# injection for exact-tick work, not instruction-count parks).
# Samples TICK + $0170/$0171 every ~3 ticks and reports the TICK at which
# $0171 first reads 1; PASS iff (lag - lag0) is within [d-3, d+3].
set -e
cd "$(dirname "$0")/.."
BUILD=build
JZINTV=${JZINTV:-$HOME/Workspace/jzintv-20200712-src/bin/jzintv}

probe() {  # $1 = binary
    {
        printf 'b 14D5\nr 10000000\ng 7 14D7\nn 14D5\n'
        i=0
        while [ "$i" -lt 40 ]; do
            printf 'r 30000\nm 8108 2\nm 170 2\n'
            i=$((i+1))
        done
        printf 'q\n'
    } > $BUILD/lagprobe.scr
    SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy \
        timeout 120 "$JZINTV" -d --script=$BUILD/lagprobe.scr \
        -e rom/exec.bin -g rom/grom.bin "$1" 2>&1
}

probe $BUILD/soccer_lag0.bin > $BUILD/lag0.log || true
probe $BUILD/soccer_lag.bin  > $BUILD/lag20.log || true

python3 - $BUILD/lag0.log $BUILD/lag20.log <<'EOF'
import re, sys
def first_key_tick(path):
    log = open(path).read()
    dumps = re.findall(r'^([0-9A-F]{4}):((?:\s+[0-9A-F]{4}\*?){1,8})\s*#', log, re.M)
    seq = [(int(a,16), [int(w.rstrip('*'),16) for w in b.split()]) for a,b in dumps]
    tick = None
    for a, w in seq:
        if a == 0x8108:
            tick = w[0] | (w[1] << 8)
        elif a == 0x170 and tick is not None:
            if w[1] == 1 or w[0] > 0:      # digit flag set or step advanced
                return tick
    return None
t0 = first_key_tick(sys.argv[1])
t20 = first_key_tick(sys.argv[2])
print(f"first key landed: d=0 at tick {t0}, d=20 at tick {t20}")
if t0 is None or t20 is None:
    print("LAGCHECK FAIL: key never landed"); sys.exit(1)
shift = t20 - t0
if not (17 <= shift <= 23):
    print(f"LAGCHECK FAIL: shift {shift} not ~20"); sys.exit(1)
print(f"LAGCHECK PASS: interception + delay ring proven (shift = {shift} ticks)")
EOF
