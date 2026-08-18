; Netcode hook segment for Bowling (Mattel 1980).
;
; STATUS: header relocation, NET_START, the NET_RAND2 wrapper, and all
; three timer shims are wired into tools/patches.py (42 words, every site
; byte-checked against build/bowling.dis -- spikes/NOTES.md M2).  Bowling
; has NO polled input reads (pure dispatch-only, controller-blind
; handlers), so there is no shadow operand patch; the shadow pair below
; is engine-shaped but vestigial.
;
; The cart header's timer-table pointer ($5002) is patched to
; NEW_TIMER_TBL.  Bowling's ORIGINAL table has NO music entry (the only
; port so far without one -- all sound is X_PLAY_SFX2 streams driven from
; the per-pass sound update, never the note timer).  Entry 0 of the NEW
; table is still a stopped X_MUSIC_TICK: if any EXEC path ever re-arms
; "the first table entry" for a note, it must land on a music slot, not
; on MASTER_TICK's countdown.  Entry 1 is our master dispatcher, every
; pass.
;
; The original five game entries (table $5025, slots 4 words apart):
;   slot 0  $564F  int 1   approach/spotter animation
;   slot 1  $5125  int 1   ball-roll setup (one-shot, stops itself)
;   slot 2  $524E  int 2   ball motion (10 Hz)
;   slot 3  $592E  int 3   pin motion (6.66 Hz)
;   slot 4  $5F9C  int 5   sweep sequencer (4 Hz)
; BW_GAME_TICK reproduces all five, in table order, each on its own
; virtualized arm flag + countdown so a lockstep stall freezes every
; cadence atomically.  Reload semantics match the real EXEC exactly
; (fire when the decremented countdown hits 0, reload to the full
; interval): entries 2/3/4 pace gameplay-visible motion (ball speed!),
; where frog-bog's fire-on-negative approximation would be a visible
; 50/33/20% slowdown.

        ORG     $6000

NEW_TIMER_TBL:
        DECLE   X_MUSIC_TICK AND $FF, X_MUSIC_TICK SHR 8
        DECLE   $01, $80                ; interval $8001: stopped, one-shot
        DECLE   MASTER_TICK AND $FF, MASTER_TICK SHR 8
        DECLE   $01, $00                ; every pass, always armed
        DECLE   $00, $00                ; terminator

; ---------------------------------------------------------------------------
; NET_START -- patched start-of-game vector ($5004, original target $5B84).
; Runs after the title screen, before the EXEC main loop starts (the EXEC
; jumps here with R5 = $108F), so netcode RAM is initialized before the
; first MASTER_TICK.  Falls through to the original .START, which
; immediately STOP-alls the five slots (via BW_STOP_SHIM) and enters the
; registration prompts -- so the arm flags here just need to be sane, and
; the countdowns must hold their FULL intervals (the frog-bog seeding
; lesson) so a later arm fires on the real cadence.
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
        ; All five entries disarmed (matches the post-.START state --
        ; .START's stop-all runs before the first dispatch pass anyway),
        ; countdowns at full interval for their first arm.
        MVII    #BW_INT2, R0
        MVO     R0,     BW_CNT2
        MVII    #BW_INT3, R0
        MVO     R0,     BW_CNT3
        MVII    #BW_INT4, R0
        MVO     R0,     BW_CNT4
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
        J       BW_START

; NET_NULL_TBL: handed to the EXEC scan (via $035D) while dispatch is
; virtualized so its event dispatch resolves null pointers and never calls
; game code from real local input.  Zeros on both sides of the base cover
; negative slot indexes.  All seven real $035D installs are traced (NOTES
; M2): five distinct tables ($5051 approach, $503D return/score, $5047
; aim, $505B registration, $1906 EXEC null), two installed from inside
; dispatched handlers -- all handled generically by the null/adopt/replay
; machinery.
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
        ; frames INSIDE the dispatch.  Bowling's only game ISR is a
        ; one-shot at game over that restores $1126 itself (M2) -- no
        ; dance to respect.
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
        JSR     R5,     UPDATE_SHADOW   ; engine-shaped; no cart read exists
    IF SPIKE_RECORD <> 0
        JSR     R5,     REC_CAPTURE     ; log the live cells for this tick
    ENDI
    IF SPIKE_VIRT <> 0
        ; Virtualized local dispatch, turn-arbitered: ARB_COMPUTE picks
        ; the single controlling seat from sim state (identical on every
        ; console by lockstep), or runs the '# BOWLERS' injector.  Only
        ; that seat's ring events replay -- Bowling's handlers accept
        ; either controller, so suppression is what keeps a remote
        ; player's disc press from setting the active bowler's curve.
        JSR     R5,     VIRT_CAPTURE
        JSR     R5,     LS_TBL_ADOPT
        MVI     GAME_TBL_HI, R1
        SWAP    R1,     1
        ADD     GAME_TBL_LO, R1
        BEQ     @@mt_no_tbl
        MVO     R1,     $35D
@@mt_no_tbl:
        JSR     R5,     ARB_COMPUTE     ; ARB_SEAT := controlling seat / $FF
        JSR     R5,     SHADOW_FROM_RINGS
        MVI     ARB_SEAT, R0
        CMPI    #$FF,   R0
        BEQ     @@mt_nodisp             ; injector owned this tick
        MVO     R0,     VD_SIDE
        JSR     R5,     LS_VDISPATCH    ; the ONE controlling seat
@@mt_nodisp:
    ENDI
        JSR     R5,     BW_GAME_TICK
    IF SPIKE_VIRT <> 0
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
; ARB_COMPUTE -- the turn arbiter (spikes/NOTES.md M2, frozen rule).
; Sets ARB_SEAT to the seat whose input reaches the sim this tick, from
; sim state only:
;   registration table ($505B) live:
;     step 0 / 2 (select game, slickness)  -> seat 0 (host)
;     step 1 (# BOWLERS prompt)            -> $FF; the injector answers
;                                             with NET_COUNT + ENTER
;     step >= 3 (per-bowler weight/hand)   -> seat = BW_REG_IDX - 1
;   any other table (play, ball rolling, score view, game over):
;     seat = BW_UP_IDX (0-based bowler up)
; Clobbers R0/R1.
; ---------------------------------------------------------------------------
ARB_COMPUTE:
        PSHR    R5
        MVI     GAME_TBL_LO, R0
        CMPI    #BW_HTBL_REG AND $FF, R0
        BNEQ    @@ac_play
        MVI     GAME_TBL_HI, R0
        CMPI    #BW_HTBL_REG SHR 8, R0
        BNEQ    @@ac_play
        ; --- registration phase
        MVI     BW_REG_STEP, R0
        CMPI    #1,     R0
        BEQ     @@ac_inject
        CMPI    #3,     R0
        BGE     @@ac_perbowler
        CLRR    R0                      ; steps 0/2: host
        B       @@ac_store
@@ac_perbowler:
        MVI     BW_REG_IDX, R0          ; 1-based -> 0-based seat
        DECR    R0
        ANDI    #3,     R0
        B       @@ac_store
@@ac_inject:
        MVII    #$FF,   R0
        MVO     R0,     ARB_SEAT
        JSR     R5,     ARB_INJECT
        PULR    R7
@@ac_play:
        MVI     BW_UP_IDX, R0           ; 0-based bowler up
        ANDI    #3,     R0
@@ac_store:
        MVO     R0,     ARB_SEAT
        PULR    R7

; ---------------------------------------------------------------------------
; ARB_INJECT -- deterministic '# BOWLERS' answer.  While the registration
; step counter sits at 1 (the game is showing '# BOWLERS:'), a tick
; counter (ARB_INJ, sim state) paces two synthetic keypad events through
; the live handler, exactly as LS_VDISPATCH would deliver them:
;   tick 2: digit NET_COUNT  (handler stores count-1 and sets the
;           digit-entered flag itself)
;   tick 6: ENTER ($0B)      (advances the step machine)
; The step leaves 1 after ENTER, so the injector self-terminates; ARB_INJ
; is CRC'd and in the resync image tail.  Clobbers R0/R1/R2.
; ---------------------------------------------------------------------------
ARB_INJECT:
        PSHR    R5
        MVI     ARB_INJ, R0
        INCR    R0
        MVO     R0,     ARB_INJ
        CMPI    #2,     R0
        BEQ     @@ai_digit
        CMPI    #6,     R0
        BEQ     @@ai_enter
        PULR    R7
@@ai_digit:
        MVII    #2,     R0              ; keypad events land on slot 2
        MVO     R0,     VD_TMP
        MVI     NET_COUNT, R0           ; digit N = R0 value N (1-based)
        JSR     R5,     LS_VCALL
        PULR    R7
@@ai_enter:
        MVII    #2,     R0
        MVO     R0,     VD_TMP
        MVII    #$0B,   R0              ; ENTER event value
        JSR     R5,     LS_VCALL
        PULR    R7

; ---------------------------------------------------------------------------
; BW_GAME_TICK -- reproduces all five original timer entries at their own
; cadence, in the original table's order, with exact EXEC reload
; semantics (fire on countdown == 0, reload full interval).  Shared by
; MASTER_TICK's local path and lockstep.asm's LS_PASS.
; Clobbers R0/R1.  Returns via the caller's R5.
; ---------------------------------------------------------------------------
BW_GAME_TICK:
        PSHR    R5
        ; Entry 0 ($564F, interval 1) -- approach/spotter animation
        MVI     BW_ARM0, R0
        TSTR    R0
        BEQ     @@gt_e0_off
        JSR     R5,     BW_TICK0
@@gt_e0_off:
        ; Entry 1 ($5125, interval 1) -- ball-roll setup (stops itself)
        MVI     BW_ARM1, R0
        TSTR    R0
        BEQ     @@gt_e1_off
        JSR     R5,     BW_TICK1
@@gt_e1_off:
        ; Entry 2 ($524E, interval 2) -- ball motion
        MVI     BW_ARM2, R0
        TSTR    R0
        BEQ     @@gt_e2_off
        MVI     BW_CNT2, R0
        DECR    R0
        BNEQ    @@gt_e2_hold
        JSR     R5,     BW_TICK2
        MVII    #BW_INT2, R0
@@gt_e2_hold:
        MVO     R0,     BW_CNT2
@@gt_e2_off:
        ; Entry 3 ($592E, interval 3) -- pin motion
        MVI     BW_ARM3, R0
        TSTR    R0
        BEQ     @@gt_e3_off
        MVI     BW_CNT3, R0
        DECR    R0
        BNEQ    @@gt_e3_hold
        JSR     R5,     BW_TICK3
        MVII    #BW_INT3, R0
@@gt_e3_hold:
        MVO     R0,     BW_CNT3
@@gt_e3_off:
        ; Entry 4 ($5F9C, interval 5) -- sweep sequencer
        MVI     BW_ARM4, R0
        TSTR    R0
        BEQ     @@gt_e4_off
        MVI     BW_CNT4, R0
        DECR    R0
        BNEQ    @@gt_e4_hold
        JSR     R5,     BW_TICK4
        MVII    #BW_INT4, R0
@@gt_e4_hold:
        MVO     R0,     BW_CNT4
@@gt_e4_off:
        PULR    R7

; ---------------------------------------------------------------------------
; NET_RAND2 -- canonical-RNG wrapper for the game's seven X_RAND2 call
; sites (no X_RAND1 on this cart).  The EXEC sound engine advances the
; shared LFSR at $035E from ISR context whenever noise SFX play (cheers,
; pin scatter), so game logic must not read $035E directly: swap the
; canonical (sim-space) value in, call the EXEC routine with interrupts
; off, swap the advanced value back out.
; Preserves R1/R2 like the underlying EXEC routine; result in R0.
; ---------------------------------------------------------------------------
NET_RAND2:
        PSHR    R5
        DIS
        PSHR    R1
        PSHR    R2
        MVI     RNG_HI, R1
        SWAP    R1,     1
        MVI     RNG_LO, R2
        ADDR    R2,     R1
        MVO     R1,     EXEC_RNG
        PULR    R2
        PULR    R1
        JSR     R5,     X_RAND2
        PSHR    R1
        MVI     EXEC_RNG, R1
        MVO     R1,     RNG_LO
        SWAP    R1,     1
        MVO     R1,     RNG_HI
        PULR    R1
        EIS
        PULR    R7

; ---------------------------------------------------------------------------
; BW_STOP_SHIM / BW_START_SHIM / BW_SETCNT_SHIM -- wired into
; tools/patches.py at all eleven original timer-API call sites.  Each
; site passes R1 = the ORIGINAL header table's slot address ($5025/$5029/
; $502D/$5031/$5035 -- stale once the table is relocated); the shims
; dispatch on R1 to flip the matching virtualized arm flag / countdown.
; MUST preserve R1 and R2: the .START stop-all loop at $5BA7 walks R1
; across all five slots with R2 as its loop counter, through this shim.
; START seeds the countdown to the full interval (real X_TIMER_START
; semantics: first fire N passes after arming).  SETCNT ($1831) writes
; R0 into slot 2's countdown -- the slow-motion re-arm ($5295 passes
; R0 = 5) -- without touching the arm flag.
; ---------------------------------------------------------------------------
BW_STOP_SHIM:
        CLRR    R0
        CMPI    #BW_SLOT0, R1
        BNEQ    @@st_1
        MVO     R0,     BW_ARM0
        MOVR    R5,     R7
@@st_1: CMPI    #BW_SLOT1, R1
        BNEQ    @@st_2
        MVO     R0,     BW_ARM1
        MOVR    R5,     R7
@@st_2: CMPI    #BW_SLOT2, R1
        BNEQ    @@st_3
        MVO     R0,     BW_ARM2
        MOVR    R5,     R7
@@st_3: CMPI    #BW_SLOT3, R1
        BNEQ    @@st_4
        MVO     R0,     BW_ARM3
        MOVR    R5,     R7
@@st_4: MVO     R0,     BW_ARM4
        MOVR    R5,     R7

BW_START_SHIM:
        MVII    #1,     R0
        CMPI    #BW_SLOT0, R1
        BNEQ    @@sa_1
        MVO     R0,     BW_ARM0
        MOVR    R5,     R7
@@sa_1: CMPI    #BW_SLOT1, R1
        BNEQ    @@sa_2
        MVO     R0,     BW_ARM1
        MOVR    R5,     R7
@@sa_2: CMPI    #BW_SLOT2, R1
        BNEQ    @@sa_3
        MVO     R0,     BW_ARM2
        MVII    #BW_INT2, R0
        MVO     R0,     BW_CNT2
        MOVR    R5,     R7
@@sa_3: CMPI    #BW_SLOT3, R1
        BNEQ    @@sa_4
        MVO     R0,     BW_ARM3
        MVII    #BW_INT3, R0
        MVO     R0,     BW_CNT3
        MOVR    R5,     R7
@@sa_4: MVO     R0,     BW_ARM4
        MVII    #BW_INT4, R0
        MVO     R0,     BW_CNT4
        MOVR    R5,     R7

BW_SETCNT_SHIM:
        CMPI    #BW_SLOT2, R1           ; only slot 2 is ever SETCNT'd ($5295)
        BNEQ    @@sc_out
        MVO     R0,     BW_CNT2
@@sc_out:
        MOVR    R5,     R7

; ---------------------------------------------------------------------------
; UPDATE_SHADOW -- feed the decoded-input shadow pair from the live EXEC
; cells.  VESTIGIAL on Bowling (no cart read exists -- M2); kept
; engine-shaped so the tick path is identical across the ports.
; ---------------------------------------------------------------------------
UPDATE_SHADOW:
        MVI     EXEC_IN_L, R0
        MVO     R0,     SHADOW_CTRL
        MVI     EXEC_IN_R, R0
        MVO     R0,     SHADOW_CTRL_R
        MOVR    R5,     R7

; ---------------------------------------------------------------------------
; SHADOW_FROM_RINGS -- feed the shadow pair from the CONTROLLING seat's
; ring at the current tick (vestigial on Bowling, but kept deterministic:
; both cells get the arbiter seat's value; when the injector owns the
; tick, idle).  Clobbers R0/R1/R3.
; ---------------------------------------------------------------------------
SHADOW_FROM_RINGS:
        MVI     ARB_SEAT, R0
        CMPI    #$FF,   R0
        BNEQ    @@sf_seat
        MVII    #$40,   R0              ; injector tick: idle
        B       @@sf_store
@@sf_seat:
        SWAP    R0,     1               ; seat -> page offset (seat * $100)
        ADDI    #SEAT_RING, R0
        ADD     TICK_LO, R0
        MOVR    R0,     R3
        MVI@    R3,     R0
@@sf_store:
        MVO     R0,     SHADOW_CTRL
        MVO     R0,     SHADOW_CTRL_R
        MOVR    R5,     R7
