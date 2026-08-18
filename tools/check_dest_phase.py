#!/usr/bin/env python3
"""Destination-phase assertion for the det gate (PORTING.md §5.5).

A det PASS can be two runs identically stuck in the same wrong place
(Utopia's '0'-key trap) -- and Bowling is MOSTLY prompts, so the trap is
acute.  This asserts the scripted run actually got THROUGH registration
into play: after the park,
  * $0174 (# bowlers - 1) must be 1  -- the injector answered the count
  * $0173 (game type)     must be 1  -- key 5 = BOWLING landed
  * $035D must not be the registration table $505B
  * the object table must contain nonzero entries (the alley is live)
Usage: check_dest_phase.py build/det_a.out
"""
import re
import sys

DUMP_RE = re.compile(r"^([0-9A-F]{4}):((?:\s+[0-9A-F]{4}\*?){1,8})\s*#", re.M)

mem = {}
for m in DUMP_RE.finditer(open(sys.argv[1]).read()):
    addr = int(m.group(1), 16)
    for i, w in enumerate(m.group(2).split()):
        mem[addr + i] = int(w.rstrip("*"), 16)

fail = []
if mem.get(0x174) != 1:
    fail.append(f"$0174 (#bowlers-1) = {mem.get(0x174)}, want 1 -- injector never answered?")
if mem.get(0x173) != 1:
    fail.append(f"$0173 (game type) = {mem.get(0x173)}, want 1 (BOWLING)")
tbl = (mem.get(0x80C0, 0) & 0xFF) | ((mem.get(0x80C1, 0) & 0xFF) << 8)
if tbl == 0x505B:
    fail.append("adopted GAME_TBL is the registration table $505B -- parked in a prompt")
if tbl == 0:
    fail.append("no GAME_TBL dump found (run_det.sh must dump $80C0)")
objs = [mem.get(a, 0) for a in range(0x31D, 0x35D)]
if not any(objs):
    fail.append("object table all zero -- alley never drawn")

if fail:
    print("DEST-PHASE FAIL:")
    for f in fail:
        print("  -", f)
    sys.exit(1)
print(f"DEST-PHASE OK: registration completed (type={mem.get(0x173)}, "
      f"bowlers={mem.get(0x174,0)+1}), parked in play, GAME_TBL=${tbl:04X}")
