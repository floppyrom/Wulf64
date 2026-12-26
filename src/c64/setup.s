; setup.s - Wulf64, the C64's setup part (wfsetup-c64.prg): finds the drives and their
; types, installs the node core of each type (1541, 1570/1571, 1581) on the drives switched on in
; wf_devices. wf_calibrate is reserved (the speeds stay the types' nominal ones). Uses the
; KERNAL, so it runs before Krill's install and before the cluster takes the bus over.
;
; Detection follows Krill's Loader r194 (src/install.s: getmodel, drvch1541u), Copyright 2022
; Gunnar Ruthenberg, used under its license (third_party/krill_loader/LICENSE.txt).
;
; Built by tools/build.py.

        .cpu "6502"

        .include "../../include/wulf64.inc"

        .weak
WF_SETUP    = $6000
WF_RESIDENT = $8000
WF_ZP       = $f8
WFF_HOOK    = 0                 ; wf_bghook calls (feature 'hook')
WFF_INSTALL = 1                 ; 0: without the core images (a detector: wf_detect and its follower
                                ; scan); wf_install then returns WF_ERR_STATE
WFF_BOOT81  = 0                 ; 1: on a bus of 1581s only the boot receiver (src/drive/boot81.s)
                                ; and the core for all at once (bcast81); parked drives
                                ; (WF_F_PARKED)
WFF_FAMILY  = 1                 ; 0: without the 1541 and 1571 cores (2 KB): a part for 1581s only
        .endweak

CIA2_PRA    = $dd00
CIA2_DDRA   = $dd02
DDRA_CLEAR  = $37               ; ATN asserted, CLK and DATA released (Krill's convention)

LISTEN  = $ffb1
SECOND  = $ff93
CIOUT   = $ffa8
UNLSN   = $ffae
TALK    = $ffb4
TKSA    = $ff96
ACPTR   = $ffa5
UNTLK   = $ffab
STATUS  = $90

up_src  = WF_ZP + 1             ; 2 bytes
up_dst  = WF_ZP + 3             ; 2 bytes

        * = WF_SETUP - 2
        .word WF_SETUP
        jmp wf_detect_          ; +0
        jmp wf_reu_             ; +3
        jmp wf_install_         ; +6
        jmp wf_calibrate_       ; +9
wf_devices_                     ; +12: device, type, flags (bit 0 on), speed (x16)
        .fill 4 * 4, 0

; wf_detect: devices 8-11, their types from the DOS ROM (M-R), and for a 1541 whether VIA1 port A
; reads back the pages the core dispatches through. Fills wf_devices; a usable drive is switched
; on, device 8 is marked as the loader drive. Out: A = devices that answered.
wf_detect_
        ldx #4 * 4 - 1
        lda #0
-       sta wf_devices_,x
        dex
        bpl -
        sta dd_found
        sta di_off
        lda #8
        sta up_dev
dd_dev  lda #<$e5c6             ; "1541", "1570", "1571" in the 1541 family's ROM
        ldx #>$e5c6
        jsr mread2
        bcs dd_next             ; no device
        inc dd_found
        ldy di_off
        pha
        lda up_dev
        sta wf_devices_ + 0,y
        cmp #8
        bne +
        lda #WF_F_LOADER
        sta wf_devices_ + 2,y
+       pla
        cmp #$34                ; '4'
        beq dd_1541
        cmp #$37                ; '7'
        bne dd_1581
        lda #WF_1570
        cpx #$b1                ; '1' with bit 7: a 1571
        bcc +
        lda #WF_1571
+       ldx #32
        bne dd_set
dd_1581 lda #<$a6e9             ; the '8' of the 1581's ID string
        ldx #>$a6e9
        jsr mread2
        cmp #$38
        bne dd_frgn
        lda #WF_1581
        ldx #32
        bne dd_set
dd_frgn lda #WF_FOREIGN         ; answers, but not a drive we know: left out
        ldx #0
        ldy di_off
        sta wf_devices_ + 1,y
        jmp dd_next
dd_1541 jsr portaok
        lda #WF_1541
        ldx #16
        bcc dd_set
        ldy di_off              ; port A does not read back: no lockstep follower
        sta wf_devices_ + 1,y
        txa
        sta wf_devices_ + 3,y
        lda wf_devices_ + 2,y
        ora #WF_F_NOFOLLOW
        sta wf_devices_ + 2,y
        jmp dd_next
dd_set  ldy di_off              ; A = type, X = speed: switched on
        sta wf_devices_ + 1,y
        txa
        sta wf_devices_ + 3,y
        lda wf_devices_ + 2,y
        ora #WF_F_ON
        sta wf_devices_ + 2,y
dd_next lda di_off
        clc
        adc #4
        sta di_off
        inc up_dev
        lda up_dev
        cmp #12
        beq +
        jmp dd_dev
+       lda dd_found
        clc
        rts

dd_found .byte 0

; wf_detect_followers: rescans only devices 9-11, preserving the device-8
; descriptor after an early Krill installation has replaced drive-8 DOS.
; The same M-R detection is used for the follower devices. Out: A =
; number of followers responding. This is an internal entry point: the
; caller takes its address from the generated setup label file.
wf_detect_followers_
        ldx #15
        lda #0
-       sta wf_devices_,x
        dex
        cpx #3
        bne -
        sta dd_found
        lda #4
        sta di_off
        lda #9
        sta up_dev
        jmp dd_dev

; mread2: two bytes of drive memory at A (low), X (high) with "M-R". Out: A = the first, X = the
; second; C = 1 if the device does not answer.
mread2  sta mr_cmd + 3
        stx mr_cmd + 4
        ldx #mr_cmd_end - mr_cmd
        lda #<mr_cmd
        ldy #>mr_cmd
        jsr dcmd
        bcs +
        lda up_dev
        jsr TALK
        lda #$6f
        jsr TKSA
        jsr ACPTR
        sta mr_cmd + 3
        jsr ACPTR
        tax
        jsr UNTLK
        lda mr_cmd + 3
        clc
+       rts

mr_cmd  .byte $4d, $2d, $52, 0, 0, 2  ; "M-R", address, 2 bytes
mr_cmd_end

; portaok: on a 1541, runs a probe with "M-E" from the command buffer: VIA1 port A as outputs,
; then $02 and $00 written and read back. Out: C = 0 if both read back. A 1541-II grounds bit 0
; and a 1541-C has its track 0 sensor there (Krill's install.s), so the core's pages are even;
; this checks the rest.
portaok ldx #pa_cmd_end - pa_cmd
        lda #<pa_cmd
        ldy #>pa_cmd
        jsr dcmd
        bcs +
        lda #<$0300
        ldx #>$0300
        jsr mread2
        bcs +
        cmp #1                  ; 0: both read back
+       rts

pa_cmd  .byte $4d, $2d, $45, $05, $02 ; "M-E" at $0205: the code right behind the command
        .logical $0205
        sei
        ldx #$ff
        stx $1803               ; port A: all outputs
        ldy #$02                ; the core's second dispatch page, then its first
-       sty $1801
        cpy $1801
        bne +                   ; does not read back: X stays $ff
        dey
        dey
        bpl -
        inx                     ; both read back: X = 0
+       stx $0300
        cli
        rts
        .endlogical
pa_cmd_end
        .cerror pa_cmd_end - pa_cmd > 41, "the probe does not fit the 1541's command buffer"

; dcmd: X bytes from A (low), Y (high) to the command channel of device up_dev. Out: C = 1 if
; the device does not answer.
dcmd    sta up_src
        sty up_src + 1
        stx up_n
        jsr up_listen
        lda STATUS
        bmi dcm_none
        ldy #0
-       lda (up_src),y
        jsr CIOUT
        iny
        cpy up_n
        bne -
        jsr UNLSN
        lda STATUS
        bmi dcm_fail
        clc
        rts
dcm_none jsr UNLSN
dcm_fail sec
        rts

wf_reu_ ldx #0                  ; reserved: no REU support yet
        ldy #0
        clc
        rts

wf_calibrate_
        clc                     ; reserved: the speeds stay as wf_install set them
        rts

; wf_install: the node core of its type to every drive switched on (KERNAL M-W and M-E), then
; the C64 takes the bus over: ATN asserted, CLK and DATA released, which sends every node to its
; command loop. A drive of a type without a core (WF_FOREIGN) is switched off and left in its
; DOS. The speed in wf_devices is kept if set, else the type's nominal speed is filled in.
; Out: A = nodes; C = 1, A = WF_ERR_NODRIVE if none, WF_ERR_UPLOAD if a drive did not answer or a
; parked one (WF_F_PARKED) cannot be given the core: that takes WFF_BOOT81 = 1 and a bus of 1581s.
wf_install_
        .if !WFF_INSTALL
        lda #WF_ERR_STATE
        sec
        rts
        .else
        ldx #12                 ; wf_bus81: $80 every drive found is a 1581, $40 every one a 1570,
        lda #$c0                ; 1571 or 1581 (the fast gather timing)
di_bus  ldy wf_devices_ + 0,x
        beq di_bnx
        ldy wf_devices_ + 1,x
        cpy #WF_1581
        beq di_bnx
        and #$40                ; not a 1581
        cpy #WF_1570
        bcc di_b0
        cpy #WF_1581
        bcc di_bnx              ; a 1570 or 1571
di_b0   lda #0
di_bnx  dex
        dex
        dex
        dex
        bpl di_bus
        sta wf_bus81
        jsr isntsc              ; and $20 on an NTSC C64 (wf_wake, wf_plan)
        bcc +
        lda #$20
        ora wf_bus81
        sta wf_bus81
+
        lda #0
        sta wf_nnodes
        sta di_off
di_dev  ldx di_off
        lda wf_devices_ + 0,x
        beq di_skip
        lda wf_devices_ + 2,x
        and #WF_F_ON
        bne +
di_skip jmp di_next
+
        ldy wf_devices_ + 1,x
        cpy #WF_1581 + 1
        bcs di_none             ; WF_FOREIGN
        lda wf_devices_ + 2,x
        and #WF_F_PARKED        ; it waits in the boot receiver already (wf_park): nothing to write,
        beq di_new              ; the broadcast below starts it
        .if WFF_BOOT81
        bit wf_bus81            ; (which goes out on a bus of 1581s only)
        bmi di_node
        .endif
        jmp di_err              ; no way to give it the core: an error, not a node that never
                                ; answers
di_new  jsr di_what
        lda ci_pieces,y
        bne +
di_none lda wf_devices_ + 2,x   ; no core for this type: switched off
        and #~WF_F_ON & $ff
        sta wf_devices_ + 2,x
        jmp di_next
+       sta up_n
        lda ci_img_lo,y
        sta up_src
        lda ci_img_hi,y
        sta up_src + 1
        lda #0
        sta up_dst
        lda ci_load,y
        sta up_dst + 1
        lda wf_devices_ + 0,x
        sta up_dev
        jsr up_write
        bne di_err              ; KERNAL STATUS: no drive
        ldx di_off
        ldy wf_devices_ + 1,x
        jsr di_what
        lda #0
        ldx ci_exec,y
        jsr up_exec
di_node ldx di_off
        ldy wf_devices_ + 1,x
        lda wf_devices_ + 3,x   ; speed
        bne +
        lda ci_speed,y
        sta wf_devices_ + 3,x
+       ldy wf_nnodes
        sta wf_nspeed,y
        lda wf_devices_ + 0,x
        sta wf_ndev,y
        lda wf_devices_ + 1,x
        sta wf_ntype,y
        inc wf_nnodes
di_next lda di_off
        clc
        adc #4
        sta di_off
        cmp #16
        beq +
        jmp di_dev
+       lda wf_nnodes
        bne +
        lda #WF_ERR_NODRIVE
        sec
        rts
+       lda CIA2_PRA            ; Krill's convention: latch bits 2-7 at 0, lines switched with $DD02
        and #3
        sta CIA2_PRA
        .if WFF_INSTALL && WFF_BOOT81
        bit wf_bus81            ; 1581s only: they run the boot receiver, the core for all at once
        bpl +
        jsr bcast81
        ldy #60                 ; (the boot receivers start their cores at once)
        bne di_pre
+
        .endif
        ldy #250                ; every node has reached its prestart loop
di_pre  jsr dlyhk
        lda #DDRA_CLEAR         ; take the bus over
        sta CIA2_DDRA
        ldy #30                 ; every node sees 8 ms of it and goes to its command loop
        jsr dlyhk
        lda wf_nnodes
        clc
        rts
di_err  lda #0                  ; (no cluster: the calls of the resident part refuse)
        sta wf_nnodes
        lda #WF_ERR_UPLOAD
        sec
        rts

        .include "isntsc.inc"   ; C = 1 on an NTSC C64

; di_what: Y = the drive's type, or 5 (the tables' boot receiver) on a bus of 1581s only
di_what
        .if WFF_BOOT81
        bit wf_bus81
        bpl +
        ldy #5
+
        .endif
        rts
        .endif                  ; (WFF_INSTALL)

        .if WFF_INSTALL && WFF_BOOT81
; bcast81: the 1581 core to every boot receiver at once (src/drive/boot81.s): the go, then the
; image and its eor, a bit on DATA at each change of CLK (about 420 cycles a byte: the receivers
; need about 22 of theirs a bit and 50 more a byte). Lines through $DD02 (0: asserted). The
; interrupts stay on: the receivers wait for each change of CLK, and an interrupt only lengthens
; a hold (a tune can play on through the next part's start)
bcast81 lda #$2f                ; the go: CLK alone for 75 ms, DATA alone for 75 ms (the receivers
                                ; count 61 ms of each), all released
        jsr bc_hold
        lda #$1f
        jsr bc_hold
        lda #$3f
        sta CIA2_DDRA
        sta bc_clk
        ldy #20
        jsr dlyhk
        lda #<img1581
        sta up_src
        lda #>img1581
        sta up_src + 1
        lda #<(img1581 - img1581_end)
        sta up_tmp
        lda #>(img1581 - img1581_end)
        sta up_tmp + 1
        lda up_tmp              ; minus the length first
        jsr bc_byte
        lda up_tmp + 1
        jsr bc_byte
        lda #0
        sta bc_sum
-       ldy #0
        lda (up_src),y
        pha
        eor bc_sum
        sta bc_sum
        pla
        jsr bc_byte
        inc up_src
        bne +
        inc up_src + 1
+
        .if WFF_HOOK
        lda up_src              ; (every 32 bytes the part's own work, wf_bghook: the receivers
        and #31                 ; wait for the next change of CLK)
        bne +
        jsr wf_bgcall
+
        .endif
        inc up_tmp
        bne -
        inc up_tmp + 1
        bne -
        lda bc_sum
        jsr bc_byte
        lda #$3f
        sta CIA2_DDRA
        rts
bc_hold sta CIA2_DDRA
        ldy #75
        jmp dlyhk
bc_byte sta bc_val
        ldy #8
-       lsr bc_val
        lda bc_clk              ; (CLK as it is, DATA released)
        bcc +
        and #$df                ; a 1: DATA asserted
+       sta CIA2_DDRA           ; DATA first
        nop
        nop
        nop
        eor #$10
        sta CIA2_DDRA           ; then CLK changes
        ora #$20
        sta bc_clk
        dey
        bne -
        ldx #12                 ; (the receiver stores the byte)
-       dex
        bne -
        rts
bc_val  .byte 0
bc_sum  .byte 0
bc_clk  .byte 0
        .endif

        .if WFF_INSTALL
; the core image per drive type (WF_NONE, WF_1541, WF_1570, WF_1571, WF_1581): pieces of 32
; bytes (0: no core yet), drive page it goes to, drive page of its init (M-E), where it is here,
; nominal speed (x16)
ci_pieces .byte 0, (img1541_end - img1541) / 32, (img1571_end - img1571) / 32
          .byte (img1571_end - img1571) / 32, (img1581_end - img1581) / 32, (boot81_end - boot81) / 32
ci_load   .byte 0, $04, $04, $04, $09, $03
ci_exec   .byte 0, $04, $04, $04, $0c, $03
ci_img_lo .byte 0, <img1541, <img1571, <img1571, <img1581, <boot81
ci_img_hi .byte 0, >img1541, >img1571, >img1571, >img1581, >boot81
ci_speed  .byte 0, 16, 32, 32, 32
        .endif

di_off  .byte 0

; up_write: up_n pieces of 32 bytes from up_src to the drive's up_dst, with "M-W". Out: A and
; Z from the KERNAL STATUS.
up_write
-       jsr up_listen
        lda #$4d                ; "M-W"
        jsr CIOUT
        lda #$2d
        jsr CIOUT
        lda #$57
        jsr CIOUT
        lda up_dst
        jsr CIOUT
        lda up_dst + 1
        jsr CIOUT
        lda #32
        jsr CIOUT
        ldy #0
-       lda (up_src),y
        jsr CIOUT
        iny
        cpy #32
        bne -
        jsr UNLSN
        lda STATUS
        bne uw_out              ; no drive
        clc
        lda up_src
        adc #32
        sta up_src
        bcc +
        inc up_src + 1
+       clc
        lda up_dst
        adc #32
        sta up_dst
        bcc +
        inc up_dst + 1
+       dec up_n
        bne --
        lda STATUS
uw_out  rts

; up_exec: "M-E" at A (low), X (high)
up_exec sta up_tmp
        stx up_tmp + 1
        jsr up_listen
        lda #$4d                ; "M-E"
        jsr CIOUT
        lda #$2d
        jsr CIOUT
        lda #$45
        jsr CIOUT
        lda up_tmp
        jsr CIOUT
        lda up_tmp + 1
        jsr CIOUT
        jmp UNLSN

up_listen
        lda #0
        sta STATUS
        lda up_dev
        jsr LISTEN
        lda #$6f                ; secondary address 15, the command channel
        jmp SECOND

; delay of Y milliseconds (about 985 cycles each, more with interrupts)
; dlyhk: Y milliseconds or more, the part's own work (wf_bghook, feature 'hook') before each
        .if WFF_HOOK
dlyhk   sty dh_n
-       jsr wf_bgcall
        ldy #1
        jsr delayms
        dec dh_n
        bne -
        rts
dh_n    .byte 0
        .else
dlyhk   = delayms
        .endif

delayms ldx #196
-       dex
        bne -
        dey
        bne delayms
        rts

up_dev  .byte 0
up_n    .byte 0
up_tmp  .word 0

; the node cores (src/drive/core1541.s from $0400, built for the 1541 and for the 1571;
; core1581.s from $0900)
        .if WFF_INSTALL
        .if WFF_FAMILY
img1541 .binary CORE1541BIN
img1541_end
        .cerror (img1541_end - img1541) != $0400, "1541 core image is not 1 KB"
img1571 .binary CORE1571BIN
img1571_end
        .cerror (img1571_end - img1571) != $0400, "1571 core image is not 1 KB"
        .else
img1541                         ; (none: these drives are switched off, as a foreign one)
img1541_end
img1571
img1571_end
        .endif
img1581 .binary CORE1581BIN
img1581_end
        .cerror (img1581_end - img1581) % 32 != 0, "1581 core image is not in pieces of 32 bytes"
        .if WFF_BOOT81
boot81  .binary BOOT81BIN       ; (src/drive/boot81.s)
        .else
boot81
        .endif
boot81_end
        .endif
wf_setup_end
