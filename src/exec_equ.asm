; EXEC ROM entry points and RAM locations used by the netcode patch.
; Addresses are the shared EXEC's (identical across all eight ports so far
; -- confirmed for this cart in build/exec.dis, see spikes/NOTES.md M2).

X_MUSIC_TICK    EQU     $1A71   ; music note-timer routine -- entry 0 of the
                                ;  cart's ORIGINAL timer table (interval
                                ;  $8001, stopped/one-shot).  It must stay
                                ;  entry 0 of NEW_TIMER_TBL: the music system
                                ;  re-arms "the first table entry" through the
                                ;  header pointer with per-note durations.
X_RAND1         EQU     $167D   ; LFSR random entry 1 (3 sites: $594F $5BC9 $5FF0)
X_RAND2         EQU     $169E   ; LFSR random entry 2 (2 sites: $58E7 $5BD1)
X_SCAN          EQU     $14F1   ; controller scan.  ** NOT main-loop-only on
                                ;  this cart: timer entry 1 JSRs it directly
                                ;  at $5058, so the scan runs TWICE per pass.
                                ;  $035D must be nulled BEFORE SC_GAME_TICK as
                                ;  well as after -- spikes/NOTES.md M2 #4. **

; Soccer makes ZERO timer-API calls ($181E/$1831/$1838/$1844): all four game
; entries are armed by the header and never stopped.  No X_TIMER_* equates,
; no arm/stop/set-countdown shims, no arm flags -- the smallest dispatcher
; surface of any multi-entry port in this family.

EXEC_RNG        EQU     $035E   ; 16-bit LFSR state (System RAM)
EXEC_ISR_DEF    EQU     $1126   ; the EXEC's default game-time ISR

; EXEC decoded per-controller input cells, rewritten by the scan each pass.
; Soccer is a HYBRID cart: it POLLS these (four operand sites, patched to the
; shadow pair) and also dispatches through $035D.  Note slot 0 (disc) of the
; handler table is NULL, so movement reaches the sim ONLY through the polls.
EXEC_IN_L       EQU     $011F   ; left controller decoded input  -> MOB $031D
EXEC_IN_R       EQU     $0120   ; right controller decoded input -> MOB $0335
EXEC_KP_L       EQU     $0121   ; left keypad event/state cell
EXEC_KP_R       EQU     $0122   ; right keypad event/state cell
EXEC_HTBL       EQU     $035D   ; input-handler table pointer (game-managed)
EXEC_RAW_L      EQU     $0123   ; left controller raw (inverted port) value
EXEC_RAW_R      EQU     $0124

; Original game timer entries, re-dispatched from the master tick in original
; table order.  Original table at $501C, FOUR words per entry (addr lo/hi,
; interval lo/hi); entry 0 is the EXEC music slot, entries 1-4 are the game's.
SC_TICK1        EQU     $5042   ; interval 1: scroll + ISR dance, sprites, the
                                ;  polled input read, and the cart's X_SCAN
SC_TICK2        EQU     $5AB8   ; interval 2: loose-ball motion
SC_TICK3        EQU     $505F   ; interval 5: match clock + scoreboard
SC_TICK4        EQU     $503A   ; interval $14: AI teammates (both RNG kinds)
SC_START        EQU     $506A   ; original start-of-game vector target

; Original entry intervals in passes (used to seed/reload the virtualized
; countdowns -- seed to the FULL interval at NET_START, the Frog Bog lesson,
; and reload on fire-at-ZERO, the Bowling §7.24 correction).
SC_INT1         EQU     1
SC_INT2         EQU     2
SC_INT3         EQU     5
SC_INT4         EQU     $14

; The single $035D handler table.  Installed ONCE, at $50A1, before any
; dispatch runs, and never changed -- so unlike Baseball/Bowling the phase is
; NOT readable off the table, and GAME_TBL is a constant.  Slot map:
;   slot 0 (disc)   NULL   <- no disc event ever reaches the sim
;   slot 2 (keypad) $58F9  <- the period-over key-3 shortcut, and nothing else
;   slot 4          $5873  |  both fall into the shared action body L_587D,
;   slots 6, 8      $5879  |  which branches on the controller index in R1
SC_HTBL         EQU     $5869

; The cart's own ISR body, installed at $55DE by the scroll routine L_55B6 and
; self-restored at $561D.  DANCE_SETTLE watches $0101 for its page ($55); the
; EXEC default's is $11, so the test is unambiguous.
SC_ISR_BODY     EQU     $55EF

; Phase cell and the cart's OWN "free-running play is not live" mask, taken
; from $5915 (`MVI $0179,R0 / SDBD / ANDI #$007B,R0 / BNEQ bail`).  This is
; the §7.6 quiescent predicate: (SC_PHASE AND SC_PHASE_DEAD) != 0 == dead ball.
; Known bits -- confirm the rest on screen at M2b:
;   $01 / $20  whistle        $02  kickoff / restart hold
;   $10        goal           $40  period over
;   $08        unattached to a write site yet
; The complement ($04, and $00) is live play: the match clock at L_522F only
; runs when $0179 == $0004, which is the same statement from the other side.
SC_PHASE        EQU     $0179
SC_PHASE_DEAD   EQU     $007B
SC_PHASE_LIVE   EQU     $0004   ; free-running play
SC_PHASE_OVER   EQU     $0040   ; period over (also zeroes SC_SCROLL_V)

; Scroll block.  The pitch is wider than the screen; L_55B6 accumulates a
; position here every tick and its ISR body writes $015F to STIC $0030.
; All of it is inside the $015D-$01EF CRC/image range by construction.
SC_SCROLL_V     EQU     $015D   ; signed scroll velocity (zeroed at period over)
SC_SCROLL_LO    EQU     $015E   ; 16-bit scroll accumulator
SC_SCROLL_HI    EQU     $015F   ; masked AND 7 -> written to STIC $0030
SC_ISR_SAVE     EQU     $0160   ; ** SAVED EXEC ISR VECTOR ($0160/$0161) **
                                ;  The ISR body copies this straight into
                                ;  $0100/$0101.  It rides in the resync image
                                ;  because it sits inside $015D-$01EF, which
                                ;  makes it the most dangerous two bytes in
                                ;  the image: a corrupted wire byte installs
                                ;  an arbitrary interrupt handler, past every
                                ;  bounds check because the POSITION is legal
                                ;  (PORTING.md §7.2's class, for a code
                                ;  pointer).  RS_REBASE clamps it.
SC_ROWDELTA     EQU     $0162   ; $0162-$0165 row-shift deltas, recomputed by
                                ;  L_55B6 before every use (pure derived)
SC_DANCE        EQU     $0166   ; dance handshake with the ISR body; the
                                ;  mainline spins on it at $55E3

; Game-state cells.  All inside $015D-$01EF, the engine CRC range.
SC_CLK_MIN      EQU     $0174   ; match clock MINUTES, starts $2D (45:00)
SC_CLK_SEC      EQU     $0175   ; match clock SECONDS, reloads to $3B on
                                ;  borrow (L_5246); the pair only advances
                                ;  while $0179 == $0004, so "the clock moved"
                                ;  is a sound destination-phase assertion
SC_PERIOD       EQU     $0176   ; period/half counter
SC_SCORE_0      EQU     $0177   ; seat 0 score  ] compared at $511E; unequal
SC_SCORE_1      EQU     $0178   ; seat 1 score  ] at game over parks at $5122
SC_POSSESS      EQU     $0173   ; possession: 0 = seat 0's MOB ($031D),
                                ;  3 = seat 1's ($0335), $FF = loose ball
SC_KICKARM      EQU     $017A   ; restart armed flag (gates the key-3 shortcut
                                ;  at $58F9 and the possession path at $591A)
SC_PLAYERFLAG   EQU     $016A   ; per-player flags, indexed +0/+3 by seat
SC_PASSLEN      EQU     $0103   ; EXEC pass length.  Soccer never writes it,
                                ;  but it stays in the resync image tail as
                                ;  free insurance and to keep the tail count.

; The end-of-game hard park: one instruction, `DECR R7`, i.e. an infinite
; self-loop reached from $5120 when the scores differ.  Every dump is stable
; and identical there, so EVERY CRC gate passes with both consoles frozen --
; det/rig/m4 verdicts must assert the parked PC is not this (§5.5, §7.25).
SC_PARK_PC      EQU     $5122
