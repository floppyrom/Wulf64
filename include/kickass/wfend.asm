// wfend.asm - the end of a KickAssembler program in the short form (wfeasy.asm), imported after its
// last line: the frame's number and parameters, wulf_fail, the kernel's two builds and the
// framework's two parts.

#importonce

#if !WULF_READY
// a kernel for one drive family: its load address, the header, the loop over a run's units, then
// the program's wulf_kernel
.macro wulf_drive(first, end, emit) {
        .word first
        .pseudopc first {
        jmp kernel.k_init
        jmp k_frame
        jmp kernel.k_begin
k_frame:
        lda wfn_first
        sta wulf_unit
        lda wfn_count
        sta wulf_left
next:   lda wulf_unit
        jsr kernel.k_unit
        inc wulf_unit
        dec wulf_left
        bne next
        rts
kernel: wulf_kernel(emit)
        .errorif * > end, "the kernel is too long for the drive by " + (* - end) + " bytes"
        }
}
#endif

wulf_number:
        .word $ffff                     // the first wulf_frame makes it 0
wulf_param:
        .fill 16, 0

#if !WULF_FAIL
// A = the error code of a call: stops the cluster, says what is wrong, back to BASIC
wulf_fail: {
        pha
        jsr wf_uninstall                // (without a cluster it returns at once)
        jsr $ff81                       // the KERNAL's screen
        pla
        ldx #texts_lo - codes - 1
find:   cmp codes,x
        beq found
        dex
        bne find                        // X = 0: any other error
        ora #$30
        sta number
found:  lda texts_lo,x
        sta print + 1
        lda texts_hi,x
        sta print + 2
        ldx #0
print:  lda $ffff,x
        beq done
        jsr $ffd2
        inx
        bne print
done:   rts

codes:  .byte 0, WF_ERR_NODRIVE, WF_ERR_UPLOAD, WF_ERR_STATE, WF_ERR_JOB
texts_lo:
        .byte <any, <nodrive, <upload, <state, <job
texts_hi:
        .byte >any, >nodrive, >upload, >state, >job
        .encoding "petscii_upper"
any:    .text "A WULF64 CALL FAILED: ERROR "
number: .byte $30, 13, 0
nodrive:
        .text "SWITCH ON A 1541, 1570, 1571 OR 1581."
        .byte 13, 0
upload: .text "A DRIVE DOES NOT ANSWER. SWITCH THEM ALLOFF AND ON AND TRY AGAIN."
        .byte 13, 0
state:  .text "WULF64: A CALL CAME AT THE WRONG TIME."
        .byte 13
        .text "IS THE LAST FRAME COMPLETE?"
        .byte 13, 0
job:    .text "WULF64: THE JOB DOES NOT FIT THESE"
        .byte 13
        .text "DRIVES. SEE DOCS/JOBS.MD, LIMITS."
        .byte 13, 0
        .encoding "screencode_mixed"    // (KickAssembler's default)
}
#endif

// the kernel set: a build for each drive family. The 1541's runs on the 1570 and 1571 too
wulf_kernels:
        .byte 2
        .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        .word wulf_k41, wulf_k41_end - wulf_k41
        .byte 1 << WF_1581
        .word wulf_k81, wulf_k81_end - wulf_k81
#if WULF_READY
wulf_k41:
        .import binary wulf_ready + "1541.bin"
wulf_k41_end:
wulf_k81:
        .import binary wulf_ready + "1581.bin"
wulf_k81_end:
#else
wulf_k41:
        wulf_drive($0400, $06c0, $0700) // (wfkernel41.asm, wfkernel81.asm: WFK_START, WFK_END
wulf_k41_end:                           // and wfn_emit)
wulf_k81:
        wulf_drive($0c00, $2000, $0900)
wulf_k81_end:
#endif
        .errorif * > WF_SETUP, "the program is too long by " + (* - WF_SETUP) + " bytes"

        * = WF_SETUP "Wulf64, setup part (free again once wulf_start is over)"
        .import c64 "wfsetup-c64.prg"
        .errorif * > WF_RESIDENT, "the setup part runs into the resident part"
        * = WF_RESIDENT "Wulf64, resident part"
        .import c64 "wulf64-c64.prg"
