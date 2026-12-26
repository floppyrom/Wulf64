; main.s - @NAME@, the C64 side, in Wulf64's short form (docs/short-form.md there): finds the drives,
; starts them, then asks for one frame after the other and lets the results land in the screen. A
; key ends it. Built by build.py.

        .include "wfeasy.inc"

SCREEN  = $0400
GETIN   = $ffe4                 ; KERNAL: a key (0: none)

        #wulf_basic start
start   #wulf_start                     ; find the drives, start them, send the kernel
        #wulf_columns SCREEN, 40, 25    ; a frame: 40 columns of 25 rows, into the screen
loop    #wulf_frame                     ; the drives compute the next frame
        #wulf_work mine                 ; its results arrive while your own code runs
shown   jsr GETIN                       ; the frame is on the screen (run.py stops here)
        beq loop
        #wulf_stop                      ; the drives back to their DOS
        jmp $ff81                       ; the usual screen, then back to BASIC

; mine: called again and again while the drives compute. Your own work goes here: music, sprites,
; input ... A short piece each time, so that the results do not have to wait
mine    rts

        .include "wfend.inc"
