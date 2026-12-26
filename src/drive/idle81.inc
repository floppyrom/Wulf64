; idle81.inc - background work for 1581 kernels (lockstep core, WF_JF_IDLE): the node runs the
; kernel's k_idle whenever it would wait for the C64 (for the gather to start, for the next
; command), and the C64's ATN pulse (FLAG interrupt) takes it back within about 40 drive cycles.
; A task the pulse cuts off resumes at the next wait, or with idle_sync.
;
; With IDLE_GATHER (default 1) the background also runs through the gather of a one-pass frame:
; the pulse before the gather does not stop the task; the FLAG interrupt counts the ATN
; assertions of the other nodes' blocks (2 n + 1 for n bytes) and sends this node's blocks itself
; (the core's send loop, WFP_SEND81). After the last block the node holds DATA again and the task
; goes on until the next command's pulse.
;
; In the kernel:
;   * = WFK_START: jmp k_init, jmp k_frame, jmp k_begin, jmp idle_wait (the fourth entry)
;   k_init      jsr idle_init (sets the IRQ vector)
;   k_idle      the kernel's background routine: rts when it has nothing more to do. It runs with
;               interrupts on, must not touch the bus port or the CIA, may use at most IDLE_STACK
;               bytes of stack (the interrupt's 6 and its own jsr included; the gather's interrupt
;               needs 4 more below that) and must not keep stack addresses (its frames move
;               between waits)
;   idle_sync   from k_frame (or k_begin): finish a task that a pulse cut off, here and now
;   idle_busy   0 while no task is cut off
; With IDLE_SECTIONS = 1 the code is in five 64tass sections for the kernel to place
; (.dsection): idle_a (the interrupts and the gather), idle_b (the wait), idle_c (init, sync and
; the save area), idle_d (the resume), idle_e (the stop: the task's frames saved); the kernel's
; .cerror checks say where they fit.
;
; The C64 side (src/c64): with WF_JF_IDLE, x_ready pulses ATN before every command (while DATA is
; low) and wf_service pulses it once before the frame's gather. While the node works in the
; background it holds DATA low, so the C64 waits for it as for a computing node.

        .weak
IDLE_STACK = 20                         ; the task's frames when a pulse cuts it off, IRQ included
IDLE_SAVEAT = 0                         ; not 0: the save area's address (zero page, say), else in
                                        ; the code
IDLE_GATHER = 1
IDLE_SECTIONS = 0
IDLE_MIXED = 1                          ; 0: for kernels only ever run on 1581-only clusters
                                        ; (smaller)
IDLE_PASSES = 1                         ; 0: for kernels whose frames are always one pass (smaller)
IDLE_ALLBLK = 0                         ; 1: for a node that sends a block in every pass (smaller:
                                        ; no wait for the marker, ig_skip)
IDLE_NOMARK = 0                         ; (no effect now: a node with a block needs nothing for the
                                        ; marker, whose one assertion is its wake)
IDLE_SNOOP = 0                          ; 1: the node also records the other nodes' blocks of a
                                        ; one-pass gather (idle_snblk, below; IDLE_SNBUF,
                                        ; IDLE_SNMAX)
IDLE_NOBLK = 0                          ; 1: for a node that never sends a block (a role without
                                        ; units) in jobs whose frames are one pass: every gather
                                        ; ends with the C64's marker (WFP_JF_MARK; smaller)
        .endweak
        .cerror IDLE_SNOOP && (IDLE_NOBLK || IDLE_MIXED), "IDLE_SNOOP: nodes with blocks on 1581-only clusters (IDLE_NOBLK = 0, IDLE_MIXED = 0)"
        .cerror IDLE_NOBLK && (IDLE_PASSES || IDLE_MIXED), "IDLE_NOBLK: one-pass frames on 1581s only (IDLE_PASSES = 0, IDLE_MIXED = 0)"
        .if IDLE_PASSES
WFK_EMIT = idle_emit
WFK_FULL = idle_full
        .endif
        .cerror IDLE_POLL < 256 || IDLE_FPOLL > 255, "idle_tirq: IDLE_POLL past 255, IDLE_FPOLL a byte"
        .cerror !IDLE_GATHER, "IDLE_GATHER = 0: the C64 pulses ATN before every block of a one-pass frame (x_pg), which only this library's gather expects"

ID_PORT = $4001
        .weak
IDLE_SNDLY = 10                         ; IDLE_SNOOP: drive cycles from an edge's sight to the read
        .endweak
isn_dly .macro
        .rept IDLE_SNDLY / 2
        nop
        .endrept
        .endm
ID_ICR  = $400d
ID_TALO = $4004
ID_TAHI = $4005
ID_CRA  = $400e
IDLE_POLL = 800                         ; WFP_JF_MARK: poll every 0.4 ms (idle_tirq)
IDLE_FPOLL = 100                        ; WFP_JF_MARK: then every 50 microseconds, for the marker's
                                        ; end
idle_sp    = $19                        ; zero page $19-$1e: free on the 1581 lockstep core
idle_busy  = $1a                        ; bytes saved: a task was cut off
idle_syncm = $1b
idle_mode  = $1c                        ; 0 a plain wait, 1 before a one-pass gather, $80 in it
                                        ; ($c0: waiting for this node's block's pulse), 2 after
idle_cnt   = $1d
idle_cnth  = $1e
idle_cb    = $1f                        ; wfn_busy while the core writes the port after the pass

idle_part_a .segment
; the pulse
idle_irq
        pha
        txa
        pha
        tya
        pha
        lda ID_ICR                      ; clears FLAG
        .if IDLE_GATHER
        lda idle_mode
        cmp #1
        bne ii_stp
        lda #0                          ; the pulse before a one-pass gather: ready, then the blocks
        sta ID_PORT
        .if IDLE_SNOOP
        sta idle_sny                    ; the gather's first sample
        .endif
        .if IDLE_NOBLK
        jsr ig_skip                     ; (no block: the marker ends the gather)
        jmp ir_pull
        .else
        lda #>WFP_SCRATCH               ; (the queue's first page, as runpass)
        sta wfn_sendpg
        .if !IDLE_ALLBLK
        lda wfn_mflags                  ; WFP_JF_MARK and no block of this node's in the pass:
        and #WFP_JF_MARK                ; no counting, the C64's marker ends the gather (ig_skip)
        beq +
        jsr ig_mine
        bcs +
        jsr ig_skip
        jmp ir_pull
        .endif
+       jsr ig_go
        jmp ir_pull
        .endif
ii_stp  jmp ii_stop                     ; (in idle_e)
        .else
        jmp ii_stop
        .endif

        .if IDLE_GATHER && !IDLE_NOBLK
; the gather goes on at block wfn_pidx: the C64 pulses ATN before every block's go edge (x_pg);
; this node's block: wait for its pulse in the background, then send it; another node's: count
; the pulse and its assertions; at the pass's end, DATA low again (mode 2)
ig_next ldx wfn_pidx
        lda wfn_pflg - 1,x              ; the block before ended the pass
        bmi ig_done
ig_go   ldx wfn_pidx
        lda wfn_pflg,x
        and #3
        cmp wfn_slot
        bne ig_count
        lda #1                          ; this node's: one assertion, its pulse
        sta idle_cnt
        lsr a
        sta idle_cnth
        lda #$c0
        bne ig_wait
ig_count
        .if IDLE_SNOOP
        tax                             ; another node's block: where its samples go, by its slot
        lda idle_sny
        sta idle_sno,x
        lda #1                          ; its pulse, then idle_snblk takes the block
        sta idle_cnt
        lsr a
        sta idle_cnth
        lda #$a0
        bne ig_wait
        .endif
        lda wfn_plen,x                  ; the pulse and 2 n + 1 assertions
        asl a
        sta idle_cnt
        lda #0
        rol a
        sta idle_cnth
        inc idle_cnt                    ; (a low byte of 0 counts 256: no carry needed)
        inc idle_cnt
        lda #$80
ig_wait sta idle_mode
        lda #<idle_cirq                 ; the counting interrupt: about 29 cycles (two assertions
        sta $0192                       ; can come 49 drive cycles apart; the wait after the task
                                        ; keeps interrupts on)
        rts
ig_done                                 ; (WFP_JF_MARK too: the marker's one assertion is the wake)
igd_now lda #2                          ; DATA low: busy until the next command's pulse
        sta ID_PORT
        sta idle_mode
        rts

        .endif

        .if IDLE_GATHER && !IDLE_NOBLK
; an assertion of another node's block: about 29 cycles with the entry (bit: A is kept)
idle_cirq
        bit ID_ICR                      ; clears FLAG
        dec idle_cnt
        beq ic_z
        rti
ic_z    pha
        lda idle_cnth
        beq ic_end
        dec idle_cnth
        pla
        rti
ic_end  lda #<idle_irq                  ; the block is over, or this node's pulse came
        sta $0192
        txa
        pha
        tya
        pha
        bit idle_mode
        bvs ic_own
        .if IDLE_SNOOP
        jsr idle_snblk                  ; another node's block, recorded
        lda ID_ICR                      ; (its edges)
        inc wfn_pidx
        jmp ic_nx                       ; (V is the port's bit 6 now)
        .else
        inc wfn_pidx
        bvc ic_nx                       ; (always)
        .endif
ic_own
        jsr WFP_SEND81                  ; this node's block (pidx + 1)
        lda ID_ICR                      ; (its own edges)
ic_nx   jsr ig_next
        jmp ir_pull
        .endif

        .if IDLE_SNOOP
; idle_snblk: another node's block wfn_pidx, from its pulse (ATN asserted) to its final edge. The
; node only listens: every ATN edge, then IDLE_SNDLY cycles, then the port into the sample
; arrays (the sender answers an edge within 13 cycles; the eor gather's C64 edges come at least
; 24 drive cycles apart, and the sender writes again 7 at the earliest after the next one: the
; read comes 17 to 24 cycles after its edge, 26 at most after three short gaps). Samples: four a
; byte, IDLE_SNBUF + k * IDLE_SNMAX for pair k, from idle_sny on; idle_sndec makes them bytes
idle_snblk
        ldx wfn_pidx
        lda wfn_plen,x
        tax
        ldy idle_sny
is_byte
-       bit ID_PORT                     ; ATN released: the go edge, or the byte before's last
        bmi -
        #isn_dly
        lda ID_PORT                     ; pair 1
        sta IDLE_SNBUF,y
-       bit ID_PORT                     ; asserted
        bpl -
        #isn_dly
        lda ID_PORT                     ; pair 2
        sta IDLE_SNBUF + IDLE_SNMAX,y
-       bit ID_PORT                     ; released
        bmi -
        #isn_dly
        lda ID_PORT                     ; pair 3
        sta IDLE_SNBUF + 2 * IDLE_SNMAX,y
-       bit ID_PORT                     ; asserted
        bpl -
        #isn_dly
        lda ID_PORT                     ; pair 4
        sta IDLE_SNBUF + 3 * IDLE_SNMAX,y
        iny
        dex
        bne is_byte
-       bit ID_PORT                     ; the last byte's last edge: ATN released
        bmi -
-       bit ID_PORT                     ; the final edge: asserted
        bpl -
        sty idle_sny
        rts
idle_sny .byte 0                        ; samples so far in this gather
idle_sno .byte 0, 0, 0, 0               ; by slot: the first sample of its block in this gather

; idle_sndec: the samples 0 .. idle_sny - 1 made bytes, in place at IDLE_SNBUF (byte i at
; IDLE_SNBUF + i; a block of slot s from IDLE_SNBUF + idle_sno + s). Pairs 1 and 2 hold the low
; nibble (DATA in bit 0, CLK in bit 2, a low line read as 1), 3 and 4 the high one; the other port
; bits are 0 (this node's lines released) or above the nibble. About 50 cycles a byte; X, Y used
idle_sndec
        ldy idle_sny
        beq isd_out
        dey
-       lda IDLE_SNBUF + 2 * IDLE_SNMAX,y
        asl a
        ora IDLE_SNBUF + 3 * IDLE_SNMAX,y
        and #$0f
        tax
        lda isd_hit,x
        sta isd_o + 1
        lda IDLE_SNBUF,y
        asl a
        ora IDLE_SNBUF + IDLE_SNMAX,y
        and #$0f
        tax
        lda isd_lo,x
isd_o   ora #0
        sta IDLE_SNBUF,y
        dey
        cpy #$ff
        bne -
isd_out rts
; a nibble v of the samples is the sender's STAB[n]: bits 0 and 3 swapped, inverted
isd_lo  .byte ((range(16) & 1) << 3 | (range(16) & 8) >> 3 | (range(16) & 6)) ^ 15
isd_hit .byte (((range(16) & 1) << 3 | (range(16) & 8) >> 3 | (range(16) & 6)) ^ 15) << 4
        .endif

        .if IDLE_GATHER && !IDLE_NOBLK && !IDLE_ALLBLK
; C = 1 when this node sends a block in the pass from wfn_pidx on
ig_mine ldx wfn_pidx
-       lda wfn_pflg,x
        and #3
        cmp wfn_slot
        beq +
        lda wfn_pflg,x
        bmi ++                          ; (C = 1 from the cmp: cleared below)
        inx
        bne -
+       sec
        rts
+       clc
        rts
        .endif

        .if IDLE_GATHER && !IDLE_ALLBLK
; WFP_JF_MARK, a node without a block in the pass: FLAG interrupts off, CIA timer A every
; IDLE_POLL cycles instead (idle_tirq): the gather ends with the C64's marker, ATN released with
; CLK held low, then CLK released while ATN stays released (no block can do that, even one that a
; long C64 interrupt pauses)
ig_skip lda #0
        sta idle_q
        lda #$82                        ; (the background's wait loop lets it run: and #$81)
        sta idle_mode
        lda #<idle_tirq                 ; (its own page, perhaps: both bytes)
        sta $0192
        lda #>idle_tirq
        sta $0193
        lda #$10                        ; FLAG interrupts off
        sta ID_ICR
        lda #<IDLE_POLL
        sta ID_TALO
        lda #>IDLE_POLL
        sta ID_TAHI
        lda #%00010001                  ; timer A: load, continuous, start
        sta ID_CRA
        lda ID_ICR                      ; (latches cleared)
        lda #$81                        ; timer A interrupts on
        sta ID_ICR
        rts

; a poll (mode $82). The marker's end is CLK released by the C64 while ATN stays released: no block
; can do that. A block's sender changes the lines only after an ATN edge, and from ATN released the
; next edge is an assertion (FLAG). So a quiet poll (no assertion since the last one, ATN released)
; after two quiet polls with CLK held low (the marker: src/c64/xfer.s x_mark0) that sees CLK
; released ends the gather: timer off, DATA low (busy), FLAG interrupts on for the next command's
; assertion (mode 2). After the second quiet poll with CLK low the polls come every IDLE_FPOLL
; cycles (the C64 waits only XM_POST after the release); anything else: slow polls again
idle_tirq
        pha
        lda ID_ICR                      ; (clears both latches)
        and #$10
        bne it_zero                     ; an assertion since the last poll
        lda ID_PORT
        bmi it_zero                     ; ATN asserted
        and #4                          ; CLK (the port reads a line pulled low as 1)
        beq it_rel
        lda idle_q                      ; a quiet poll with CLK low
        cmp #2
        bcs it_out
        inc idle_q
        cmp #1
        bne it_out
        lda #<IDLE_FPOLL                ; the second one: fast polls (force load)
        sta ID_TALO
        lda #>IDLE_FPOLL
it_tim  sta ID_TAHI
        lda #%00010001                  ; timer A: load, continuous, start
        sta ID_CRA
it_out  pla
        rti
it_rel  lda idle_q                      ; a quiet poll with CLK released
        cmp #2
        bcs it_end
it_zero lda idle_q
        beq it_out
        lda #0
        sta idle_q
        lda #<IDLE_POLL                 ; (slow polls again)
        sta ID_TALO
        lda #>IDLE_POLL
        bne it_tim                      ; (always: IDLE_POLL > 255)
it_end  lda #0
        sta ID_CRA
        lda wfn_nplan                   ; (the one pass is over: the plan's end, as counting
                                        ; reaches)
        sta wfn_pidx
        lda #$01                        ; timer A interrupts off
        sta ID_ICR
        lda #2                          ; DATA low: busy until the next command's assertion
        sta ID_PORT
        sta idle_mode
        lda #<idle_irq
        sta $0192
        lda #>idle_irq
        sta $0193
        lda #$90                        ; FLAG interrupts on
        sta ID_ICR
        pla
        rti
idle_q  .byte 0                         ; quiet polls in a row
        .endif
        .endm

idle_part_b .segment
; k_wait: A = 0 before the gather, 1 before the next command; interrupts off. Returns after the
; C64's pulse (it may have come already: FLAG is latched); C = 1: the gather and the wait after it
; are done as well
idle_wait
        .if IDLE_MIXED
        tay                             ; on a cluster with 1541-family nodes (WFP_JF_MIXED) the
                                        ; port
        lda wfn_mflags                  ; stays released after the pass: such a node may already
                                        ; read
        and #WFP_JF_MIXED               ; the next command, and any line change is a bit to it. So
        beq iw_one                      ; the core's write after the pass (wfn_busy) is READY, and
        tya                             ; there is no wait before the next command
        bne iw_mx1
        lda wfn_busy                    ; before the gather: READY for that write
        sta idle_cb
        lda #0
        sta wfn_busy
        beq iw_one                      ; (always; A = 0 again)
iw_mx1  lda idle_cb                     ; after the pass: the port value while computing, at once
        sta wfn_busy
        clc
        rts
iw_one  tya
        .endif
iw_main tsx
        stx idle_sp                     ; where the core's frame is
        .if IDLE_GATHER
        ldx #0                          ; the mode: 1 before a one-pass gather (the job's flag),
                                        ; else 0
        lsr a
        bcs iw_m
        lda wfn_mflags
        and #WFP_JF_ONEPASS
        beq iw_m
        inx
iw_m    stx idle_mode
        .endif
        lda #$90                        ; FLAG interrupts on (a latched pulse comes at the cli)
        sta ID_ICR
        lda idle_busy
        beq +
        jmp idle_resume
+       cli
        jsr k_idle                      ; a new task
-       sei
        .if IDLE_GATHER
        lda idle_mode                   ; a gather under interrupt goes on ($80, $c0), or is still
        and #$81                        ; to come (1: its pulse starts it): let it run
        beq +
        cli
        jmp -
+
        .endif
        lda idle_syncm                  ; (idle_sync ran it to the end)
        beq +
        jmp is_done
+
        lda #$10                        ; nothing left: wait for the pulse here
-       bit ID_ICR
        beq -
        sta ID_ICR                      ; FLAG interrupts off
        .if IDLE_GATHER
        lda idle_mode                   ; 2: the gather is done; 1: not started, the core does it
        cmp #2
        .else
        clc
        .endif
        rts
        .endm

idle_part_d .segment
; put a cut-off task's frames back below the stack pointer and go on with it
idle_resume
        ldy idle_busy
-       lda idle_save - 1,y
        pha
        dey
        bne -
        sty idle_busy                   ; 0
ir_pull pla
        tay
        pla
        tax
        pla
        rti                             ; interrupts on again, as when it was cut off

        .endm

idle_part_c .segment
idle_init
        lda #<idle_irq
        sta $0192
        lda #>idle_irq
        sta $0193
        lda #0
        sta idle_busy
        sta idle_syncm
        rts

; idle_sync: finish a cut-off task now (FLAG interrupts stay off)
idle_sync
        lda idle_busy
        beq +
        tsx
        stx idle_sp
        lda #1
        sta idle_syncm
        jmp idle_resume
is_done lda #0
        sta idle_syncm
+       rts

        .if IDLE_SAVEAT
idle_save  = IDLE_SAVEAT
        .else
idle_save  .fill IDLE_STACK
        .endif
        .endm


idle_part_e .segment
        .if IDLE_MIXED
; idle_end: from k_frame, as its last step (jmp or jsr): on a cluster with 1541-family nodes, after
; the frame's last run when a pass already went (so the core calls no k_wait before the last one),
; the core's write after the last pass is READY too
idle_end
        lda wfn_mflags
        and #WFP_JF_MIXED
        beq ien_out
        lda wfn_pidx
        beq ien_out
        lda wfn_first                   ; the last run: no unit from wfn_first + the stride on
        clc
        adc wfn_stride
        bcs +
        cmp wfn_units
        bcc ien_out
+       lda wfn_busy
        sta idle_cb
        lda #0
        sta wfn_busy
ien_out rts
        .else
idle_end rts
        .endif

        .if IDLE_PASSES
; idle_emit, idle_full: wfn_emit and wfk_put's wfn_full (WFK_EMIT, WFK_FULL); before the block
; that fills the queue in the frame's first pass (the core sends that pass from inside k_frame:
; a node in a pass before the frame's pulse would take the pulse for a go edge), the background
; until the pulse, with the kernel's timer stopped
idle_emit
        pha
        tya
        pha
        ldy wfn_qoff
        iny
        cpy wfn_qlen
        bne +
        jsr if_first
+       pla
        tay
        pla
        jmp wfn_emit
idle_full
        jsr if_first
        jmp wfn_full
if_first
        ldy wfn_mybl                    ; the frame's last block: sent after k_frame
        dey
        beq +
        ldy wfn_qkleft                  ; the queue is not full yet
        dey
        bne +
        ldy wfn_pidx                    ; a later pass: its compute signal starts it
        bne +
        bit wfn_mflags                  ; WFP_JF_IDLE
        bpl +
        txa
        pha
        jsr WFP_TSTOP81
        lda #0                          ; the wait before the gather (no mixed handling: the
        jsr iw_main                     ; frame computes on)
        jsr WFP_TSTART81
        pla
        tax
+       rts
        .endif

; the pulse ends the background work: save the task's frames, back to the core
ii_stop
        lda #$10                        ; FLAG interrupts off
        sta ID_ICR
        tsx                             ; save the task's frames (S + 1 .. idle_sp), back to the
                                        ; core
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
        .if IDLE_GATHER
        lda idle_mode                   ; C = 1 after a gather under interrupt
        cmp #2
        .else
        clc                             ; (the core gathers)
        .endif
        rts                             ; from idle_wait
        .endm

        .if IDLE_SECTIONS
        .section idle_a
        #idle_part_a
        .send
        .section idle_b
        #idle_part_b
        .send
        .section idle_c
        #idle_part_c
        .send
        .section idle_d
        #idle_part_d
        .send
        .section idle_e
        #idle_part_e
        .send
        .else
        #idle_part_a
        #idle_part_b
        #idle_part_c
        #idle_part_d
        #idle_part_e
        .endif
        .if IDLE_GATHER && !IDLE_NOBLK
        .cerror (>idle_irq) != (>idle_cirq), "idle_irq and idle_cirq: one page (the vector's low byte)"
        .endif
