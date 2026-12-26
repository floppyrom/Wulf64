; tests/api/host.s - the API end to end: wf_detect, wf_install, wf_kernel (tests/api/testk.s,
; built for the 1541 family and for the 1581), wf_job, ROUNDS frames with wf_frame and wf_wait,
; every byte checked, then wf_uninstall.
;
; The PRG is injected into RAM by the harness (run.py), with the two Wulf64 parts loaded
; behind it. Every drive the harness attaches gets the node core of its type. Frame k has the
; number 3k + 1 and the parameters $5a + 17k (param0) and DELAY (param1: the kernel's computing
; time per unit).
;
; Results at $C000: +0 done $aa, +1/2 mismatching bytes (all rounds), +3..6 cycles of the last
; frame from wf_frame to complete (CIA1 timer A/B cascade, counted down from $ffffffff), +7 phase
; reached, +8 nodes from wf_install, +9 wf_job's error code (0: none), +10 rounds done, +16..23
; wf_ntime, +24..27 wf_nunits and +28 wf_resplits after the last frame.

        .cpu "6502"

        .include "wulf64.inc"

        .weak
UNITS   = 4
BYTES   = 64
LAYOUT  = WF_LINEAR
STRIDE  = 40
ROUNDS  = 3
DELAY   = 0                     ; param1: the test kernel's computing per unit
SLOPE   = 0                     ; param2: and more per unit number (unit * SLOPE / 16)
ASSIGN  = WF_RANGES
MODE    = WF_LOCKSTEP
SWITCH  = 0                     ; 1: the other transfer mode from frame ROUNDS / 2 on
DIAG    = 0                     ; tools/diagnose.py: compare the five timing requests
BOUNDED = 0                     ; test wf_wait_for on a frame needing several service calls
BUSY_JOB = 0                    ; replace the job during frame one, then check both frames
CHUNK   = 0
FLAGS   = 0
IRQ     = 0                     ; 1: a raster IRQ burns about 1,300 cycles per frame and flips the
                                ; VIC bank through $DD00 the whole time; 2: one of about 6,400
                                ; cycles, no bank flip (pauses inside blocks longer than the
                                ; marker's quiet time)
RX_LIMIT = 0                    ; service byte limit; zero keeps the original wf_wait test
SERVICE_TRACE = 0               ; monitor handshake and labels for byte/cycle traces
SERVICE_PAUSE = 0               ; PAL raster ticks between calls
SERVICE_CHANGE = 0              ; change the limit during a partial block: 7, 0, 7, 0
ROLES   = 0                     ; 1: the last node gets the coordinator kernel (a role mask set)
TIMING  = WF_T_AUTO             ; gather timing (wf_timing)
GWAIT   = 0                     ; 1: wf_gwait as the gate (lines 200-300 and 0-20), 2: also the
                                ; timer
WAITC   = 0                     ; n: n PAL frames after the gather, before the next command
BLKMAX  = 0                     ; n: wf_blkmax = n before wf_job (0: the default, 255)
WAITF   = 0                     ; n: n PAL frames between wf_frame and the gather (background time)
GATE    = 0                     ; n: wf_gate pauses before each block, 1-8 times n * 5 cycles in
                                ; turn
XLOOP   = 0                     ; 1: the gather through include/wfxloop.inc's loops (with the eor
                                ; gather; a block a node, unit u's at DEST + u BYTES)
XLZP    = 0                     ; 1 (with XLOOP): the fast kind's lax from zero page (XL_ATNZP)
XRIGHT  = 0                     ; 1 (with XLOOP and VARLEN): XL_RIGHT, unit u's n bytes end at its
                                ; place's end (DEST + u BYTES + BYTES - 1); before them $ee
XTW     = 0                     ; 1 (with XLOOP): XL_TW = the most bytes + 1, XL_TAB not page
                                ; aligned
XMAP    = 0                     ; 1 (with XLOOP and VARLEN): XL_MAP, unit u's byte k to MAPBUF + 256
                                ; u + (37 k + 11 u) & 255; put back in order (unmap) before the
                                ; check
XSEC    = 0                     ; 1 (with XLOOP): XL_FAST = 0 and XL_MAKESEC = 1 (the section placed
                                ; after the include)
MTIMER  = 0                     ; n: wf_mtimer = n (the marker's timer); with it CIA 2 timer A runs
                                ; free from the start and must be left so (else error 10, RES + 9)
BKEY    = 0                     ; 1: wf_bkey (the kernels xor their blocks with wfn_bkey); the job
                                ; must get a key (wf_bkeyv not 0), else error 9 at RES + 9; 2: it
                                ; may get none; 3: as 1, then the VIC bank changes (the loop keeps
                                ; an eor of the rest)
VARLEN  = 0                     ; 1: WF_JF_VARLEN (lockstep, a cached plan, a unit a node): unit u's
                                ; block is n = (frame * 11 + u * 37) mod BYTES, then n bytes; the
                                ; rest of its place must keep the $ee put there before the frame
SHOW    = 0                     ; 1: the result on the screen (PASS or FAIL, the border green or
                                ; red; real drives, tools/hwkit.py), 2: the same for a job wf_job
                                ; must refuse
STATS   = 0                     ; 1: a build with feature 'stats': after the last frame wf_stats's
                                ; record to RES + 32 (15 bytes); 2: a build without it: wf_stats
                                ; must return C = 1, A = WF_ERR_STATE (RES + 32 $ee, RES + 33 A)
HALT    = 0                     ; debugging: stop after phase 1 (install), 2 (kernel), 3 (job) or
                                ; 4 (frames, before wf_uninstall)
        .endweak

RES     = $c000
DEST    = $4000
MAPBUF  = $4800                 ; (XMAP: 256 bytes a unit)
CIA2_PRA = $dd00
vptr    = $fb                   ; 2 bytes
upt     = $fd                   ; 2 bytes

        * = $0801
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start
        .if SHOW                ; the two parts packed behind the program: to their addresses
        lda #>(packed_r - packed + 255)
        sta shn
        lda #<packed
        ldx #>packed
        ldy #>WF_SETUP
        jsr sh_copy
        lda #>(packed_end - packed_r + 255)
        sta shn
        lda #<packed_r
        ldx #>packed_r
        ldy #>WF_RESIDENT
        jsr sh_copy
        .endif
        lda #0
        .if DIAG
        ldx #111
        .else
        ldx #31
        .endif
-       sta RES,x
        dex
        bpl -

        jsr wf_detect           ; every drive attached is switched on
        jsr wf_install
        sta RES + 8
        bcc +
        jmp fail
+       lda #1
        sta RES + 7
        lda #RX_LIMIT
        sta wf_rxlimit
        .if HALT == 1
-       jmp -
        .endif

        sei
        .if IRQ
        lda #$7f                ; no CIA1 interrupts: its timers measure
        sta $dc0d
        lda $dc0d
        lda #<rasirq
        sta $0314
        lda #>rasirq
        sta $0315
        lda #$40
        sta $d012
        lda $d011
        and #$7f
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        lda CIA2_PRA
        sta bankv
        cli
        .endif

        .if DIAG
        jsr di_init
di_again
        lda di_mode
        .else
        lda #TIMING
        .endif
        sta wf_timing
        lda #WF_D8_ALONE
        jsr wf_wake
        .if ROLES
        ldx wf_nnodes           ; the last node in unit order coordinates
        lda #WF_ROLE_COORD
        sta wf_nrole - 1,x
        .endif
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        lda #2
        sta RES + 7
        .if HALT == 2
-       jmp -
        .endif
        .if BLKMAX
        lda #BLKMAX
        sta wf_blkmax
        .endif
        .if GWAIT
        ldx #7
-       lda gwin,x
        sta wf_gwin,x
        dex
        bpl -
        .if GWAIT == 2
        lda #$20                ; (the KERNAL's CIA 1 timer A: $4025 a period)
        sta wf_gtimer + 1
        .endif
        lda #<wf_gwait
        sta wf_gate
        lda #>wf_gwait
        sta wf_gate + 1
        .endif
        .if BKEY
        lda #1
        sta wf_bkey
        .endif
        .if MTIMER
        lda #MTIMER
        sta wf_mtimer
        lda #$ff                ; CIA 2 timer A free running: the marker must not take it
        sta $dd04
        sta $dd05
        lda #%00010001
        sta $dd0e
        .endif
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc +
        sta RES + 9             ; the job does not fit: stop here
        jmp finish
+
        .if BKEY == 1 || BKEY == 3
        lda wf_bkeyv            ; (a key, so that the case tests something)
        bne +
        lda #9
        sta RES + 9
        jmp finish
+
        .endif
        .if BKEY == 3
        lda $dd00               ; another VIC bank: the bus constant no longer the key (bits 2-7
        and #3                  ; of $dd00 stay 0: docs/c64-api.md; the serial lines read back as
        eor #1                  ; released would set their latches)
        sta $dd00
        .endif
        .if XLOOP
        jsr xl_make             ; (after the bank change: its constant goes into the loops)
        bcc +
        lda #11                 ; the regions too small
        sta RES + 9
        jmp finish
+       lda #<xl_ent
        sta wf_xloop
        lda #>xl_ent
        sta wf_xloop + 1
        .endif
        .if GATE
        lda #<tgate
        sta wf_gate
        lda #>tgate
        sta wf_gate + 1
        .endif
        lda #3
        sta RES + 7
        .if HALT == 3
-       jmp -
        .endif
        .if SERVICE_TRACE
        lda #$80
        sta RES
-       lda RES
        bne -
        .endif

round
        .if VARLEN
        lda #<DEST              ; $ee everywhere: what a block does not send must stay
        sta vptr
        lda #>DEST
        sta vptr + 1
        ldx #>(UNITS * BYTES + 255)
        ldy #0
        lda #$ee
-       sta (vptr),y
        iny
        bne -
        inc vptr + 1
        dex
        bne -
        .endif
        lda RES + 10            ; frame block: 3k + 1, $5a + 17k, DELAY
        sta zt
        asl
        adc zt
        adc #1
        sta fblock
        lda #0
        sta fblock + 1
        lda RES + 10
        asl
        asl
        asl
        asl
        .if ROUNDS > 16         ; discard both carries when 17*k can exceed one byte
        clc
        .endif
        adc RES + 10
        .if ROUNDS > 16
        clc
        .endif
        adc #$5a
        sta fblock + 2
        jsr tstart
        ldx #<fblock
        ldy #>fblock
        jsr wf_frame
        .if BUSY_JOB
        .cerror ROUNDS != 2 || UNITS * BYTES != 256 || LAYOUT != WF_LINEAR || VARLEN, "BUSY_JOB needs two linear 256-byte frames"
        bcs bj_fail
        lda RES + 10
        bne bj_done             ; the next frame must still use the original job
        .if RX_LIMIT
        lda #0                  ; stop part way through the first lockstep block
        sta DEST
-       jsr wf_service
        bcs bj_fail
        lda DEST                ; unit 0 starts with $5b in frame one
        beq -
        .endif
        ldx #<replacement
        ldy #>replacement
        jsr wf_job
        sta RES + 11
        bcc bj_fail
        cmp #WF_ERR_STATE
        beq bj_done
bj_fail jmp fail
bj_done
        .endif
        .if WAITF
        ldx #WAITF
-       lda $d012
        cmp #250
        beq -
-       lda $d012
        cmp #250
        bne -
        dex
        bne --
        .endif
        .if DIAG
        bcs di_error
        ldx #$ff
        ldy #$ff
        jsr wf_wait_for
        bcc di_ok
di_error
        sta RES + 9
        jmp fail
di_ok
        .elsif BOUNDED
        ldx #0                  ; an active frame with zero budget must time out
        ldy #0
        jsr wf_wait_for
        bcc wt_fail
        cmp #WF_ERR_TIMEOUT
        bne wt_fail
        ldx #1                  ; a single byte or free-mode step cannot finish this job
        ldy #0
        jsr wf_wait_for
        bcc wt_fail
        cmp #WF_ERR_TIMEOUT
        bne wt_fail
        ldx #$ff                ; the original frame must still finish byte for byte
        ldy #$ff
        jsr wf_wait_for
        bcs wt_fail
        ldx #0                  ; now idle, zero must succeed
        ldy #0
        jsr wf_wait_for
        bcc wt_ok
wt_fail jmp fail
wt_ok
        .elsif RX_LIMIT || SERVICE_TRACE
service_loop
        lda wf_rxlimit          ; the trace records this call's limit in A
service_call
        jsr wf_service
service_return
        bcs service_done
        .if SERVICE_CHANGE
        lda wf_rxlimit
        eor #7
        sta wf_rxlimit
        .endif
        .if SERVICE_PAUSE
        ldx #SERVICE_PAUSE
-       lda $d012
        cmp #250
        beq -
-       lda $d012
        cmp #250
        bne -
        dex
        bne --
        .endif
        jmp service_loop
service_done
        .else
        jsr wf_wait
        .endif
        jsr tstop
        .if STATS == 1
        jsr wf_stats            ; the record of the frame just completed
        stx vptr
        sty vptr + 1
        ldy #14
-       lda (vptr),y
        sta RES + 32,y
        dey
        bpl -
        lda wf_xtype            ; uninstall resets the chosen gather timing
        sta RES + 47
        .elsif STATS == 2
        jsr wf_stats
        sta RES + 33
        lda #0
        rol
        eor #1                  ; ($ee for C = 1, $ef for C = 0)
        ora #$ee
        sta RES + 32
        .endif
        .if XMAP
        jsr unmap
        .endif
        lda #4
        sta RES + 7
        jsr verify
        .if BUSY_JOB
        lda RES + 10
        bne +
        ldx #0                  ; save the interrupted frame for run.py before reusing DEST
-       lda DEST,x
        sta MAPBUF,x
        inx
        bne -
+
        .endif
        .if WAITC
        ldx #WAITC
-       lda $d012
        cmp #250
        beq -
-       lda $d012
        cmp #250
        bne -
        dex
        bne --
        .endif
        ldx #12                 ; the nodes' times, units and the resplits
-       lda wf_ntime,x
        sta RES + 16,x
        dex
        bpl -
        inc RES + 10
        .if DIAG
        jsr di_sample
        bcc +
        jmp di_again
+
        .endif
        .if SWITCH                ; half way: the other transfer mode, a new wf_kernel and wf_job
        lda RES + 10
        cmp #ROUNDS / 2
        bne sw_done
        lda job + 3
        eor #WF_FREE
        sta job + 3
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc sw_done
        sta RES + 9
        jmp finish
sw_done
        .endif
        lda RES + 10
        cmp #ROUNDS
        beq +
        jmp round
+

finish
        .if HALT
-       jmp -
        .endif
        .if (FLAGS & WF_JF_IDLE) && !SHOW ; RES + 63 = $77 and a wait: run.py reads the counters
        lda #$77
        sta RES + 63
-       lda RES + 63
        cmp #$78                ; (run.py: done)
        bne -
        .endif
        .if MTIMER
        lda $dd0e               ; still continuous and running
        and #%00001001
        cmp #%00000001
        beq +
        lda #10
        sta RES + 9
+
        .endif
        jsr wf_uninstall
        lda #5
        sta RES + 7
        lda #$aa
        sta RES
        .if SHOW
        jmp sh_show
        .endif
-       jmp -

fail    lda #$ee
        sta RES
        .if SHOW
        jmp sh_show
        .endif
-       jmp -

        .if SHOW
; the result on the screen, the KERNAL's screen and interrupt back first
sh_show sei
        lda #$37
        sta $01
        jsr $fd15               ; RESTOR: the vectors
        jsr $fda3               ; IOINIT
        jsr $ff5b               ; CINT: VIC and screen
        cli
        ldx #0                  ; pass: done, no mismatch, every round, the job's error as expected
        lda RES
        cmp #$aa
        bne sh_f
        .if SHOW == 2
        lda RES + 9
        cmp #WF_ERR_JOB
        bne sh_f
        .else
        lda RES + 1
        ora RES + 2
        ora RES + 9
        bne sh_f
        lda RES + 10
        cmp #ROUNDS
        bne sh_f
        .endif
        inx
sh_f    lda sh_col,x
        sta $d020
        txa
        asl a
        asl a
        asl a
        jsr sh_str              ; PASS or FAIL
        lda #sh_nod - sh_txt
        jsr sh_str
        lda RES + 8
        jsr sh_hex
        lda #sh_err - sh_txt
        jsr sh_str
        lda RES + 9
        jsr sh_hex
        lda #sh_rnd - sh_txt
        jsr sh_str
        lda RES + 10
        jsr sh_hex
        lda #sh_mis - sh_txt
        jsr sh_str
        lda RES + 2
        jsr sh_hex
        lda RES + 1
        jsr sh_hex
        lda #sh_cyc - sh_txt    ; the last frame's cycles: $ffffffff minus the count
        jsr sh_str
        ldx #3
-       lda RES + 3,x
        eor #$ff
        jsr sh_hex
        dex
        bpl -
        .if DIAG
        jsr di_show
        .endif
        lda #13
        jsr $ffd2
-       jmp -

sh_str  tay                     ; the string at sh_txt + A, to its 0
-       lda sh_txt,y
        beq +
        jsr $ffd2
        iny
        bne -
+       rts

sh_hex  pha                     ; A as two hex digits (X kept)
        lsr a
        lsr a
        lsr a
        lsr a
        jsr sh_dig
        pla
        and #15
sh_dig  cmp #10
        bcc +
        adc #6
+       adc #'0'
        jmp $ffd2

sh_col  .byte 2, 5              ; red, green
        .enc "none"
sh_txt  .text 13, "FAIL", 0, 0, 0
        .text 13, "PASS", 0, 0, 0
sh_nod  .text 13, "NODES $", 0
sh_err  .text 13, "JOB ERROR $", 0
sh_rnd  .text 13, "FRAMES $", 0
sh_mis  .text 13, "MISMATCHES $", 0
sh_cyc  .text 13, "LAST FRAME $", 0
        .if DIAG
        .include "diagnose.inc"
        .endif
        .endif

; check every byte of the frame: unit u, byte r = (u * 29 + r * 7 + frame + param0) & 255
verify  lda #<DEST
        sta upt
        lda #>DEST
        sta upt + 1
        lda #0
        sta vu
vunit   .if LAYOUT == WF_LINEAR
        lda upt                 ; unit after unit
        sta vptr
        lda upt + 1
        sta vptr + 1
        clc
        lda upt
        adc #BYTES
        sta upt
        bcc +
        inc upt + 1
+
        .elsif LAYOUT == WF_COLUMNS
        clc                     ; column u
        lda #<DEST
        adc vu
        sta vptr
        lda #>DEST
        adc #0
        sta vptr + 1
        .else
        lda vu                  ; the table's entry
        asl
        tax
        lda table,x
        sta vptr
        lda table + 1,x
        sta vptr + 1
        .endif
        lda vu                  ; first value: u * 29 + frame + param0
        sta zt
        asl
        sta zt2
        asl
        asl
        asl
        asl
        sec
        sbc zt2
        sec
        sbc zt
        clc
        adc fblock
        clc
        adc fblock + 2
        sta vv
        .if VARLEN
        lda vu                  ; n, the block's first byte
        jsr vlen
        sta vn
        ldy #0
        cmp (vptr),y
        beq vl_n0
        jsr vbad
vl_n0
        .if XRIGHT
        lda #BYTES - 1          ; XL_RIGHT: $ee up to BYTES - 1 - n, then the formula
        sec
        sbc vn
        sta vs
        ldx #1
vr_l    cpx #BYTES
        beq vl_e
        txa
        tay
        lda #$ee
        cpx vs
        beq +
        bcc +
        lda vv
        clc
        adc #7
        sta vv
+       cmp (vptr),y
        beq +
        jsr vbad
+       inx
        bne vr_l
        .endif
        ldx #1                  ; byte r: the formula up to n, then $ee
vl_r    lda vv
        clc
        adc #7
        sta vv
        cpx #BYTES
        beq vl_e
        txa
        tay
        lda #$ee
        cpx vn
        beq +
        bcs ++
+       lda vv
+       cmp (vptr),y
        beq +
        jsr vbad
+       inx
        bne vl_r
vl_e    clc
        lda vptr
        adc #BYTES
        sta vptr
        jmp vl_nu
        .endif
        ldx #BYTES
-       ldy #0
        lda (vptr),y
        cmp vv
        beq +
        inc RES + 1
        bne +
        inc RES + 2
+       lda vv
        clc
        adc #7
        sta vv
        clc
        lda vptr
        .if LAYOUT == WF_COLUMNS
        adc #STRIDE
        .else
        adc #1
        .endif
        sta vptr
        bcc +
        inc vptr + 1
+       dex
        bne -
vl_nu   inc vu
        lda vu
        cmp #UNITS
        beq +
        jmp vunit
+       rts

        .if VARLEN
vbad    inc RES + 1
        bne +
        inc RES + 2
+       rts
vn      .byte 0
vs      .byte 0
; A = (frame * 11 + A * 37) mod BYTES, as the kernel (testk.s vlen)
vlen    sta zt
        lda #0
        sta vk
        sta vk + 1
        ldy #37
-       clc
        lda vk
        adc zt
        sta vk
        bcc +
        inc vk + 1
+       dey
        bne -
        lda fblock
        sta zt
        ldy #11
-       clc
        lda vk
        adc zt
        sta vk
        bcc +
        inc vk + 1
+       dey
        bne -
-       lda vk
        sec
        sbc #BYTES
        tay
        lda vk + 1
        sbc #0
        bcc +
        sta vk + 1
        sty vk
        jmp -
+       lda vk
        rts
vk      .word 0
        .endif

        .if IRQ
; music player stand-in: about 1,300 cycles, and a VIC bank switch the way Krill's loader allows
; it (a constant store, $DD00 bits 2-7 stay 0)
rasirq  lda #$ff
        sta $d019
        .if IRQ == 2
        ldy #5
ri_o    ldx #0
ri_i    dex
        bne ri_i
        dey
        bne ri_o
        jmp $ea81
        .endif
        ldx #0
-       dex
        bne -
        lda bankv
        eor #1
        and #3
        sta bankv
        sta CIA2_PRA
        jmp $ea81
bankv   .byte 0
        .endif

; CIA1 timer A counts phi2, timer B counts timer A underflows: a 32-bit cycle counter
tstart  lda #0
        sta $dc0e
        sta $dc0f
        lda #$ff
        sta $dc04
        sta $dc05
        sta $dc06
        sta $dc07
        lda #%01010001          ; B: count A underflows, load, start
        sta $dc0f
        lda #%00010001          ; A: load, continuous, start
        sta $dc0e
        rts
tstop   lda #0
        sta $dc0e
        lda $dc04
        sta RES + 3
        lda $dc05
        sta RES + 4
        lda $dc06
        sta RES + 5
        lda $dc07
        sta RES + 6
        rts

        .if GWAIT
gwin    .word 200, 300, 0, 20
        .endif
        .if GATE
tgate   inc tgn                 ; wf_gate: a pause before the block, 1-8 times GATE * 5 cycles
        lda tgn
        and #7
        tax
        inx
tg_n    ldy #GATE
-       dey
        bne -
        dex
        bne tg_n
        rts
tgn     .byte 0
        .endif

        .if ROLES
kset    .byte WF_KSET_ROLES | 4 ; per drive family and role
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41, kern41_end - kern41
        .byte 1 << WF_ROLE_RENDER
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41c, kern41c_end - kern41c
        .byte 1 << WF_ROLE_COORD
        .byte 1 << WF_1581
        .word kern81, kern81_end - kern81
        .byte 1 << WF_ROLE_RENDER
        .byte 1 << WF_1581
        .word kern81c, kern81c_end - kern81c
        .byte 1 << WF_ROLE_COORD
        .else
kset    .byte 2                 ; the test kernel for the 1541 family and for the 1581
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word kern41, kern41_end - kern41
        .byte 1 << WF_1581
        .word kern81, kern81_end - kern81
        .endif
job     .byte UNITS, BYTES, 3, MODE, LAYOUT
        .if LAYOUT == WF_TABLE
        .word table
        .else
        .word DEST
        .endif
        .byte STRIDE, 0, ASSIGN, CHUNK, FLAGS
        .byte 0                 ; +12 role mask (WF_JF_ROLES only)
        .if MODE == WF_FREE || SWITCH
        .word fpackage          ; +13 the free mode package
        .else
        .word 0
        .endif
fblock  .word 0
        .byte 0, DELAY, SLOPE
        .if BUSY_JOB
replacement                     ; a different, valid lockstep descriptor
        .byte 1, 16, 3, WF_LOCKSTEP, WF_LINEAR
        .word $4400
        .fill 10, 0
        .endif
vu      .byte 0
vv      .byte 0
zt      .byte 0
zt2     .byte 0

        .if LAYOUT == WF_TABLE
table                           ; units in reverse order
        .for u = 0, u < UNITS, u += 1
        .word DEST + (UNITS - 1 - u) * BYTES
        .next
        .endif

        .if MODE == WF_FREE || SWITCH
fpackage .binary FREEPKG         ; tools/build.py: wffree.bin
        .endif
kern41  .binary KERN1541BIN
kern41_end
kern81  .binary KERN1581BIN
kern81_end
        .if ROLES
kern41c .binary KERN1541CBIN
kern41c_end
kern81c .binary KERN1581CBIN
kern81c_end
        .endif
        .if XMAP
; unmap: unit u's n bytes (n its length byte at DEST + u BYTES) from MAPBUF back to their
; places after it, in order (with XRIGHT the last n of the BYTES - 1)
unmap   ldx #0
um_u    lda xmdl,x
        sta vptr
        lda xmdh,x
        sta vptr + 1
        lda xmtl,x
        sta um_t + 1
        lda xmth,x
        sta um_t + 2
        txa
        clc
        adc #>MAPBUF
        sta um_b + 2
        ldy #0
        lda (vptr),y            ; n
        beq um_n
        sta zt2
        .if XRIGHT
        lda #XMM
        sec
        sbc zt2
        .else
        lda #0
        .endif
        sta zt                  ; k
um_k    ldy zt
um_t    lda $ffff,y             ; (the map's byte k)
        tay
um_b    lda MAPBUF & $ff00,y
        ldy zt
        iny
        sta (vptr),y
        inc zt
        dec zt2
        bne um_k
um_n    inx
        cpx #UNITS
        bne um_u
        rts
XMM     = BYTES - 1             ; (the most bytes, VARLEN)
xmdl    .byte <(DEST + range(UNITS) * BYTES)
xmdh    .byte >(DEST + range(UNITS) * BYTES)
xmtl    .byte <(xmt + range(UNITS) * XMM)
xmth    .byte >(xmt + range(UNITS) * XMM)
xmt
        .for xmu := 0, xmu < UNITS, xmu += 1
        .byte (range(XMM) * 37 + 11 * xmu) & 255
        .endfor
        .cerror !VARLEN || MAPBUF + 256 * UNITS > WF_SETUP || DEST + UNITS * BYTES > MAPBUF, "XMAP"
        .endif
        .if XLOOP
XL_N    = UNITS
XL_DEST = DEST + range(UNITS) * BYTES
XL_MAX  = [(VARLEN ? BYTES - 1 : BYTES)] x UNITS
XL_VARLEN = VARLEN
XL_ZP   = vptr                  ; (free until the frames' check)
XL_NOP  = 1
        .if XLZP
XL_ATNZP = $f8                  ; (run.py's resident: WF_ZP $f8)
        .endif
XL_RIGHT = XRIGHT
        .if XMAP
XL_MAP  = 1
XL_MAPT = xmt + range(UNITS) * XMM
XL_MAPB = MAPBUF + range(UNITS) * 256
        .endif
        .if XTW
XL_TW   = XL_MAX[0] + 1           ; (every unit has the same most bytes)
        .endif
XL_FAST = !XSEC
XL_MAKESEC = XSEC
        .include "wfxloop.inc"
        .if XSEC
        .dsection xl_makesec
        .endif
        .if XTW
XL_TAB  = * + 17                ; (not page aligned)
        * = XL_TAB + 2 * XL_TW * UNITS
        .else
        .align 256
XL_TAB  = *
        * = XL_TAB + 512 * UNITS
        .endif
XL_REG  = [*, WF_SETUP, $c000]  ; (the setup part's: free after wf_install)
XL_REGE = [DEST, WF_RESIDENT, $d000]
        .endif
        .cerror * > DEST, "host program runs into the destination"

        .if SHOW
; the two Wulf64 parts packed (a shorter file for a disk), copied at start (into DEST and
; above: it is not used yet)
sh_copy sta vptr                ; shn pages from A/X to page Y
        stx vptr + 1
        sty upt + 1
        ldy #0
        sty upt
-       lda (vptr),y
        sta (upt),y
        iny
        bne -
        inc vptr + 1
        inc upt + 1
        dec shn
        bne -
        rts
shn     .byte 0
packed  .binary SETUPPRG, 2
packed_r .binary RESPRG, 2
packed_end
        .cerror packed_end > WF_SETUP, "the packed parts run into their addresses"
        .cerror ((packed_r - packed + 255) >> 8) * 256 > WF_RESIDENT - WF_SETUP, "the setup part runs into the resident"
        .else
; the two Wulf64 parts, at the addresses they were built for
        * = WF_SETUP
        .binary SETUPPRG, 2
        * = WF_RESIDENT
        .binary RESPRG, 2
        .endif
