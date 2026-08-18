#!/usr/bin/env python3
"""Destination-phase assertion (PORTING.md §5.5, §7.25).

A CRC gate PASS can be two consoles identically stuck in the same wrong
place.  Utopia's '0'-key trap and Bowling's 4-player registration park are
the precedents; NASL Soccer has three traps of its own, and every one of
them produces byte-identical state on both sides:

  1. Both park in the KICKOFF HOLD.  ($0179 = $02.)  Nothing moves, the
     match clock never starts, checksums agree perfectly.
  2. Both park at PERIOD OVER.  ($0179 = $40.)  Its only exit is a keypad
     3 through the single handler at $58F9, which masked $3F disc fuzz can
     never produce -- so a run that reaches half time stays there forever.
  3. Both park at the FINAL WHISTLE.  $5122 is a one-instruction self-loop
     (`DECR R7`) reached from $5120 when the scores differ at game over.
     The CPU is frozen, so every dump is stable and identical.

The assertions below are keyed on the MATCH CLOCK, which is the one signal
measured to be reliable on this cart (M1/M4):

  * it only advances while $0179 == $0004, so "it moved" means real play
    actually ran -- not merely that ticks elapsed;
  * the scroll accumulator $015D-$015F is NOT usable for this.  It stayed
    at zero through forced-input runs while the clock advanced, so the
    pitch does not scroll merely because a player moves;
  * $0179 alone is not usable either.  The kickoff hold releases on its own
    timer at tick 45 regardless of input, so a live phase does not by
    itself prove any input landed.

Usage: check_dest_phase.py build/det_a.out [...]
"""
import re
import sys

DUMP_RE = re.compile(r"^([0-9A-F]{4}):((?:\s+[0-9A-F]{4}\*?){1,8})\s*#", re.M)
PC_RE = re.compile(r"^\s*(?:[0-9A-F]{4}\s+){7}([0-9A-F]{4})\s+\S+\s+\S", re.M)

CLK_BOOT = (0x2D, 0x00)          # 45:00
PARK_PC = 0x5122                 # the final-whistle self-loop


def check(path):
    text = open(path).read()
    mem = {}
    for m in DUMP_RE.finditer(text):
        addr = int(m.group(1), 16)
        for i, w in enumerate(m.group(2).split()):
            mem[addr + i] = int(w.rstrip("*"), 16)

    fail = []
    if not mem:
        return [f"{path}: no memory dumps found"]

    phase = mem.get(0x179)
    clk = (mem.get(0x174), mem.get(0x175))

    if phase is None:
        fail.append("no $0179 dump found (the run script must dump $0170-$017F)")
    elif phase == 0x02:
        fail.append("parked in the KICKOFF HOLD ($0179 = $02) -- play never "
                    "started, so the run covered no gameplay at all")
    elif phase == 0x40:
        fail.append("parked at PERIOD OVER ($0179 = $40) -- the key-3 row in "
                    "SCRIPT_TBL did not land, and disc fuzz can never "
                    "answer that prompt (§7.25)")

    if clk == (None, None):
        fail.append("no match-clock dump found ($0174/$0175)")
    elif clk == CLK_BOOT:
        fail.append(f"match clock still at 45:00 -- either play never went "
                    f"live or entry 3 (interval 5) never fired")

    # The final-whistle park: check the last register line's PC.
    pcs = PC_RE.findall(text)
    if pcs and int(pcs[-1], 16) == PARK_PC:
        fail.append(f"parked at ${PARK_PC:04X} -- the final-whistle self-loop. "
                    f"The CPU is frozen, so every checksum agrees trivially")

    # The object table carries the six players and the ball; an all-zero
    # table means the pitch was never populated.
    if not any(mem.get(a, 0) for a in range(0x31D, 0x35D)):
        fail.append("object table $031D-$035C all zero -- the pitch was "
                    "never drawn")

    if fail:
        return [f"{path}: {f}" for f in fail]

    print(f"DEST-PHASE OK ({path}): phase ${phase:02X}, match clock "
          f"{clk[0]:02X}:{clk[1]:02X} (from 45:00), pitch populated")
    return []


problems = []
for arg in sys.argv[1:] or ["build/det_a.out"]:
    problems += check(arg)

if problems:
    print("DEST-PHASE FAIL:")
    for p in problems:
        print("  -", p)
    sys.exit(1)
