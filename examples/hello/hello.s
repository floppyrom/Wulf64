; hello.s - the C64 side of the hello example: four drives (or one, or any mix of 1541, 1570,
; 1571 and 1581 at devices 8-11) draw an animated pattern into the screen, the C64 only shows it.
;
; The steps every Wulf64 program takes (docs/getting-started.md walks through them):
;   1. wf_detect, wf_install: find the drives and start a node core on each
;   2. wf_wake: choose the gather timing for the drives found
;   3. wf_kernel: upload the kernel (kernel.s), one build per drive family
;   4. wf_job: describe the work: 40 units (screen columns) of 25 bytes, into screen RAM
;   5. per frame: wf_frame starts it, wf_service receives the results (call it until C = 1)
;   6. wf_uninstall: the drives go back to their DOS
;
; build.py assembles it with the two framework parts at the addresses they were built for
; (WF_SETUP, WF_RESIDENT) and the kernel's two builds (K41BIN, K81BIN). The finished PRG loads and
; runs from BASIC: LOAD"HELLO",8,1 then RUN. A key ends it.
;
; For tests (run.py) the program also keeps a record at RES: +0 $aa once FRAMES frames are done
; (0: run until a key), +1 the error code of a failed call (0: none), +2 the nodes, +3/+4 the
; frames completed, +5 the number of the frame now on the screen (low byte).

        .include "wulf64.inc"   ; the jump table (WF_RESIDENT, WF_SETUP set by build.py) and
                                ; constants

        .weak
FRAMES  = 0                     ; frames to run before stopping (0: until a key)
        .endweak

RES     = $c000
SCREEN  = $0400
COLRAM  = $d800
CHARSET = $3800                 ; our character set ($d018 = $1e)
GETIN   = $ffe4                 ; KERNAL: a key from the buffer (0: none)

        * = $0801               ; BASIC: 2026 SYS start
        .word +, 2026
        .null $9e, format("%d", start)
+       .word 0

start   lda #0
        ldx #7
-       sta RES,x
        dex
        bpl -
        lda #1
        sta $cc                 ; the KERNAL's cursor off: it would blink into the picture
        jsr colours

        ; 1. find the drives and start the node cores. wf_detect switches on every drive it can
        ; use (a program with a setup screen lets the user switch them in wf_devices first).
        jsr wf_detect
        jsr wf_install          ; A = nodes; C = 1 and A = the error when none could start
        bcs fail
        sta RES + 2

        ; 2. after wf_install, before any job: the gather timing for these drives
        lda #WF_D8_ALONE
        jsr wf_wake

        ; 3. the kernel: one build for the 1541 family, one for the 1581 (kset below)
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        bcs error

        ; 4. the work per frame
        ldx #<job
        ldy #>job
        jsr wf_job
        bcs error

        ; 5. the frame loop
frame   ldx #<fblock            ; the frame number and parameters
        ldy #>fblock
        jsr wf_frame            ; the drives compute; wf_frame returns at once
        bcs error
-       ; (a real program does its own work here: music, raster effects, input)
        jsr wf_service          ; receives what is ready; C = 1 once the frame is complete
        bcc -
        lda fblock              ; the frame is on the screen
        sta RES + 5
        inc RES + 3
        bne +
        inc RES + 4
+       inc fblock              ; the next frame's number
        bne +
        inc fblock + 1
+       .if FRAMES
        lda RES + 3
        cmp #<FRAMES
        bne +
        lda RES + 4
        cmp #>FRAMES
        beq stop
+
        .endif
        jsr GETIN               ; a key ends it
        beq frame

        ; 6. the drives back to their DOS, the bus back to the KERNAL
stop    jsr wf_uninstall
        lda #$aa
        sta RES
        .if FRAMES
-       jmp -                   ; (the test, run.py: keep the screen as it is)
        .endif
        lda #0
        sta $cc                 ; the cursor back on
        jmp normal              ; the usual screen, then rts to BASIC

; a call failed: its error code (WF_ERR_*, include/wfdefs.inc) at RES + 1, a red border
error   jsr fail
        jmp wf_uninstall        ; the nodes back to their DOS (then rts to BASIC)
fail    sta RES + 1             ; (wf_install failed: no nodes to stop)
        lda #2
        sta $d020
        lda #0
        sta $cc
        rts

; colours: the drives write a shade (a character code, $40-$4f) per cell. The shades are our own
; characters (build.py shades.bin: multicolour, dithered from black through purple and pink to
; yellow), copied into a character set at CHARSET; colour RAM and the four colours never change.
colours ldx #0
-       lda SHADES,x
        sta CHARSET + $40 * 8,x
        inx
        cpx #128
        bne -
        ldx #0
-       lda #$40                ; a black screen first
        sta SCREEN,x
        sta SCREEN + $100,x
        sta SCREEN + $200,x
        sta SCREEN + $2e8,x
        lda #8 | 7              ; colour RAM: multicolour, %11 yellow
        sta COLRAM,x
        sta COLRAM + $100,x
        sta COLRAM + $200,x
        sta COLRAM + $2e8,x
        inx
        bne -
        lda #0                  ; %00 black (and the border)
        sta $d020
        sta $d021
        lda #4                  ; %01 purple
        sta $d022
        lda #10                 ; %10 pink
        sta $d023
        lda #$18                ; multicolour characters
        sta $d016
        lda #$1e                ; screen $0400, characters at CHARSET
        sta $d018
        rts

; normal: the screen as BASIC wants it back
normal  lda #$08
        sta $d016
        lda #$15
        sta $d018
        lda #14
        sta $d020
        lda #6
        sta $d021
        lda #147                ; (clear the screen)
        jmp $ffd2

; The kernel set (wf_kernel): how many variants, then per variant the drive types it serves (bit
; n = type n), its address in C64 memory and its length. A variant no node needs is not sent.
kset    .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571    ; the 1541 family shares a memory map
        .word k41, k41_end - k41
        .byte 1 << WF_1581
        .word k81, k81_end - k81

; The job (wf_job): what one frame is.
job     .byte 40                ; +0  units per frame: the 40 screen columns
        .byte 25                ; +1  bytes per unit: the 25 rows
        .byte 0                 ; +2  parameter bytes per frame (after the frame number)
        .byte WF_LOCKSTEP       ; +3  transfer mode
        .byte WF_COLUMNS        ; +4  layout: byte r of unit u to dest + u + r * stride
        .word SCREEN            ; +5  destination
        .byte 40                ; +7  stride: a screen row
        .byte 0                 ; +8  (reserved: 0)
        .byte WF_RANGES         ; +9  assignment: each node one range of columns, sized by speed
        .byte 0                 ; +10 chunk (interleaved jobs only)
        .byte 0                 ; +11 flags (WF_JF_*)
        .byte 0                 ; +12 role mask (WF_JF_ROLES only)
        .word 0                 ; +13 free mode package (WF_FREE only)

; The frame block (wf_frame): the frame number, then the job's parameter bytes (none here).
fblock  .word 0

; the kernel's two builds (build.py)
k41     .binary K41BIN
k41_end
k81     .binary K81BIN
k81_end
SHADES  .binary SHADESBIN       ; the 16 shades (build.py)
        .cerror * > WF_SETUP, "the program runs into the setup part"

; the framework's two parts, at the addresses they were built for
        * = WF_SETUP
        .binary SETUPPRG, 2     ; (skip the load address)
        * = WF_RESIDENT
        .binary RESPRG, 2
