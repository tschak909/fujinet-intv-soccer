# In-place patch map for NASLSoccer.bin (word address -> as1600 expression).
# Symbols are defined in src/hook.asm / src/ram.asm / src/exec_equ.asm.
# Building with tools/dump_rom.py and NO patch file must stay byte-identical
# to the original (make verify-org -- verified).
#
# STATUS (see spikes/NOTES.md M2 for the full evidence trail): header
# relocation, all five RNG sites and all four polled-input operands are
# decoded and confirmed in the dis1600 listing.  Soccer makes ZERO timer-API
# calls ($181E/$1831/$1838/$1844), so unlike Bowling and Frog Bog there are
# no arm/stop/set-countdown shims and no shim patch sites at all.
# `make verify-patch` proves exactly the 18 words below differ from the
# original ROM -- the smallest patch map of any port in this family.
{
    # --- Cart header ---
    # $5002/$5003: EXEC timer table pointer -> relocated table in $6000 seg.
    0x5002: "NEW_TIMER_TBL AND $FF",
    0x5003: "NEW_TIMER_TBL SHR 8",
    # $5004/$5005: start-of-game vector -> netcode init shim (falls through
    # to the original .START at $506A).
    0x5004: "NET_START AND $FF",
    0x5005: "NET_START SHR 8",

    # --- Game RNG call sites -> canonical-RNG wrappers ---
    # Soccer uses BOTH EXEC entries: three X_RAND1 ($167D) and two X_RAND2
    # ($169E).  Only Armor Battle and Frog Bog needed both before.  The EXEC
    # sound engine advances the shared LFSR at $035E from ISR context while
    # effects play (whistles, crowd cheers at a goal), and the main loop
    # stirs it every pass, so game logic must never read $035E directly --
    # PORTING.md §5.2.  Each site is the 3-word `JSR R5,target` form
    # (0004 / 0114 / lo), so the two operand words follow the opcode.
    0x5950: "((NET_RAND1 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $594F
    0x5951: "NET_RAND1 AND $3FF",
    0x5BCA: "((NET_RAND1 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5BC9  AI teammates
    0x5BCB: "NET_RAND1 AND $3FF",
    0x5FF1: "((NET_RAND1 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5FF0  (4 Hz entry)
    0x5FF2: "NET_RAND1 AND $3FF",
    0x58E8: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $58E7
    0x58E9: "NET_RAND2 AND $3FF",
    0x5BD2: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5BD1  AI teammates
    0x5BD3: "NET_RAND2 AND $3FF",

    # --- Polled controller reads -> the shadow pair ---
    # Soccer is a HYBRID poll+dispatch cart (PORTING.md §5.3 surfaces 1 and
    # 2 both live), and the polls are what actually move the players -- slot
    # 0 of the handler table at $5869 is NULL, so no disc event ever reaches
    # the sim through the dispatch.  These four operands are the whole
    # movement path.
    #
    # $57F0 and $5817 are POINTER SETUPS, not direct reads: the loop at
    # $57F5 does `MVI@ R2,R0 ... INCR R2` to walk $011F then $0120 while
    # stepping the MOB record from $031D to $0335.  One patched immediate
    # therefore serves BOTH seats -- which is only correct because
    # SHADOW_CTRL/SHADOW_CTRL_R are consecutive ($8140/$8141 in ram.asm).
    # Do not separate them.
    #
    # All four instructions take a full 16-bit operand word (02BA/02B9/0284
    # + the address), so $8140 drops straight in with no SDBD.
    0x57F1: "SHADOW_CTRL",      # $57F0 MVII #$011F,R2 -- free-play movement poll,
                                #       both seats via INCR R2 (needs the pair)
    0x5818: "SHADOW_CTRL",      # $5817 MVII #$011F,R1 -- restart poll, seat
                                #       selected by $0173 via INCR R1
    0x5884: "SHADOW_CTRL",      # $5883 MVI $011F,R4 -- action handler, ctrl 0
    0x588A: "SHADOW_CTRL_R",    # $5889 MVI $0120,R4 -- action handler, ctrl 1
}
