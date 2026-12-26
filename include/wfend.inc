; wfend.inc - the end of a program in the short form (wfeasy.inc), included after its last line: the
; frame's number and parameters, wulf_error, the kernel's builds and the framework's two parts.
; tools/easy.py gives the files' names and addresses.

wulf_number .word $ffff         ; the first wulf_frame makes it 0
wulf_param .fill WFP_MAXPARAM, 0

; A = the error code of a call: stops the cluster, says what is wrong, back to BASIC. (A .proc: not
; in the program when nothing uses it)
wulf_error .proc
        pha
        jsr wf_uninstall        ; (without a cluster it returns at once)
        jsr $ff81               ; the KERNAL's screen
        pla
        ldx #size(codes) - 1
find    cmp codes,x
        beq found
        dex
        bne find                ; X = 0: any other error
        ora #'0'
        sta number
found   lda texts_lo,x
        sta print + 1
        lda texts_hi,x
        sta print + 2
        ldx #0
print   lda $ffff,x
        beq done
        jsr $ffd2
        inx
        bne print
done    rts

codes   .byte 0, WF_ERR_NODRIVE, WF_ERR_UPLOAD, WF_ERR_STATE, WF_ERR_JOB
texts   = (any, nodrive, upload, state, job)
texts_lo .byte <texts
texts_hi .byte >texts
        .enc "none"             ; PETSCII capitals
any     .text "A WULF64 CALL FAILED: ERROR "
number  .null "0", 13
nodrive .null "SWITCH ON A 1541, 1570, 1571 OR 1581.", 13
upload  .null "A DRIVE DOES NOT ANSWER. SWITCH THEM ALL", "OFF AND ON AND TRY AGAIN.", 13
state   .null "WULF64: A CALL CAME AT THE WRONG TIME.", 13, "IS THE LAST FRAME COMPLETE?", 13
job     .null "WULF64: THE JOB DOES NOT FIT THESE", 13, "DRIVES. SEE DOCS/JOBS.MD, LIMITS.", 13
        .pend

; the kernel set: a build for each drive family
wulf_kernels
        .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word wulf_k41, size(wulf_k41)
        .byte 1 << WF_1581
        .word wulf_k81, size(wulf_k81)
wulf_k41 .binary K41BIN
wulf_k81 .binary K81BIN

        .cerror * > WF_SETUP, "the program is too long by ", * - WF_SETUP, " bytes (see --setup)"
        * = WF_SETUP            ; (free again once wulf_start is over)
        .binary SETUPPRG, 2
        .cerror * > WF_RESIDENT, "the setup part runs into the resident part (see --setup)"
        * = WF_RESIDENT
        .binary RESPRG, 2
