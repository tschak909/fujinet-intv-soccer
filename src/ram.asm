; Netcode RAM layout -- PiRTO II cart RAM, 8-bit cells.
; Declare only $8000-$9BFF in the cfg: $9C00-$9FFF is the FujiNet mailbox,
; and claiming it breaks jzIntv's --fujinet peripheral (AND-ed bus reads).
;
; IMPORTANT -- $8000-$807F is a STIC decode alias and must stay UNUSED:
; the STIC only partially decodes its address, so its control registers
; also respond at $4000, $8000 and $C000.  Nothing may live below $8080.
;
; The engine is seat-indexed throughout (inherited from Bowling, the first
; 2-4 player port): NET_SEAT + NET_COUNT replace the old binary NET_ROLE,
; the input rings are one page per seat (decoded at SEAT_RING + seat*$100,
; keypad at SEAT_KP + seat*$100), and watermarks are per remote seat.
;
; SOCCER IS STRICTLY 2 SEATS, AND THE TURN ARBITER IS GONE.  Bowling needed
; it because its handlers are controller-blind, so any seat's disc press
; would have set the active bowler's curve.  Soccer's shared action handler
; branches on the controller index the dispatch passes ($5886 TSTR R1) and
; both teams play at once, so there is nothing to arbitrate and suppressing
; either seat would drop half the input.  Both seats replay every tick.

NET_RAM         EQU     $8080   ; base of netcode state (zeroed by NET_START)
NET_RAM_SIZE    EQU     $0180   ; $8080-$81FF zeroed at start

; --- Virtualized game timer state ------------------------------------------
; Soccer makes ZERO timer-API calls, so all four game entries are always
; armed: no arm flags, only the three countdowns for intervals 2/5/$14.
; These ARE sim state -- CRC tail, debug.asm TRACE_RANGES and the resync
; image tail must all agree about them.
;
; The countdowns deliberately sit at the addresses Bowling used for
; BW_CNT2/3/4, and Bowling's arm-flag and arbiter cells are redeclared here
; as always-zero spares rather than being reclaimed.  That keeps every
; IMG_* constant, every resync bounds guard and the 14-entry RS_TAILTBL
; byte-identical to the layout Bowling proved, at a cost of seven dead wire
; bytes in a once-per-resync event.  PORTING.md §7.16 is the lesson being
; bought off here: the last tail growth silently broke a hardcoded bounds
; check and only the m4 verdict noticed.  If the tail ever genuinely has to
; grow, do the full sweep then.
SC_CNT2         EQU     $8196   ; countdown, entry 2 (interval 2, ball motion)
SC_CNT3         EQU     $8197   ; countdown, entry 3 (interval 5, match clock)
SC_CNT4         EQU     $8198   ; countdown, entry 4 (interval $14, AI)
RS_SPARE0       EQU     $8102   ; ] always zero: kept only so the image tail
RS_SPARE        EQU     $8103   ; ] layout and every bounds constant stay
RS_SPARE1       EQU     $810F   ; ] exactly as Bowling proved them
RS_SPARE2       EQU     $8199
RS_SPARE3       EQU     $819A
RS_SPARE4       EQU     $819B

DELAY_EN        EQU     $8105   ; virt-dispatch delay depth in game ticks
                                ;  (0 = same-tick dispatch, stock feel)
RNG_LO          EQU     $8106   ; canonical game RNG (mirrors $035E across
RNG_HI          EQU     $8107   ;  sim ticks)
TICK_LO         EQU     $8108   ; 16-bit sim (game) tick counter
TICK_HI         EQU     $8109
SLF_LO          EQU     $810A   ; scripted-input PRNG state (spike c)
SLF_HI          EQU     $810B
FRM_CTR         EQU     $810C   ; frame counter for the stall injector
SCR_IDX         EQU     $810D   ; demo-script row offset ($FF = done -> fuzz)
SCR_CNT         EQU     $810E   ; ticks consumed in the current script row
MB_DEV          EQU     $8114   ; mailbox transaction arguments
MB_CMD          EQU     $8115
MB_NPARAM       EQU     $8116
MB_TXLEN_LO     EQU     $8117
MB_TXLEN_HI     EQU     $8118
MB_OK           EQU     $8119   ; 1 = last transaction ACKed
MB_ERR          EQU     $811A   ; FN_ERR / status code (0 = timeout)
MB_PMAX_LO      EQU     $811B   ; worst-case ACKSEQ poll iterations seen
MB_PMAX_HI      EQU     $811C
NAVAIL_LO       EQU     $811D   ; NET_STATUS bytes-available
NAVAIL_HI       EQU     $811E
NREQ_LO         EQU     $8130   ; NET_READ/WRITE length argument
NREQ_HI         EQU     $8131
NGOT_LO         EQU     $8132   ; NET_READ actual byte count
NGOT_HI         EQU     $8133

FIRSTC_LO       EQU     $8110   ; (spike c) tick+1 of first game RNG use
FIRSTC_HI       EQU     $8111
RNGP_LO         EQU     $8112   ; (spike c) previous canonical RNG
RNGP_HI         EQU     $8113

RX_WR           EQU     $8134   ; net stream accumulator write index (mod 256)
RX_RD           EQU     $8135   ; read index
NAME_BUF        EQU     $8150   ; own player name, 8 cells + NUL
NAME_LEN        EQU     $8159
MENU_SEL        EQU     $815A   ; lobby cursor index
MENU_PREV       EQU     $815B   ; previous raw controller value (edge detect)
LOBBY_CNT       EQU     $815C   ; entries in LOBBY_CACHE
SES_TMR_LO      EQU     $815D   ; lobby refresh pacing counter
SES_TMR_HI      EQU     $815E
NET_SEAT        EQU     $8160   ; this console's seat, 0-3 (0 = host)
NET_DELAY       EQU     $8161   ; lockstep input delay d (game ticks)
NET_ACTIVE      EQU     $8162   ; 1 = lockstep netplay engaged
NET_DROPPED     EQU     $8163   ; 1 = peer gone / timeout
SES_STAT        EQU     $8166   ; session progress/error marker (UI/debug)
CRC_PH          EQU     $8167   ; crc send phase counter
LS_TMPB         EQU     $8168   ; lockstep scratch
LS_TMPB2        EQU     $8169
LS_FROZE        EQU     $816A   ; 1 = ISR phase counter currently frozen
LS_SAVE102      EQU     $816B   ; saved $0102 during a stall
LS_WAITC_LO     EQU     $816C   ; gate pump-round counter
LS_WAITC_HI     EQU     $816D
PP_TMP          EQU     $816E   ; pump scratch
SES_SAVE102     EQU     $816F   ; ISR phase counter saved across the session
RESYNC_HOLD     EQU     $8090   ; 1 = sim held for a state resync
RS_R_LO         EQU     $8091   ; agreed resume tick R
RS_R_HI         EQU     $8092
RS_TO_LO        EQU     $8093   ; hold timeout pump counter
RS_TO_HI        EQU     $8094
RS_TMP          EQU     $8095
RS_POS_LO       EQU     $8096   ; serializer/applier image position
RS_POS_HI       EQU     $8097
RS_TMP2         EQU     $8098
GAME_TBL_LO     EQU     $80C0   ; game's live input-handler table ($035D),
GAME_TBL_HI     EQU     $80C1   ;  captured around each game tick
VD_TMP          EQU     $80C2   ; virtual dispatcher scratch
VD_SIDE         EQU     $80C3   ; SEAT whose ring the dispatcher reads (0-3)
VD_CUR          EQU     $80C4
VD_PREV         EQU     $80C5
VD_KP           EQU     $80C6
VD_KPPRE        EQU     $80C7

; --- Seat state ------------------------------------------------------------
NET_COUNT       EQU     $819D   ; players this match (always 2 on this cart)
ARB_SEAT        EQU     $819E   ; DISPLAY ONLY on this cart: the seat holding
                                ;  the ball, derived from $0173 after each
                                ;  tick so NAME_DRAW can highlight whoever is
                                ;  in possession.  It gates NOTHING in the
                                ;  sim -- see the arbiter note at the top --
                                ;  and being purely derived it needs no CRC
                                ;  or image entry.
RS_SPARE5       EQU     $819F   ; was Bowling's ARB_INJ; always zero here
SEAT_WM         EQU     $81A0   ; 4 x [wm_lo, wm_hi] per-seat remote input
                                ;  watermarks ($81A0-$81A7); own seat unused
VD_CTRL         EQU     $81A8   ; controller index passed to handlers in R1.
                                ;  LOAD-BEARING here: it tracks VD_SIDE, and
                                ;  the shared action body at $587D branches
                                ;  on it ($5886 TSTR R1) to pick $011F/$031D
                                ;  vs $0120/$0335.
ARB_TMP         EQU     $81A9   ; possession-derivation scratch
ROOM_CNT        EQU     $81AA   ; pre-match waiting-room member count
                                ;  (0/1 = browsing the lobby, 2 = full room)
ROOM_HOST       EQU     $81AB   ; 1 = we are roster slot 0 (ENTER sends GO)
LEFT_SEAT       EQU     $81AC   ; seat of whoever ended the match (PEER_LEFT)
LEFT_NAME       EQU     $81B0   ; leaver's name for the terminal screen (8+NUL)
NAME_TBL        EQU     $81C0   ; 4 x 9 (name8 + NUL), seat-ordered roster
                                ;  from the START payload ($81C0-$81E3)

; Field diagnostics.  A live session over real hardware leaves no log, so
; these saturating counters are the only evidence an incident produces --
; dump them with `m 8180 4` after a bad game.
DIAG_SLIP       EQU     $8180   ; parser resyncs (byte stream had slipped)
DIAG_REJ        EQU     $8181   ; STATE chunks refused by the resync guards
DIAG_TMO        EQU     $8182   ; mailbox transactions that timed out
DIAG_ERR        EQU     $8183   ; mailbox transactions that replied an error

UI_COLOR        EQU     $818B   ; current text colour, palette index 0-15
                                ;  (UI_CLS resets it to white)

; Live performance HUD (NET_HUD builds only -- see src/netcode/hud.asm).
HUD_PLL         EQU     $8190   ; mailbox poll iterations this window, 16-bit
HUD_PLH         EQU     $8191   ;  (the high cell is what gets displayed)
HUD_STL         EQU     $8192   ; gate stall rounds this window (saturating)
HUD_HLD         EQU     $8193   ; resync-hold pump rounds this window
HUD_LEAD        EQU     $8194   ; smallest (remote watermark - tick) seen, 0-15
HUD_RSY         EQU     $8195   ; resyncs completed since the session started

RS_PEND         EQU     $8187   ; 1 = resync wanted, waiting for gong-wait
RS_PTMO         EQU     $8188   ; game ticks waited so far
RS_WAITED       EQU     $8189   ; ticks the last resync waited (diagnostic)
RS_GATE         EQU     $818A   ; why the last push fired: 1 = quiescent, 2 = cap

PEER_SCR        EQU     $8185   ; 1 = peer-left screen up, sim stopped for good
PEER_WHY        EQU     $8186   ; 1 = server said PEER_LEFT, 0 = we timed out

RXACC           EQU     $8200   ; 256-byte circular net stream accumulator
FRMBUF          EQU     $8300   ; current frame, linear (len,type,payload)
LOBBY_CACHE     EQU     $8380   ; last LOBBY payload (count + 9/entry)

; --- Per-seat input rings (one 256-cell page per seat) ---------------------
; Decoded-input rings: SEAT_RING + seat*$100, $8400-$87FF.
; Keypad-cell rings:   SEAT_KP   + seat*$100, $8800-$8BFF.
; "Local" is just SEAT_RING[NET_SEAT]; the old LOC/RMT split is gone.
; LS_RING_INIT idle-fills all eight pages (decoded $40, keypad 0).
SEAT_RING       EQU     $8400
SEAT_KP         EQU     $8800

OWN_CRC         EQU     $8C00   ; 8 x [tick_lo, tick_hi, crc_lo, crc_hi]
                                ;  (moved from $8A00: SEAT_KP owns $8800-
                                ;  $8BFF now)

TRACE_RING      EQU     $9000   ; 256 x 2-byte per-tick state checksums

; Soccer POLLS, and the polls are what actually move the players: slot 0 of
; the handler table is NULL, so no disc event reaches the sim through the
; dispatch at all (spikes/NOTES.md M2 #2).  Four cart operands are patched to
; point here, and both UPDATE_SHADOW and SHADOW_FROM_RINGS are load-bearing.
;
; ** THE PAIR MUST STAY CONSECUTIVE. **  The free-play read at $57F0 sets up
; #$011F as a POINTER and walks it with `INCR R2` to reach the second seat,
; so one patched immediate serves both cells.  Separating $8140/$8141 would
; send seat 1's poll into whatever happened to land at $8141.
SHADOW_CTRL     EQU     $8140   ; virtual $011F (left decoded input, seat 0)
SHADOW_CTRL_R   EQU     $8141   ; virtual $0120 (right decoded input, seat 1)
SHADOW_RAW_L    EQU     $8142   ; virtual $01FF (left port, active low)
SHADOW_RAW_R    EQU     $8143   ; virtual $01FE (right port)
