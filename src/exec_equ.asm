; EXEC ROM entry points and RAM locations used by the netcode patch.
; Addresses are the shared EXEC's (identical across all seven ports so far
; -- confirmed for this cart in build/exec.dis, see spikes/NOTES.md M2).

X_MUSIC_TICK    EQU     $1A71   ; music note-timer routine (NOT in Bowling's
                                ;  timer table -- the cart has no music slot
                                ;  at all, Boxing-style; kept for reference)
X_RAND2         EQU     $169E   ; LFSR random entry (all 7 Bowling sites)
X_SCAN          EQU     $14F1   ; controller scan (EXEC main loop only --
                                ;  Bowling never runs its own loop, and its
                                ;  only $0100/$0101 write is a one-shot
                                ;  game-over ISR that self-restores $1126)
X_TIMER_STOP    EQU     $1838   ; disarm a timer-table entry, R1 = slot addr
X_TIMER_START   EQU     $1844   ; arm one, R1 = slot addr
X_TIMER_SETCNT  EQU     $1831   ; countdown := R0 for slot R1 (Bowling uses
                                ;  it on a GAME entry -- slot 2, slow-motion
                                ;  re-arm -- not for music like Baseball)

EXEC_RNG        EQU     $035E   ; 16-bit LFSR state (System RAM)
EXEC_ISR_DEF    EQU     $1126   ; the EXEC's default game-time ISR

; EXEC decoded per-controller input cells, rewritten by the scan each pass.
; Bowling references NONE of them -- zero $011F-$0124 reads in the whole
; cart (spikes/NOTES.md M2): pure dispatch-only input, and every handler
; overwrites R1 (the controller index the dispatch passes) without reading
; it.  Either physical controller drives everything; turn ownership exists
; only in game state ($01B1/$01B2).  The cells still matter to the ENGINE
; (capture + wire format + virtual scan), just not as cart patch targets.
EXEC_IN_L       EQU     $011F   ; left controller decoded input
EXEC_IN_R       EQU     $0120   ; right controller decoded input
EXEC_KP_L       EQU     $0121   ; left keypad event/state cell
EXEC_KP_R       EQU     $0122   ; right keypad event/state cell
EXEC_HTBL       EQU     $035D   ; input-handler table pointer (game-managed)
EXEC_RAW_L      EQU     $0123   ; left controller raw (inverted port) value
EXEC_RAW_R      EQU     $0124

; Original game timer entries, re-dispatched from the master tick in
; original table order.  Original table at $5025, FOUR words per entry
; (addr lo/hi, interval lo/hi), slots at $5025+4k.  All five entries are
; start/stopped by the cart (11 API sites -- spikes/NOTES.md M2 table).
BW_TICK0        EQU     $564F   ; slot 0, interval 1 (20 Hz): approach/spotter
BW_TICK1        EQU     $5125   ; slot 1, interval 1 (20 Hz): ball-roll setup
BW_TICK2        EQU     $524E   ; slot 2, interval 2 (10 Hz): ball motion
BW_TICK3        EQU     $592E   ; slot 3, interval 3 (6.66 Hz): pin motion
BW_TICK4        EQU     $5F9C   ; slot 4, interval 5 (4 Hz): sweep sequencer
BW_START        EQU     $5B84   ; original start-of-game vector target

; Original header-table slot addresses -- what all eleven timer-API call
; sites pass in R1 (stale absolute addresses after relocation).  The shims
; dispatch on these to flip virtualized BW_ARMn flags / countdowns.
BW_SLOT0        EQU     $5025
BW_SLOT1        EQU     $5029
BW_SLOT2        EQU     $502D
BW_SLOT3        EQU     $5031
BW_SLOT4        EQU     $5035

; Original entry intervals in passes (used to seed/reload the virtualized
; countdowns -- seed to FULL interval at NET_START, the frog-bog lesson).
BW_INT0         EQU     1
BW_INT1         EQU     1
BW_INT2         EQU     2
BW_INT3         EQU     3
BW_INT4         EQU     5

; The five $035D handler-table values (7 static install sites, all traced
; -- spikes/NOTES.md M2).  GAME_TBL == one of these enumerates the phase;
; the turn arbiter keys off BW_HTBL_REG vs everything else.
BW_HTBL_APPR    EQU     $5051   ; approach: disc = curve, loft button
BW_HTBL_RTRN    EQU     $503D   ; ball-at-return / gong-wait / score view
                                ;  (also game over) -- THE quiescent point
BW_HTBL_AIM     EQU     $5047   ; positioning/aim phase
BW_HTBL_REG     EQU     $505B   ; registration keypad step machine
BW_HTBL_NULL    EQU     $1906   ; EXEC null table (ball rolling, alley draw)

; Game-state cells the arbiter and injector read (all inside $015E-$01EF,
; the block .START zero-fills = the engine CRC range; full map in
; spikes/NOTES.md M2).
BW_REG_STEP     EQU     $0170   ; registration step: 0 sel-game, 1 #bowlers,
                                ;  2 slickness, >=3 per-bowler weight/hand
BW_REG_DIGIT    EQU     $0171   ; digit-entered flag; ENTER ignored unless set
BW_GAMETYPE     EQU     $0173   ; 1 = Bowling (key 5), 0 = Spares (key 6)
BW_NBOWL        EQU     $0174   ; number of bowlers - 1 (0-3)
BW_REG_IDX      EQU     $01B1   ; bowler being registered, 1-BASED
BW_UP_IDX       EQU     $01B2   ; bowler up during play, 0-BASED
BW_OVER         EQU     $01A1   ; 0 = playing, >=10 = game over
BW_FRAME        EQU     $01A2   ; frame number 0-9
BW_PASSLEN      EQU     $0103   ; EXEC pass length -- GAME-WRITTEN (4 during
                                ;  aim phase, 3 otherwise): goes in the
                                ;  resync image tail
