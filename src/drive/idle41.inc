; idle41.inc - background work for kernels on the 1541 family (1541, 1570, 1571; lockstep core,
; WF_JF_IDLE): after the frame's last run the node runs the kernel's k_idle while it would wait
; for the gather, until the C64's ATN pulse (wf_service, once a frame before the gather). VIA1
; latches the pulse in CA1 (idle_begin clears it when the frame starts computing); the 1541's ROM
; has no interrupt vector in RAM, so the task polls: it calls idle_poll often, and the pulse ends
; it at the next call (the C64 waits for the node meanwhile, as for a node that computes). The
; 1570 and 1571 ROMs send every interrupt through ($02a9) (the 1571 core keeps that word free):
; there the pulse interrupts the task at once (idle_poll then never stops it). A task the pulse
; cuts off goes on after the next frame's last run, or at once with idle_sync.
;
; In the kernel:
;   WFK_START + 9  jmp idle_wait (the fourth entry, as on the 1581: the core calls it after the
;               frame's last pass; on a cluster of 1541-family nodes only, the node holds DATA and
;               runs the background until the C64's pulse before the next command. Every node
;               holds, so none reads the command early; beside 1581s it returns at once)
;   k_init      jsr idle_init
;   k_begin     jsr idle_begin first (it clears the latch of the ATN edges before the frame; the
;               C64 pulses some 250 cycles after the compute signal on such a cluster). On a node
;               without units this frame it is also the wait (k_frame does not run)
;   k_frame     jsr idle_sync before it uses the task's results; jmp idle_end as its last step
;               (it returns at once unless this is the last run of a WF_JF_IDLE frame)
;   k_idle      the kernel's background routine: rts when it has nothing more to do. Calls
;               idle_poll (jsr; A and the flags change, X and Y are kept) often: the time between
;               two calls is the longest the C64 waits for a 1541. At most IDLE_STACK bytes of
;               stack below k_idle's own frame (idle_poll's return and two more bytes included;
;               on the 1570 and 1571 at any point of the task, six bytes of interrupt included);
;               must not keep stack addresses (its frames move). It runs with interrupts on
;               (idle_init turns every source off; on the 1570 and 1571 the pulse's is on while
;               the task runs; a sei of the task's own delays the stop there)
;   idle_busy   not 0 while a task is cut off
; With IDLE_PASSES (default 1) a frame may take more than one pass: bytes go out through
; idle_emit (WFK_EMIT: jsr WFK_EMIT or wfk_put in place of jsr wfn_emit; about 25 cycles a byte
; more), which waits for the frame's pulse, in the background, before the byte that makes the core
; send the frame's first pass from inside k_frame (a node in a pass before the pulse would take it
; for a go edge); after that pass no pulse comes, so idle_end does not wait. IDLE_PASSES = 0 for a
; kernel whose frames are always one pass.
; Zero page IDLE_ZP .. IDLE_ZP + 7 (by default the kernel's last eight bytes below WFK_ZPEND).
; In a measured or timed job the kernel's time leaves the background out (idle_end stops the
; core's timer while it runs).
; Outside idle_end (k_init, k_frame) idle_poll returns at once, so the task may also run there.
; WF_JF_IDLE jobs with a 1541-family node must be one pass a frame and unmeasured (wf_job); every
; kernel of the job's set must wait for the pulse (idle81.inc on the 1581, this on the others).

        .weak
IDLE_STACK = 16
IDLE_ZP    = WFK_ZPEND - 8
IDLE_PASSES = 1
        .endweak
        .if IDLE_PASSES
WFK_EMIT   = idle_emit
        .endif

ID_IFR     = $180d                      ; VIA1: bit 1, CA1, an ATN edge
ID_PRA     = $1801
ID_IER     = $180e
idle_sp    = IDLE_ZP                    ; the stack pointer below k_frame's frame
idle_busy  = IDLE_ZP + 1                ; bytes saved: a task was cut off
idle_syncm = IDLE_ZP + 2                ; 1: idle_sync runs the task to its end
idle_bg    = IDLE_ZP + 3                ; 1 while idle_end runs the task: the pulse may stop it
idle_tm    = IDLE_ZP + 4                ; 1: from idle_end, the core's timer stopped meanwhile
idle_y     = IDLE_ZP + 5                ; idle_emit: the caller's Y
idle_pre   = IDLE_ZP + 6                ; $80: the pulse interrupts the task (1570, 1571)
idle_irqm  = IDLE_ZP + 7                ; not 0: the cut-off task was interrupted (resumed by rti)

idle_init
        lda #0
        sta idle_busy
        sta idle_syncm
        sta idle_bg
        sta idle_irqm
        sta idle_pre
        lda #$7f                        ; every interrupt source off (the task runs with
        sta ID_IER                      ; interrupts on: on the 1541 none comes)
        sta $1c0e                       ; (VIA2)
        lda $02a8                       ; the 1571 core's bit abs ahead of the ROM's vector (only
        cmp #$2c                        ; that core has it: core1541.s)
        bne ii_out
        lda #$7f                        ; (the 1571's CIA)
        sta $400d
        lda $400d
        lda #<idle_irq
        sta $02a9
        lda #>idle_irq
        sta $02aa
        sec
        ror idle_pre
ii_out  rts

; idle_begin: from k_begin, first. A node without units this frame (no k_frame) waits here
idle_begin
        bit ID_PRA                      ; reading port A clears CA1
        lda wfn_nblocks
        bne ie_out
        tax                             ; (X = 0: k_begin is not timed)
        beq ie_idle

; idle_end: from k_frame (jmp, or jsr as its last step): after the last run of a WF_JF_IDLE frame,
; the background until the pulse (it may have come already: CA1 is latched)
idle_end
        lda wfn_first                   ; the last run: no unit from wfn_first + the stride on
        clc
        adc wfn_stride
        bcs ie_idle
        cmp wfn_units
        bcc ie_out
        .if IDLE_PASSES
        lda wfn_pidx                    ; a pass already went: no pulse comes this frame
        bne ie_out
        .endif
        ldx #1
ie_idle bit wfn_mflags                  ; WFP_JF_IDLE
        bpl ie_out
ie_bg   stx idle_tm
        txa
        beq +
        jsr WFP_TSTOP41                 ; the kernel's time stops while the background runs
+       tsx
        stx idle_sp
        lda #1
        sta idle_bg
        bit idle_pre                    ; (1570, 1571: the CA1 interrupt on; at once if the pulse
        bpl +                           ; came already)
        lda #$82
        sta ID_IER
+       lda idle_busy
        bne idle_resume                 ; a cut-off task goes on
        cli
        jsr k_idle                      ; a new task
        lda #0
        sta idle_bg
        lda idle_syncm                  ; (idle_sync ran it to the end)
        bne is_done
        lda #2                          ; nothing left: wait for the pulse here
-       bit ID_IFR
        beq -
ie_tm   sei                             ; no interrupt outside the task
        lda #$02
        sta ID_IER
        lda idle_tm                     ; the kernel's time again (the core stops it after k_frame)
        beq ie_out
        jmp WFP_TSTART41
ie_out  rts

; idle_sync: finish a cut-off task now
idle_sync
        lda idle_busy
        beq +
        tsx
        stx idle_sp
        lda #1
        sta idle_syncm
        jmp idle_resume
is_done sei
        lda #0
        sta idle_syncm
+       rts

; put a cut-off task's frames back below the stack pointer and go on with it (on the 1570 and
; 1571 with interrupts on: idle_resume runs with them off)
idle_resume
        ldy idle_busy
-       lda idle_save - 1,y
        pha
        dey
        bne -
        sty idle_busy                   ; 0
        lda idle_irqm
        bne ir_irq
        pla
        tax
        pla
        tay
        cli
        rts                             ; into the task, after its idle_poll
ir_irq  sty idle_irqm
        pla
        tax
        pla
        tay
        pla
        rti                             ; into the task where the interrupt stopped it

; idle_wait: the core's k_wait after the frame's last pass (WF_JF_IDLE)
idle_wait
        lda wfn_mflags                  ; beside 1581s (WFP_JF_MIXED) the port stays released
        and #WFP_JF_MIXED
        bne ie_out
        lda #$12                        ; DATA low (BUSY: ATNA = 1 too, the C64 holds ATN)
        sta $1800
        bit ID_PRA                      ; (the gather's ATN edges)
        ldx #0                          ; (the kernel's timer is not running)
        jmp ie_bg

; idle_irq: the pulse's interrupt (1570, 1571; the ROM's entry saves nothing): the task's frames
; are saved as idle_poll does, with A and the interrupt's frame, and idle_end returns
idle_irq
        pha
        lda idle_bg
        bne +
        lda #$02                        ; (not in the task: nothing to stop. CA1 stays latched)
        sta ID_IER
        pla
        rti
+       sta idle_irqm
        bne ip_stop

; idle_poll: from the task. Returns at once without the pulse; with it the task's frames are
; saved and idle_end returns
idle_poll
        lda #2
        bit ID_IFR
        bne +
        rts
+       lda idle_bg                     ; (outside idle_end: no stop)
        bne ip_stop
        rts
ip_stop lda #0                          ; (from here an interrupt stops nothing)
        sta idle_bg
        tya                             ; the task's X and Y with its frames
        pha
        txa
        pha
        tsx                             ; save S + 1 .. idle_sp
        ldy #0
-       inx
        lda $0100,x
        sta idle_save,y
        iny
        cpx idle_sp
        bne -
        sty idle_busy
        ldx idle_sp
        txs
        jmp ie_tm                       ; and from idle_end

        .if IDLE_PASSES
; idle_emit: wfn_emit (A = the byte, X and Y kept); before the byte that ends a block and fills
; the queue in the frame's first pass, the background until the frame's pulse
idle_emit
        sty idle_y
        ldy wfn_qoff
        iny
        cpy wfn_qlen
        bne iem_go
        ldy wfn_mybl                    ; the frame's last block: sent after k_frame
        dey
        beq iem_go
        ldy wfn_qkleft                  ; the queue is not full yet
        dey
        bne iem_go
        ldy wfn_pidx                    ; a later pass: its compute signal starts it
        bne iem_go
        pha
        txa
        pha
        ldx #1                          ; (inside k_frame: the timer runs)
        jsr ie_idle
        pla
        tax
        pla
iem_go  ldy idle_y
        jmp wfn_emit
        .endif

idle_save  .fill IDLE_STACK
