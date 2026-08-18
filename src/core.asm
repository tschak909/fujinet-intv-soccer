; Common assembly core: EXEC equates, RAM map, patched original ROM, hook.
; Build flags each top-level main_*.asm must define:
;   SPIKE_VIRT    1 = virtualize the $035D dispatch locally (null the real
;                 scan's table, replay ring events through live handlers) --
;                 Bowling is PURE dispatch-only (zero polled reads, M2) and
;                 turn-arbitered: only the controlling seat's events replay
;   SPIKE_DELAY   virt-dispatch delay depth in game ticks (0 = same tick)
;   SPIKE_SCRIPT  1 = feed deterministic fuzz inputs instead of controllers
;   SPIKE_TRACE   1 = per-tick state checksum ring + park at TRACE_STOP
;   STALL_N       freeze the sim for N frames out of every 64 (0 = never)
        INCLUDE "src/exec_equ.asm"
        INCLUDE "src/ram.asm"
        INCLUDE "build/soccer_patched.asm"
        INCLUDE "src/hook.asm"
        INCLUDE "src/vdispatch.asm"
        INCLUDE "src/netcode/mailbox.asm"
    IF SPIKE_TRACE <> 0
        INCLUDE "src/debug.asm"
    ENDI
    IF SPIKE_ECHO <> 0
        INCLUDE "src/echo.asm"
    ENDI
    IF NET_SESSION <> 0
        ; The session/lockstep block lives at $D000 (the standard Mattel
        ; 16K cart window, exactly where the original Bowling collection
        ; cfg put its second segment).  It must NOT continue at $7000:
        ; the EXEC boot EXECUTES whatever sits at $7000 (the expansion
        ; hook the ECS uses) -- with code spilled there, whichever
        ; instruction happened to land at $7000 ran at power-on, which
        ; cost a full debugging session (net builds worked or crashed
        ; depending on their $7000 word).  The $6000 page holds hook +
        ; vdispatch + mailbox and must stay under $7000 -- see the
        ; page-guard in the Makefile net rules' cfg check.
        ORG     $D000
        INCLUDE "src/netcode/server_cfg.asm"
        INCLUDE "build/srv_endpoint.asm"
        INCLUDE "src/ui/text.asm"
        INCLUDE "src/netcode/session.asm"
        INCLUDE "src/netcode/lockstep.asm"
        INCLUDE "src/netcode/resync.asm"
      IF NET_HUD <> 0
        INCLUDE "src/netcode/hud.asm"
      ENDI
    ENDI
