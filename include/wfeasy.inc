; wfeasy.inc - the short form of a Wulf64 program for 64tass (docs/short-form.md): macros over the
; calls of wulf64.inc, with the usual settings filled in. They add no cycles to a frame's transfer,
; and every wf_* call works beside them.
;
;               .include "wfeasy.inc"
;               #wulf_basic start
;       start   #wulf_start                     ; find the drives, start them, send the kernel
;               #wulf_columns $0400, 40, 25     ; a frame: 40 columns of 25 bytes, into the screen
;       loop    #wulf_frame                     ; the drives compute the next frame
;               #wulf_wait                      ; its results are in C64 memory
;               jmp loop
;               .include "wfend.inc"            ; the last line of the program
;
; tools/easy.py builds the program and its kernel (wfkeasy.inc). When a call fails, the macros jump
; to wulf_error, which stops the cluster, says what is wrong and returns to BASIC. A program that
; defines wulf_fail goes there instead, with the error code (WF_ERR_*) in A.
;
; wulf_number   word: the frame being computed, or the last one complete (0, 1, 2 ...)
; wulf_param    the parameter bytes that go to the drives with the next frame (wfn_param there)

        .include "wulf64.inc"

        .weak
WF_FEATURES = "cols"            ; the features the framework was built with (tools/easy.py)
wulf_fail = wulf_error          ; where the macros go when a call fails (wfend.inc)
        .endweak

; a BASIC line that starts the program: 2026 SYS start
wulf_basic .macro start
        * = $0801
        .word _end, 2026
        .null $9e, format("%d", \start)
_end    .word 0
        .endm

; the drives found, started and given the kernel
wulf_start .macro
        jsr wf_detect
        jsr wf_install
        bcs _fail
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<wulf_kernels
        ldy #>wulf_kernels
        jsr wf_kernel
        bcc _done
_fail   jmp wulf_fail
_done
        .endm

; what a frame is, and where its bytes go. Each can be called again between two frames. assign:
; WF_INTERLEAVED deals the units out in turn, for units that take very different times.
;
; columns on the screen: byte r of unit u goes to to + u + r * stride
wulf_columns .macro to, columns, rows, params=0, stride=40, assign=WF_RANGES
        .cerror !("cols" in WF_FEATURES), "wulf_columns needs the feature cols (--features cols)"
        .cerror (\rows) < 1 || (\rows) > WF_COLMAX, "wulf_columns: 1 to 64 rows, this has ", \rows
        #wulf_job \to, \columns, \rows, \params, WF_COLUMNS, \stride, \assign
        .endm

; units one after the other: byte r of unit u goes to to + u * bytes + r. The fastest
wulf_linear .macro to, units, bytes, params=0, assign=WF_RANGES
        #wulf_job \to, \units, \bytes, \params, WF_LINEAR, 0, \assign
        .endm

; units anywhere: table has an address (a word) for each unit
wulf_table .macro table, units, bytes, params=0, assign=WF_RANGES
        #wulf_job \table, \units, \bytes, \params, WF_TABLE, 0, \assign
        .endm

wulf_job .macro to, units, bytes, params, layout, stride, assign
        .cerror (\units) < 1 || (\units) > 255, "a frame has 1 to 255 units, this one has ", \units
        .cerror (\bytes) < 1 || (\bytes) > 255, "a unit has 1 to 255 bytes, this one has ", \bytes
        .cerror (\params) > WFP_MAXPARAM, "at most 16 parameter bytes, not ", \params
        ldx #<_job
        ldy #>_job
        jsr wf_job
        bcc _done
        jmp wulf_fail
_job    .byte \units, \bytes, \params, WF_LOCKSTEP, \layout     ; docs/jobs.md, the descriptor
        .word \to
        .byte \stride, 0, \assign, 0, 0, 0
        .word 0
_done
        .endm

; the next frame: its number goes up by one, the drives get it with wulf_param and compute
wulf_frame .macro
        inc wulf_number
        bne _go
        inc wulf_number + 1
_go     ldx #<wulf_number
        ldy #>wulf_number
        jsr wf_frame
        bcc _done
        jmp wulf_fail
_done
        .endm

; until the frame is complete
wulf_wait .macro
        jsr wf_wait
        .endm

; the same, with work: a routine of the program (music, input, sprites), called again and again
; meanwhile
wulf_work .macro work
_more   jsr \work
        jsr wf_service
        bcc _more
        .endm

; the next frames go to another place: two screens, for example
wulf_dest .macro to
        ldx #<(\to)
        ldy #>(\to)
        jsr wf_dest
        bcc _done
        jmp wulf_fail
_done
        .endm

; bytes from C64 memory to the same place on every drive, between two frames: tables for the kernel,
; an object, a texture. place41, place81: the address on the 1541 family and on the 1581
wulf_send .macro from, bytes, place41, place81
        ldx #<_state
        ldy #>_state
        jsr wf_state
        bcs _fail
        ldx #<_data
        ldy #>_data
        jsr wf_data
        bcc _done
_fail   jmp wulf_fail
_state  .word \place41, \place81, \bytes      ; docs/planning.md, versioned state: one version
        .byte 1
_data   .byte 0
        .word 0, \from, \bytes
        .byte $ff
_done
        .endm

; the drives back to their DOS, the bus back to the KERNAL
wulf_stop .macro
        jsr wf_uninstall
        .endm
