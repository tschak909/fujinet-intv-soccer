# In-place patch map for PBABowling.bin (word address -> as1600 expression).
# Symbols are defined in src/hook.asm / src/ram.asm / src/exec_equ.asm.
# Building with tools/dump_rom.py and NO patch file must stay byte-identical
# to the original (make verify-org -- verified).
#
# STATUS (see spikes/NOTES.md M2 for the full evidence trail): header
# relocation, all seven RNG sites, and all eleven timer-API sites are
# decoded and confirmed in the dis1600 listing.  Bowling has NO polled
# $011F/$0120 reads anywhere (pure dispatch-only input, controller-blind
# handlers) -- there is no shadow-pair operand patch on this cart.
# `make verify-patch` proves exactly the 42 words below differ from the
# original ROM.
{
    # --- Cart header ---
    # $5002/$5003: EXEC timer table pointer -> relocated table in $6000 seg.
    0x5002: "NEW_TIMER_TBL AND $FF",
    0x5003: "NEW_TIMER_TBL SHR 8",
    # $5004/$5005: start-of-game vector -> netcode init shim (falls through
    # to the original .START at $5B84).
    0x5004: "NET_START AND $FF",
    0x5005: "NET_START SHR 8",

    # --- Game RNG call sites -> canonical-RNG wrapper ---
    # Seven X_RAND2 sites, no X_RAND1 (spikes/NOTES.md M2).  The EXEC sound
    # engine advances the shared LFSR at $035E from ISR context whenever
    # noise SFX play (cheers here), and the main loop stirs it every pass,
    # so game logic must never read $035E directly -- PORTING.md §5.2.
    0x51BB: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $51BA  ball-hole pattern
    0x51BC: "NET_RAND2 AND $3FF",
    0x56BA: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $56B9  random curve
    0x56BB: "NET_RAND2 AND $3FF",
    0x59C5: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $59C4  pin fall
    0x59C6: "NET_RAND2 AND $3FF",
    0x5A73: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5A72  pin tumble
    0x5A74: "NET_RAND2 AND $3FF",
    0x5AFA: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5AF9  pin deflect
    0x5AFB: "NET_RAND2 AND $3FF",
    0x5B07: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5B06  pin scatter
    0x5B08: "NET_RAND2 AND $3FF",
    0x5D03: "((NET_RAND2 SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5D02  spare-leave pick
    0x5D04: "NET_RAND2 AND $3FF",

    # --- Timer arm/stop/set-countdown shims ---
    # All eleven sites pass R1 = the ORIGINAL header table's slot address
    # ($5025/$5029/$502D/$5031/$5035), stale after relocation (the EXEC
    # APIs recompute the slot from the header base on every call).  The
    # shims dispatch on R1 to flip a virtualized BW_ARMn flag / countdown
    # instead.  $5BAE is ONE site whose R1 walks all five slots in a loop
    # (the .START / game-over stop-all), so every shim dispatches on R1 at
    # runtime rather than being specialized per site.  $5295 is the
    # $1831 set-countdown call (R0 = new count, slot 2) -- new API surface
    # for this port family (spikes/NOTES.md M2 site table).
    0x50E4: "((BW_START_SHIM SHR 10) SHL 2) OR $0100",   # JSR R5 @ $50E3  slot 0
    0x50E5: "BW_START_SHIM AND $3FF",
    0x5234: "((BW_START_SHIM SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5233  slot 2
    0x5235: "BW_START_SHIM AND $3FF",
    0x523B: "((BW_START_SHIM SHR 10) SHL 2) OR $0100",   # JSR R5 @ $523A  slot 3
    0x523C: "BW_START_SHIM AND $3FF",
    0x531A: "((BW_START_SHIM SHR 10) SHL 2) OR $0100",   # JSR R5 @ $5319  slot 4
    0x531B: "BW_START_SHIM AND $3FF",
    0x56C6: "((BW_START_SHIM SHR 10) SHL 2) OR $0100",   # JSR R5 @ $56C5  slot 1
    0x56C7: "BW_START_SHIM AND $3FF",

    0x5219: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $5218  slot 1
    0x521A: "BW_STOP_SHIM AND $3FF",
    0x5304: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $5303  slot 2
    0x5305: "BW_STOP_SHIM AND $3FF",
    0x56B0: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $56AF  slot 0
    0x56B1: "BW_STOP_SHIM AND $3FF",
    0x5BAF: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $5BAE  slots 0-4 (loop)
    0x5BB0: "BW_STOP_SHIM AND $3FF",
    0x5FE8: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $5FE7  slot 3
    0x5FE9: "BW_STOP_SHIM AND $3FF",
    0x5FF0: "((BW_STOP_SHIM SHR 10) SHL 2) OR $0100",    # JSR R5 @ $5FEF  slot 4
    0x5FF1: "BW_STOP_SHIM AND $3FF",

    0x5296: "((BW_SETCNT_SHIM SHR 10) SHL 2) OR $0100",  # JSR R5 @ $5295  slot 2, count := R0
    0x5297: "BW_SETCNT_SHIM AND $3FF",
}
