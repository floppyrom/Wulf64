; wulf64.inc - Wulf64 C64 API for 64tass. Set WF_RESIDENT and WF_SETUP to the
; addresses the two parts were built at (tools/build.py), then include this file. Calls and
; conventions: docs/c64-api.md.

        .include "wfdefs.inc"

; resident part (wulf64-c64.prg)
wf_wake      = WF_RESIDENT + 0   ; A = drive 8 switch (reserved). Picks the gather timing. Out: A =
                                 ; nodes
wf_park      = WF_RESIDENT + 3   ; (feature park) X/Y = drive 8's program or Y = 0: ends a part,
                                 ; 1581s wait parked
wf_join8     = WF_RESIDENT + 6   ; reserved: C = 1, WF_ERR_STATE
wf_leave8    = WF_RESIDENT + 9   ; reserved: C = 1, WF_ERR_STATE
wf_kernel    = WF_RESIDENT + 12  ; X/Y = kernel set: uploads it, runs k_init on every node
wf_job       = WF_RESIDENT + 15  ; X/Y = job descriptor (docs/jobs.md). C = 1 on WF_ERR_JOB,
                                 ; WF_ERR_NODRIVE or WF_ERR_STATE. An active frame or pending stream
                                 ; keeps its job.
wf_frame     = WF_RESIDENT + 18  ; X/Y = frame block (frame number word, parameters): starts a frame
wf_service   = WF_RESIDENT + 21  ; receives what is ready; C = 1 once the frame is complete
wf_wait      = WF_RESIDENT + 24  ; wf_service until the frame is complete
wf_store_init = WF_RESIDENT + 27 ; reserved: C = 1, WF_ERR_STATE
wf_store_get = WF_RESIDENT + 30  ; reserved: C = 1, WF_ERR_STATE
wf_stats     = WF_RESIDENT + 33 ; (feature 'stats') X/Y = the last complete frame's timing record
wf_uninstall = WF_RESIDENT + 36  ; every node back to its DOS, the bus back to the KERNAL
wf_nnodes    = WF_RESIDENT + 39  ; nodes, in unit order
wf_ndev      = WF_RESIDENT + 40  ; 4 bytes: their device numbers
wf_ntype     = WF_RESIDENT + 44  ; 4 bytes: their drive types
wf_nspeed    = WF_RESIDENT + 48  ; 4 bytes: their speeds relative to a 1541, x16
wf_ntime     = WF_RESIDENT + 52  ; 4 words: kernel time of the last frame (measured jobs), units
                                 ; of 256 drive cycles
wf_nunits    = WF_RESIDENT + 60  ; 4 bytes: units per frame
wf_resplits  = WF_RESIDENT + 64  ; measured jobs: how often the job was resplit
wf_rxlimit   = WF_RESIDENT + 65  ; max bytes per wf_service call; 0 = ready pass (default)
wf_nrole     = WF_RESIDENT + 66  ; 4 bytes: their roles (0-7) for wf_kernel role masks; 0 = renderer
wf_peer      = WF_RESIDENT + 70  ; a peer window (1581 nodes with the peer library)
wf_peer_wait = WF_RESIDENT + 73  ; until it is over
wf_bcast     = WF_RESIDENT + 76  ; bytes to 1581 nodes, 2 bits per ATN edge. Zero length returns
                                 ; WF_ERR_DATA
wf_state     = WF_RESIDENT + 79  ; declares the nodes' state slots
wf_data      = WF_RESIDENT + 82  ; bytes into a version's slot. Empty or out-of-slot writes return
                                 ; WF_ERR_DATA
wf_slot      = WF_RESIDENT + 85  ; a version's slot address on a drive type
wf_budget    = WF_RESIDENT + 88  ; the C64 cycles per frame the main program gets: measure or set
wf_plan      = WF_RESIDENT + 91  ; picks a placement, sets the roles
wf_cbudget   = WF_RESIDENT + 94  ; word: the budget
wf_place     = WF_RESIDENT + 96  ; the placement wf_plan took
wf_pest      = WF_RESIDENT + 97  ; 4 words: its estimates, units of 256 C64 cycles per picture
wf_dest      = WF_RESIDENT + 105 ; set the destination between frames. WF_ERR_NODRIVE without nodes
wf_job2      = WF_RESIDENT + 108 ; a second free mode job for the same frames (feature free).
                                 ; During a frame both job calls return WF_ERR_STATE and preserve
                                 ; both jobs.
wf_jdone     = WF_RESIDENT + 111 ; two-job frames: bit j set once job j's results are all in
wf_dest2     = WF_RESIDENT + 112 ; second destination between frames (free). WF_ERR_NODRIVE without
                                 ; nodes
wf_poll      = WF_RESIDENT + 115 ; wf_service from an interrupt handler (interrupts enabled)
wf_pollcen   = WF_RESIDENT + 118 ; wf_poll: polls skipped after a census that finds no node ready

; Requires the stream build feature. Prime with wf_frame before gathering.
wf_stream_next = WF_RESIDENT + 119 ; X/Y next frame block; zero drains the pending frame

wf_timing    = WF_RESIDENT + 122 ; gather timing WF_T_*, set before wf_wake (0: WF_T_AUTO)
wf_bus81     = WF_RESIDENT + 123 ; wf_install: $80 if every drive found on the bus is a 1581, $40 if
                                 ; every one is a 1570, 1571 or 1581; $20 on an NTSC C64
wf_blkmax    = WF_RESIDENT + 126 ; the largest block in bytes, whole units, at least one (wf_job;
                                 ; default 255): smaller blocks let a gather fit around interrupts,
                                 ; at the price of more passes once a node has more blocks than
                                 ; queue pages
wf_gwin      = WF_RESIDENT + 127 ; 4 words: wf_gwait's two windows, first and last raster line
                                 ; a block may start at (first > last: none; default 0-311, none)
wf_gtimer    = WF_RESIDENT + 135 ; word: wf_gwait: CIA 1 timer A at least this (high byte; 0: off)
wf_gwait     = WF_RESIDENT + 137 ; a ready-made gate: lda #<wf_gwait, sta wf_gate, lda #>wf_gwait,
                                 ; sta wf_gate + 1 (interrupts on: the part's raster chain runs)
wf_xloop     = WF_RESIDENT + 140 ; word: WF_T_EOR, a part's own receive loop for every block (all
                                 ; of it), entered as the eor loop's (src/c64/xeor.s: A the first
                                 ; sample, edge 1 given, X and Y the ATN states), the destination's
                                 ; low byte - $37 in wf_xdest, the length the part's own; it ends as
                                 ; the eor loop (lda $dd00, sty $dd02, rts). 0: none (default)
wf_xdest     = WF_RESIDENT + 142 ; wf_xloop: the block's destination low byte - $37 (set by the
                                 ; resident)
wf_xlen      = WF_RESIDENT + 143 ; WF_JF_VARLEN (lockstep): wf_xloop gets the block's data bytes
                                 ; here (1-255; its first byte, the length, is already in place)
wf_bkey      = WF_RESIDENT + 144 ; not 0 (before wf_job): the part's 1581 kernels xor every block
                                 ; byte with wfn_bkey (include/wfkernel.inc); wf_job gives the nodes
                                 ; the eor gather's bus constant there when it can, else 0
wf_bkeyv     = WF_RESIDENT + 145 ; wf_job: that key (0: none); a part's own loop (wf_xloop) removes
                                 ; its bus constant xor this
wf_mtimer    = WF_RESIDENT + 146 ; the marker's CIA timer (wf_job; docs/background.md, the marker):
                                 ; 0 CIA 2 timer A (default), 1 CIA 2 timer B, 2 CIA 1 timer A, 3
                                 ; CIA 1 timer B
wf_xtype     = WF_RESIDENT + 147 ; wf_wake: the loop a cached plan's gather takes: WF_T_FAST,
                                 ; WF_T_NORMAL, WF_T_SAFE or WF_T_EOR (after the fallbacks)
wf_xkind     = WF_RESIDENT + 148 ; wf_xloop's kind: 0 (default) an eor loop, taken with WF_T_EOR;
                                 ; $80 a fast one, taken with WF_T_FAST (include/wfxloop.inc:
                                 ; xl_make sets it)
wf_xdeb      = WF_RESIDENT + 149 ; not 0: a lockstep frame's end needs DATA released for some 60
                                 ; cycles (the 2-bit in-frame exchange, XCHG_2BIT, releases it for
                                 ; up to 33)
wf_bghook    = WF_RESIDENT + 150 ; (feature 'hook') word: a part's own work while the nodes are set
                                 ; up (a screen kept going): wf_install, wf_kernel's broadcast and
                                 ; xl_make (XL_HOOK) call it some 25 ms apart at most. It may change
                                 ; A, X and Y; it must leave the bus, the framework's zero page and
                                 ; XL_ZP alone. Default: an rts
wf_bgcall    = WF_RESIDENT + 152 ; jsr: calls wf_bghook
wf_wait_for  = WF_RESIDENT + 155 ; feature 'timeout' only. X/Y = service call budget (low/high)
                                 ; C = 0 complete, C = 1 and A = WF_ERR_TIMEOUT still active
wf_gate      = WF_RESIDENT + 124 ; word: a routine wf_service calls before each block of a lockstep
                                 ; gather (A = the block's length), interrupts on; it returns when
                                 ; the block may start (default: at once)

; setup part (wfsetup-c64.prg), used before Krill's install and then discarded
wf_detect    = WF_SETUP + 0      ; scans devices 8-11, fills wf_devices. Out: A = devices that
                                 ; answered
wf_reu       = WF_SETUP + 3      ; reserved: X = Y = 0 (no REU)
wf_install   = WF_SETUP + 6      ; a node core on every drive switched on. Out: A = nodes; C = 1:
                                 ; error
wf_calibrate = WF_SETUP + 9      ; reserved: returns at once
wf_devices   = WF_SETUP + 12     ; 4 entries: device, type, flags (bit 0 on), speed

; wf_adopt: after wf_detect, before wf_install: if the part before parked its nodes (wf_park; it
; says so with WF_PARKMARK at WF_PARKFLAG), devices 9-11 go into wf_devices as parked 1581s, which
; wf_detect cannot see; with WF_PARKMARK8 device 8 too; with WF_PARKMARK1 device 8 alone. The
; flag is cleared. The setup part must be built with WFF_BOOT81 = 1 (it sends parked drives the
; core).
WF_PARKFLAG  = $033b            ; (free below the tape buffer; parts clear their results in it)
WF_PARKMARK  = $a5
WF_PARKMARK8 = $a6              ; drive 8 parked too (the framework's loader, src/c64/ldr.s ld_park)
WF_PARKMARK1 = $a7              ; drive 8 alone parked (the loader started from the DOS)
wf_adopt .macro
        ldx #4                  ; X: the first entry, Y: 4 a parked drive
        ldy #12
        lda WF_PARKFLAG
        cmp #WF_PARKMARK8
        bne +
        ldx #0                  ; (drive 8 parked too)
        ldy #16
        bne _dev
+       cmp #WF_PARKMARK1
        bne +
        ldx #0                  ; (drive 8 alone: the others in their DOS, wf_detect found them)
        ldy #4
        bne _dev
+       cmp #WF_PARKMARK
        bne _no
_dev    txa
        lsr
        lsr
        ora #8
        sta wf_devices + 0,x
        lda #WF_1581
        sta wf_devices + 1,x
        lda #WF_F_ON | WF_F_PARKED
        sta wf_devices + 2,x
        lda #32                 ; (a 1581's speed, x16)
        sta wf_devices + 3,x
        inx
        inx
        inx
        inx
        dey
        dey
        dey
        dey
        bne _dev
_no     lda #0
        sta WF_PARKFLAG
        .endm
