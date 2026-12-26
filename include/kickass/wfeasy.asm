// wfeasy.asm - the short form of a Wulf64 program for KickAssembler (docs/short-form.md): macros
// over the calls of wulf64.asm, with the usual settings filled in.
//
//              #import "wfeasy.asm"
//              BasicUpstart2(start)
//      start:  wulf_start()                    // find the drives, start them, send the kernel
//              wulf_columns($0400, 40, 25)     // a frame: 40 columns of 25 bytes, into the screen
//      loop:   wulf_frame()                    // the drives compute the next frame
//              wulf_wait()                     // its results are in C64 memory
//              jmp loop
//
//      .macro wulf_kernel(wfn_emit) {          // the drive side
//      k_unit: ...                             // A = the unit: compute its bytes in order, each
//              jsr wfn_emit                    // into A and out with wfn_emit (it keeps X and Y)
//              rts
//      k_begin:                                // once a frame, before its units: what they share
//              rts
//      k_init:                                 // once, at the start: tables
//              rts
//      }
//              #import "wfend.asm"             // the last line of the program
//
//      java -jar KickAss.jar hello.asm -libdir include/kickass -libdir prebuilt
//
// wfend.asm puts the kernel into the program once for each drive family. Its zero page is WFK_ZP ..
// wulf_unit - 1; the rules and the wfn_* variables: docs/kernels.md.
//
// A ready-made drive program in place of your own (docs/ready-made.md): #define WULF_READY and
// .const wulf_ready = "points3d", without a wulf_kernel; wfready.asm has its macros.
//
// The framework's two parts come from the release's prebuilt folder: at $5000 and $6000, up to
// $951a with the working buffers. For parts built for other addresses (tools/build.py): #define
// WF_PARTS and .const WF_RESIDENT and WF_SETUP first.
//
// When a call fails, the macros jump to wulf_fail. wfend.asm has it: it stops the cluster, says
// what is wrong and returns to BASIC. For a wulf_fail of your own (the error code in A): #define
// WULF_FAIL first.
//
// wulf_number   word: the frame being computed, or the last one complete (0, 1, 2 ...)
// wulf_param    the parameter bytes that go to the drives with the next frame (wfn_param there)

#importonce
#if !WF_PARTS
.const WF_RESIDENT = $6000
.const WF_SETUP = $5000
#endif
#import "wulf64.asm"
#import "wfkernel41.asm"

.const wulf_unit = WFK_ZPEND - 2        // on the drive: the unit being computed (k_unit gets it
.const wulf_left = WFK_ZPEND - 1        // in A too), and the units left in this run

// the drives found, started and given the kernel
.macro wulf_start() {
        jsr wf_detect
        jsr wf_install
        bcs failed
        lda #WF_D8_ALONE
        jsr wf_wake
        ldx #<wulf_kernels
        ldy #>wulf_kernels
        jsr wf_kernel
        bcc done
failed: jmp wulf_fail
done:
}

// what a frame is, and where its bytes go. Each can be called again between two frames. Three
// settings for them, changed with .eval before the call, .eval wulf_params = 3 for example:
.var wulf_params = 0            // parameter bytes that go to the drives with each frame (0 to 16)
.var wulf_stride = 40           // wulf_columns: the bytes from one row to the next
.var wulf_assign = WF_RANGES    // WF_INTERLEAVED deals the units out in turn, for units that take
                                // very different times

// columns on the screen: byte r of unit u goes to to + u + r * wulf_stride
.macro wulf_columns(to, columns, rows) {
        .errorif rows < 1 || rows > WF_COLMAX, "wulf_columns: 1 to 64 rows, this has " + rows
        wulf_job(to, columns, rows, WF_COLUMNS)
}

// units one after the other: byte r of unit u goes to to + u * bytes + r. The fastest
.macro wulf_linear(to, units, bytes) {
        wulf_job(to, units, bytes, WF_LINEAR)
}

// units anywhere: table has an address (a word) for each unit
.macro wulf_table(table, units, bytes) {
        wulf_job(table, units, bytes, WF_TABLE)
}

.macro wulf_job(to, units, bytes, layout) {
        .errorif units < 1 || units > 255, "a frame has 1 to 255 units, this one has " + units
        .errorif bytes < 1 || bytes > 255, "a unit has 1 to 255 bytes, this one has " + bytes
        .errorif wulf_params > 16, "at most 16 parameter bytes, not " + wulf_params
        ldx #<job
        ldy #>job
        jsr wf_job
        bcc done
        jmp wulf_fail
job:    .byte units, bytes, wulf_params, WF_LOCKSTEP, layout // docs/jobs.md, the descriptor
        .word to
        .byte wulf_stride, 0, wulf_assign, 0, 0, 0
        .word 0
done:
}

// the next frame: its number goes up by one, the drives get it with wulf_param and compute
.macro wulf_frame() {
        inc wulf_number
        bne go
        inc wulf_number + 1
go:     ldx #<wulf_number
        ldy #>wulf_number
        jsr wf_frame
        bcc done
        jmp wulf_fail
done:
}

// until the frame is complete
.macro wulf_wait() {
        jsr wf_wait
}
// the same, with work: a routine of the program (music, input, sprites), called again and again
// meanwhile
.macro wulf_work(work) {
more:   jsr work
        jsr wf_service
        bcc more
}

// the next frames go to another place: two screens, for example
.macro wulf_dest(to) {
        ldx #<to
        ldy #>to
        jsr wf_dest
        bcc done
        jmp wulf_fail
done:
}

// bytes from C64 memory to the same place on every drive, between two frames: tables for the
// kernel, an object, a texture. place41, place81: the address on the 1541 family and on the 1581
.macro wulf_send(from, bytes, place41, place81) {
        ldx #<state
        ldy #>state
        jsr wf_state
        bcs failed
        ldx #<data
        ldy #>data
        jsr wf_data
        bcc done
failed: jmp wulf_fail
state:  .word place41, place81, bytes   // docs/planning.md, versioned state: one version
        .byte 1
data:   .byte 0
        .word 0, from, bytes
        .byte $ff
done:
}

// the drives back to their DOS, the bus back to the KERNAL
.macro wulf_stop() {
        jsr wf_uninstall
}
