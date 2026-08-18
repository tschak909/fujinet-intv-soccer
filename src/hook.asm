; Netcode hook segment for NASL Soccer (Mattel 1979).
;
; STATUS: header relocation, NET_START, both RNG wrappers and all four
; polled-input operands are wired into tools/patches.py (18 words, every
; site byte-checked against build/soccer.dis -- spikes/NOTES.md M2).  This
; is the smallest patch map of any port in the family: Soccer makes ZERO
; timer-API calls, so there are no arm/stop shims and no arm flags.
;
; The cart header's timer-table pointer ($5002) is patched to
; NEW_TIMER_TBL.  Entry 0 stays the EXEC music note timer, stopped, exactly
; as the cart's original table has it -- the music system re-arms "the first
; table entry" through the header pointer with per-note durations, so it
; must never land on MASTER_TICK's countdown.  Entry 1 is our master
; dispatcher, every pass.
;
; The original four game entries (table $501C, slots 4 words apart):
;   slot 1  $5042  int 1     scroll + ISR dance, sprites, the polled input
;                            read, and the cart's own X_SCAN call
;   slot 2  $5AB8  int 2     loose-ball motion
;   slot 3  $505F  int 5     match clock + scoreboard
;   slot 4  $503A  int $14   AI teammates (both RNG kinds)
; SC_GAME_TICK reproduces all four, in the original table's order, each on
; its own virtualized countdown so a lockstep stall freezes every cadence
; atomically.  Reload semantics match the real EXEC exactly (fire when the
; decremented countdown hits 0, reload to the FULL interval): entry 2 paces
; ball motion and entry 3 the match clock, where the fire-on-negative
; approximation would be a visible 33% / 20% slowdown (PORTING.md §7.24).
;
; ** TWO HAZARDS UNIQUE TO THIS CART -- read before editing anything here. **
;
; 1. Entry 1 calls X_SCAN itself, at $5058.  The scan therefore runs twice
;    per pass, and $035D must be re-nulled BEFORE SC_GAME_TICK as well as
;    after it; otherwise the cart's own scan dispatches real local input
;    straight into game code from inside our tick.
;
; 2. Entry 1's scroll routine L_55B6 installs the cart's own ISR and then
;    SPINS ON IT ($55E3: EIS / MVI $0166 / SARC / BC).  Every path that
;    reaches SC_GAME_TICK must have interrupts enabled, or the console hard-
;    locks.  No prior port has a mainline spin that depends on the ISR.
;    Audit every DIS you add; the ones here (NET_RAND1/2, the stall
;    injector's $0102 save/restore) are all balanced and all complete before
;    the tick is entered.

        ORG     $6000

NEW_TIMER_TBL:
        DECLE   X_MUSIC_TICK AND $FF, X_MUSIC_TICK SHR 8
        DECLE   $01, $80                ; interval $8001: stopped, one-shot
        DECLE   MASTER_TICK AND $FF, MASTER_TICK SHR 8
        DECLE   $01, $00                ; every pass, always armed
        DECLE   $00, $00                ; terminator

; ---------------------------------------------------------------------------
; NET_START -- patched start-of-game vector ($5004, original target $506A).
; Runs after the title screen, before the EXEC main loop starts (the EXEC
; jumps here with R5 = $108F), so netcode RAM is initialized before the
; first MASTER_TICK.  Falls through to the original .START.
;
; The countdowns must be seeded to their FULL intervals, not left at RAM's
; zero fill.  Real EXEC timer semantics are "N passes between fires, first
; fire N passes after arming", and a zero countdown fires on the very first
; tick -- which on Frog Bog collapsed a 3-minute round into ~30 seconds
; before a playtest caught it.  Here it would run the 45:00 match clock
; 20x fast and the ball at 2x.
; ---------------------------------------------------------------------------
NET_START:
        PSHR    R5                      ; EXEC main-loop return
        MVII    #NET_RAM, R4
        MVII    #NET_RAM_SIZE, R1
        CLRR    R0
@@zero: MVO@    R0,     R4
        DECR    R1
        BNEQ    @@zero
        MVII    #SPIKE_DELAY, R0        ; virt-dispatch delay depth (spike knob)
        MVO     R0,     DELAY_EN
        ; All four game entries are always armed (the cart never calls the
        ; timer API), so there is nothing to arm -- just the countdowns, at
        ; full interval, matching what the EXEC loads from the header.
        MVII    #SC_INT2, R0
        MVO     R0,     SC_CNT2
        MVII    #SC_INT3, R0
        MVO     R0,     SC_CNT3
        MVII    #SC_INT4, R0
        MVO     R0,     SC_CNT4
        ; Seat defaults for local builds: seat 0 of a 2-player game.  The
        ; netplay path overwrites both from the START payload.
        MVII    #2,     R0
        MVO     R0,     NET_COUNT
        ; canonical game RNG seed -- in netplay this comes from START;
        ; fixed for now so identical runs are identical by construction
        MVII    #$34,   R0
        MVO     R0,     RNG_LO
        MVII    #$12,   R0
        MVO     R0,     RNG_HI
        MVII    #$77,   R0              ; scripted-input PRNG seed (spike c)
        MVO     R0,     SLF_LO
        MVII    #$C3,   R0
        MVO     R0,     SLF_HI
        MVII    #$34,   R0              ; prev-RNG breadcrumb baseline
        MVO     R0,     RNGP_LO
        MVII    #$12,   R0
        MVO     R0,     RNGP_HI
    IF SPIKE_VIRT <> 0
        JSR     R5,     LS_RING_INIT    ; idle-fill the dispatch rings
    ENDI
    IF SPIKE_ECHO <> 0
        JSR     R5,     ECHO_TEST       ; parks with results; never returns
    ENDI
    IF NET_SESSION <> 0
        JSR     R5,     SES_MAIN        ; login/lobby; arms NET_ACTIVE or not
    ENDI
        PULR    R5
        J       SC_START

; NET_NULL_TBL: handed to the EXEC scan (via $035D) while dispatch is
; virtualized so its event dispatch resolves null pointers and never calls
; game code from real local input.  Zeros on both sides of the base cover
; negative slot indexes.
;
; Soccer installs $035D exactly ONCE, at $50A1, with the constant $5869, and
; never changes it (spikes/NOTES.md M2 #5) -- so GAME_TBL is a constant and
; the adopt/replay machinery has only ever one table to restore.  That is
; also what makes the re-null-before-tick fix for the in-tick X_SCAN safe.
NET_NULL_TBL:
        DECLE   0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        DECLE   0, 0, 0, 0, 0, 0, 0, 0, 0, 0

; ---------------------------------------------------------------------------
; MASTER_TICK -- timer entry 1 of NEW_TIMER_TBL, dispatched by the EXEC
; every main-loop pass.  May clobber R0-R3.  Returns via the dispatcher's
; R5.
; ---------------------------------------------------------------------------
MASTER_TICK:
        PSHR    R5
    IF STALL_N <> 0
        ; Stall injector (spike c): every 64th pass, busy-spin ~STALL_N
        ; frames INSIDE the dispatch (mainline).  The ISR keeps firing but
        ; $0102 sits at 0 mid-pass, so it takes its skip path: display and
        ; PLAY_NOTE continue, object motion and the rest of the pass freeze.
        ; That is exactly how a network-wait stall behaves; a skip-dispatch
        ; stall is WRONG (object motion would run on).
        ;
        ; Stalling HERE, at the top of the tick, is what makes it safe with
        ; respect to the cart's scroll dance: L_55B6 installs the game ISR,
        ; waits for it and restores the EXEC's vector all inside $5042,
        ; which SC_GAME_TICK has not called yet.  The dance is therefore
        ; never in flight while we spin, and $0101 is the EXEC default
        ; throughout.  Do not move this below SC_GAME_TICK.
        MVI     FRM_CTR, R0
        INCR    R0
        ANDI    #$3F,   R0
        MVO     R0,     FRM_CTR
        BNEQ    @@no_stall
        DIS
        MVI     $102,   R2
        CLRR    R0
        MVO     R0,     $102
        EIS
        MVII    #STALL_N * 3000, R1     ; ~15 cycles/iter, ~1 frame per 1000
@@spin: DECR    R1
        BNEQ    @@spin
        DIS
        MVO     R2,     $102
        EIS
@@no_stall:
    ENDI
    IF NET_SESSION <> 0
        MVI     NET_ACTIVE, R0
        TSTR    R0
        BEQ     @@mt_local
        JSR     R5,     LS_PASS         ; lockstep netplay path
        PULR    R7
@@mt_local:
    ENDI
        JSR     R5,     UPDATE_SHADOW
    IF SPIKE_RECORD <> 0
        JSR     R5,     REC_CAPTURE     ; log the live cells for this tick
    ENDI
    IF SPIKE_VIRT <> 0
        ; Virtualized local dispatch.  BOTH seats replay, every tick: there
        ; is no turn arbiter on this cart (see ram.asm) because the shared
        ; action handler branches on the controller index and the two teams
        ; play simultaneously.
        JSR     R5,     VIRT_CAPTURE
        JSR     R5,     LS_TBL_ADOPT
        MVI     GAME_TBL_HI, R1
        SWAP    R1,     1
        ADD     GAME_TBL_LO, R1
        BEQ     @@mt_no_tbl
        MVO     R1,     $35D
@@mt_no_tbl:
        JSR     R5,     SHADOW_FROM_RINGS
        CLRR    R0
        MVO     R0,     VD_SIDE         ; seat 0 -> $011F / MOB $031D
        MVO     R0,     VD_CTRL
        JSR     R5,     LS_VDISPATCH
        MVII    #1,     R0
        MVO     R0,     VD_SIDE         ; seat 1 -> $0120 / MOB $0335
        MVO     R0,     VD_CTRL
        JSR     R5,     LS_VDISPATCH
        ; Re-null BEFORE the tick.  Timer entry 1 calls X_SCAN itself at
        ; $5058; with the real table live that scan would dispatch REAL
        ; LOCAL input into game code from inside our tick, desyncing on the
        ; first press.  See the hazard note at the top of this file.
        JSR     R5,     LS_TBL_ADOPT
        MVII    #NET_NULL_TBL+4, R0
        MVO     R0,     $35D
    ENDI
        JSR     R5,     SC_GAME_TICK
    IF SPIKE_VIRT <> 0
        JSR     R5,     SC_POSSESSION   ; ARB_SEAT for NAME_DRAW (display only)
        JSR     R5,     LS_TBL_ADOPT
        MVII    #NET_NULL_TBL+4, R0
        MVO     R0,     $35D
    ENDI
    IF SPIKE_TRACE <> 0
        JSR     R5,     TRACE_TICK
    ELSE
        ; sim tick counter (16-bit across two 8-bit cells)
        MVI     TICK_LO, R0
        INCR    R0
        MVO     R0,     TICK_LO
        CMPI    #$100,  R0
        BNEQ    @@mt_out
        MVI     TICK_HI, R0
        INCR    R0
        MVO     R0,     TICK_HI
    ENDI
@@mt_out:
        PULR    R7

; ---------------------------------------------------------------------------
; SC_GAME_TICK -- reproduces all four original timer entries at their own
; cadence, in the original table's order, with exact EXEC reload semantics
; (fire on countdown == 0, reload full interval).  Shared by MASTER_TICK's
; local path and lockstep.asm's LS_PASS.
;
; No arm flags and no arm/stop shims: the cart makes zero timer-API calls,
; so all four entries are armed by the header and stay armed forever.
;
; The store-after-JSR shape is deliberate.  Frog Bog restructured this into
; store-before-JSR and it took `make rig` from clean to zero matching CRC
; pairs while `make det` stayed green -- the entry bodies can re-enter the
; dispatcher's view of the countdown.
;
; Clobbers R0/R1.  Returns via the caller's R5.
; ---------------------------------------------------------------------------
SC_GAME_TICK:
        PSHR    R5
        ; Entry 1 ($5042, interval 1) -- scroll + ISR dance, sprites, the
        ; polled input read, X_SCAN.  Interval 1, so unconditional.
        JSR     R5,     SC_TICK1
        ; Entry 2 ($5AB8, interval 2) -- loose-ball motion
        MVI     SC_CNT2, R0
        DECR    R0
        BNEQ    @@gt_e2_hold
        JSR     R5,     SC_TICK2
        MVII    #SC_INT2, R0
@@gt_e2_hold:
        MVO     R0,     SC_CNT2
        ; Entry 3 ($505F, interval 5) -- match clock + scoreboard
        MVI     SC_CNT3, R0
        DECR    R0
        BNEQ    @@gt_e3_hold
        JSR     R5,     SC_TICK3
        MVII    #SC_INT3, R0
@@gt_e3_hold:
        MVO     R0,     SC_CNT3
        ; Entry 4 ($503A, interval $14) -- AI teammates
        MVI     SC_CNT4, R0
        DECR    R0
        BNEQ    @@gt_e4_hold
        JSR     R5,     SC_TICK4
        MVII    #SC_INT4, R0
@@gt_e4_hold:
        MVO     R0,     SC_CNT4
        PULR    R7

; ---------------------------------------------------------------------------
; NET_RAND1 / NET_RAND2 -- canonical-RNG wrappers for the game's five RAND
; call sites (three X_RAND1 at $594F/$5BC9/$5FF0, two X_RAND2 at
; $58E7/$5BD1; spikes/NOTES.md M2, all confirmed genuine JSR instructions).
; The EXEC sound engine advances the shared LFSR at $035E from ISR context
; whenever noise SFX play -- and this cart plays whistles and crowd cheers
; -- so game logic must not read $035E directly: swap the canonical
; (sim-space) value in, call the EXEC routine with interrupts off, swap the
; advanced value back out.
;
; The DIS/EIS pair is balanced and completes before SC_GAME_TICK is entered,
; so it cannot strand the scroll dance's ISR spin (hazard 2 at the top).
; Preserves R1/R2 like the underlying EXEC routines; result in R0.
; ---------------------------------------------------------------------------
NET_RAND1:
        PSHR    R5
        DIS
        JSR     R5,     @@swap_in
        JSR     R5,     X_RAND1
        B       @@swap_out

NET_RAND2:
        PSHR    R5
        DIS
        JSR     R5,     @@swap_in
        JSR     R5,     X_RAND2
@@swap_out:
        PSHR    R1
        MVI     EXEC_RNG, R1
        MVO     R1,     RNG_LO
        SWAP    R1,     1
        MVO     R1,     RNG_HI
        PULR    R1
        EIS
        PULR    R7

@@swap_in:
        PSHR    R1
        PSHR    R2
        MVI     RNG_HI, R1
        SWAP    R1,     1
        MVI     RNG_LO, R2
        ADDR    R2,     R1
        MVO     R1,     EXEC_RNG
        PULR    R2
        PULR    R1
        MOVR    R5,     R7

; ---------------------------------------------------------------------------
; UPDATE_SHADOW -- feed the decoded-input shadow pair from the live EXEC
; cells.  LOAD-BEARING on this cart: four patched cart operands read the
; pair, and slot 0 of the handler table is null, so these two cells are the
; entire movement path for both teams.
; ---------------------------------------------------------------------------
UPDATE_SHADOW:
        MVI     EXEC_IN_L, R0
        MVO     R0,     SHADOW_CTRL
        MVI     EXEC_IN_R, R0
        MVO     R0,     SHADOW_CTRL_R
        MOVR    R5,     R7

; ---------------------------------------------------------------------------
; SHADOW_FROM_RINGS -- feed the polled pair from the per-seat rings at the
; current tick.  PORTING.md §7.20.
;
; ** SEAT-ABSOLUTE, NOT SEAT-RELATIVE. **  Seat 0 always feeds SHADOW_CTRL
; (the cell the cart reads for MOB $031D) and seat 1 always feeds
; SHADOW_CTRL_R (MOB $0335), on BOTH consoles, regardless of which seat we
; are.  Feeding "us" and "them" instead would make each console drive the
; wrong team.
;
; This must be called from BOTH MASTER_TICK's virt path AND LS_PASS.
; Omitting the LS_PASS call assembles, runs, and passes `make det`
; completely clean -- det is a single process, so both "sides" read the same
; live cells -- and fails only on a real two-console rig.  That is exactly
; the bug Frog Bog paid for.
;
; Clobbers R0/R3.
; ---------------------------------------------------------------------------
SHADOW_FROM_RINGS:
        MVII    #SEAT_RING, R3          ; seat 0 page
        ADD     TICK_LO, R3
        MVI@    R3,     R0
        MVO     R0,     SHADOW_CTRL
        MVII    #SEAT_RING + $100, R3   ; seat 1 page
        ADD     TICK_LO, R3
        MVI@    R3,     R0
        MVO     R0,     SHADOW_CTRL_R
        MOVR    R5,     R7

; ---------------------------------------------------------------------------
; SC_POSSESSION -- ARB_SEAT := the seat holding the ball, for NAME_DRAW.
; $0173 is the cart's possession cell: 0 = seat 0's controlled MOB ($031D),
; 3 = seat 1's ($0335), $FF = loose ball (keep the previous value so the
; highlight does not flicker on every stray touch).
;
; DISPLAY ONLY.  It is derived from sim state, so it is identical on every
; console by lockstep, but it gates nothing and therefore needs no CRC or
; resync-image entry.  Clobbers R0.
; ---------------------------------------------------------------------------
SC_POSSESSION:
        MVI     SC_POSSESS, R0
        CMPI    #$FF,   R0
        BEQ     @@sp_out
        TSTR    R0
        BEQ     @@sp_store
        MVII    #1,     R0
@@sp_store:
        MVO     R0,     ARB_SEAT
@@sp_out:
        MOVR    R5,     R7
