; resident.s - Wulf64, the C64's resident part (wulf64-c64.prg): everything a program calls once
; the cluster runs, for clusters of 1541, 1570, 1571 and 1581 nodes. Built by tools/build.py at
; WF_RESIDENT with the optional features chosen there (WFF_* below). The calls are described in
; docs/c64-api.md (jobs: docs/jobs.md); include/wulf64.inc has their addresses.
;
; The file, in order:
;   the jump table and the public variables (WF_RESIDENT + 0 .. + 153; the offsets are the ABI)
;   wf_wake, wf_park, wf_uninstall                  starting and ending
;   wf_kernel                                       kernel sets, the 1581 broadcast, the big window
;   wf_peer, wf_peer_wait, wf_state, wf_data,       drive to drive and data for the nodes
;     wf_slot, wf_bcast
;   wf_budget, wf_plan                              the planner (WFF_PLAN)
;   wf_job                                          the split, the plan of blocks, the job upload
; free mode                                       WF_FREE jobs, wf_job2, the adapters (WFF_FREEJOBS)
;   wf_dest, wf_frame, wf_service, wf_poll          frames and the gather (rb_*: receiving blocks)
;   x_end and the command helpers
;   stream.inc (WFF_STREAM), xfer.s (the bus primitives), job code for the nodes, xeor.s (WFF_EOR)

        .cpu "6502i"            ; x_block uses lax and sax

        .include "../../include/wfdefs.inc"

        .weak
WFF_PLAN = 1                    ; the planner (wf_budget, wf_plan); tools/build.py features
WFF_STREAM = 0                  ; fixed runs on 1581 nodes, using the free wire helpers
WFF_DISK = 0                    ; disk streams (WF_DISK) on 1581 nodes, using the free wire helpers
WFF_DISKONLY = 0                ; 1 (feature diskonly): disk streams only, the code nothing else
                                ; reaches left out; the calls that are not there return C = 1 with
                                ; WF_ERR_JOB
WFF_DKPRIO = 0                  ; 1 (feature diskprio, with disk): a step serves the ready stream
                                ; with the most room in its ring, not the next in turn
WFF_DKXOR = 0                   ; 1 (feature diskxor, with disk): the disks' data is xored with the
                                ; bus constant already; the unrolled receiver has no eor
                                ; (WF_DK_RXLENX, 55 cycles a byte)
WFF_DKMAP = 0                   ; 1 (feature diskmap, with disk): WF_DK_TRACK may carry WF_DK_MAP,
                                ; which the node acts on (the package built with tools/build.py
                                ; --disk-map)
WFF_PARK = 0                    ; wf_park: 1 by drive type (feature 'park'), 2 for 1581s only, about
                                ; 180 bytes less (feature 'park81'): the nodes wait for the next
                                ; part
BOOT81BIN = ""
WFF_EOR = 0                     ; the WF_T_EOR gather (xeor.s); without it WF_T_EOR is WF_T_FAST
WFF_FREE = 1                    ; free mode's wire helpers, which streaming and disk streams use too
WFF_FREEJOBS = WFF_FREE && !WFF_DISKONLY ; free mode itself (feature free): WF_FREE jobs, wf_job2,
                                         ; the adapters,
                                ; the big 1581 kernels
WFF_COLS = 1                    ; the column layouts (WF_COLUMNS, WF_CHARCOL): their code and
                                ; buffers
WFF_HOOK = 0                    ; wf_bghook (feature 'hook': 11 bytes)
WFF_TIMEOUT = 0                 ; bounded frame waits and resumable sender acknowledgements
WFF_STATS = 0                   ; wf_stats (feature 'stats'): every frame timed with CIA 2's timers
WF_RESIDENT = $8000
BC_END_HOLD = 0                 ; test only: stretch final broadcast payload before idle
FRAME_SAFE_FORCE = 0            ; test only: SAFE frame block on 1581-only clusters
WF_ZP       = $f8               ; 8 bytes
        .endweak

x_atnhi = WF_ZP                 ; CLOCK_ATN_HI while the cluster runs
zptr    = WF_ZP + 1             ; 2 bytes
zptr2   = WF_ZP + 3             ; 2 bytes
zt0     = WF_ZP + 5
zt1     = WF_ZP + 6
zt2     = WF_ZP + 7
xecnt   = zt2                   ; rb_eor: rounds left (xfer.s)

VIC_CR1 = $d011                 ; bit 7: bit 8 of the raster line

FS_IDLE = 0                     ; frame states
FS_WAIT = 1                     ; a pass is computing: wait for DATA released
FS_GATHER = 2                   ; in a pass, between blocks
FS_STREAM = 4
FS_FREE = 3                     ; a free frame

BIGCOPY = $0700                 ; the free mode core's copier (src/drive/freecore81.s)
FREEORG = $0220                 ; free mode's entry on every drive type (WFP_CALL)
FP_81   = 0                     ; the free mode package's header: offsets of its images
FP_81S  = 2
FP_41   = 4
FP_R41  = 6
FP_R71  = 8
FP_BIG81 = 10
FQPAGES = 3                     ; its queue pages
FN_IDLE = 0                     ; free mode: a node without a run
FN_BUSY = 1                     ; computing a run
FN_READY = 2                    ; its results wait
FC_START = $40                  ; free mode headers (| device - 8)
FC_CACHED = $04
FC_READ = $80
FC_CENSUS = $c0
FC_EXIT = $c4
FNOPS   = 6                     ; nops per ATN phase of a free mode byte (1581 listeners)
FSN1    = 10                    ; SAFE bytes to the nodes: nops while ATN is released, asserted
FSN2    = 6
FRN1    = 8                     ; SAFE bytes from a node: nops while ATN is released

        * = WF_RESIDENT - 2
        .word WF_RESIDENT
        jmp wf_wake_            ; +0
        jmp wf_park_            ; +3
        jmp wf_join8_           ; +6
        jmp wf_leave8_          ; +9
        jmp wf_kernel_          ; +12
        jmp gd_job             ; +15
        jmp gd_frame           ; +18
        jmp wf_service_         ; +21
        jmp wf_wait_            ; +24
        jmp wf_store_init_      ; +27
        jmp wf_store_get_       ; +30
        jmp wf_stats_           ; +33
        jmp wf_uninstall_       ; +36
; the nodes, in unit order; wf_install fills them in
wf_nnodes .byte 0               ; +39
wf_ndev   .fill WFP_MAXNODES    ; +40 device numbers
wf_ntype  .fill WFP_MAXNODES    ; +44 drive types
wf_nspeed .fill WFP_MAXNODES    ; +48 speed relative to a 1541, x16
wf_ntime  .fill 2 * WFP_MAXNODES ; +52 kernel time of the last frame (measured jobs), per node a
                                ; word in units of 256 drive cycles
wf_nunits .fill WFP_MAXNODES    ; +60 units per frame
wf_resplits .byte 0             ; +64 measured jobs: how often the job was resplit
wf_rxlimit .byte 0              ; +65 max received bytes per service call; 0 = ready pass
wf_nrole  .fill WFP_MAXNODES, 0 ; +66 roles (0-7) for wf_kernel's role masks; 0 = renderer
        jmp wf_peer_            ; +70
        jmp wf_peer_wait_       ; +73
        jmp wf_bcast_           ; +76
        jmp wf_state_           ; +79
        jmp wf_data_            ; +82
        jmp wf_slot_            ; +85
        jmp wf_budget_          ; +88
        jmp wf_plan_            ; +91
wf_cbudget .word 0              ; +94 C64 cycles per frame for the main program (wf_budget)
wf_place  .byte 0               ; +96 the placement wf_plan took
wf_pest   .fill 2 * WF_MAXPLACE, 0 ; +97 wf_plan's estimates, units of 256 C64 cycles per picture
        jmp gd_dest            ; +105
        jmp gd_job2            ; +108
wf_jdone  .byte 0               ; +111 two-job frames: bit j set once job j's results are all in
        jmp gd_dest2           ; +112
        jmp wf_poll_            ; +115
wf_pollcen .byte 0              ; +118 wf_poll: after a census that finds no node ready, this many
                                ; polls return at once (0: a census at every poll)
        jmp gd_snext            ; +119
wf_timing .byte WF_T_AUTO       ; +122 gather timing, read by wf_wake
wf_bus81  .byte 0               ; +123 wf_install: $80 if every drive found is a 1581, $40 if every
                                ; one is a 1570, 1571 or 1581; $20 on an NTSC C64
        .cerror (<(wf_gate)) == $ff || (<(wf_xloop)) == $ff, "a jump vector (wf_gate, wf_xloop) on a page's last byte: JMP ($xxff). Move WF_RESIDENT"
wf_gate   .word gate_none       ; +124 lockstep gather: called before each block (A = its length)
wf_blkmax .byte 255             ; +126 the largest block in bytes (whole units, at least one),
                                ; wf_job
wf_gwin   .word 0, 311, 1, 0    ; +127 wf_gwait: two windows of raster lines a block may start in
wf_gtimer .word 0               ; +135 wf_gwait: CIA 1 timer A at least this (0: no check)
        jmp gwait               ; +137 wf_gwait, a gate for wf_gate
wf_xloop  .word 0               ; +140 WF_T_EOR: a part's own loop for a block's first run (0: none)
wf_xdest  .byte 0               ; +142 wf_xloop: the run's destination low byte - $37
wf_xlen   .byte 0               ; +143 wf_xloop with WF_JF_VARLEN: the block's data bytes (1-255)
wf_bkey   .byte 0               ; +144 not 0: the part's 1581 kernels xor every block byte with
                                ; wfn_bkey
wf_bkeyv  .byte 0               ; +145 wf_job: the key the nodes got (0: none; the eor gather leaves
                                ; out what it covers of the bus constant)
wf_mtimer .byte 0               ; +146 the marker's timer (wf_job): 0 CIA 2 A, 1 CIA 2 B, 2 CIA 1 A,
                                ; 3 CIA 1 B
wf_xtype  .byte WF_T_NORMAL     ; +147 wf_wake: the loop a cached plan's gather takes (WF_T_FAST,
                                ; WF_T_NORMAL, WF_T_SAFE or WF_T_EOR)
wf_xkind  .byte 0               ; +148 wf_xloop's kind: 0 an eor loop (WF_T_EOR), $80 a fast one
                                ; (WF_T_FAST, include/wfxloop.inc)
wf_xdeb   .byte 0               ; +149 not 0: a lockstep frame ends only when DATA stays released
                                ; for 9 timed reads (the 2-bit in-frame exchange; dsv_step fw_db)
        .if WFF_HOOK
        .cerror (<*) == $ff, "wf_bghook on a page's last byte: JMP ($xxff). Move WF_RESIDENT"
wf_bghook .word bg_none         ; +150 a part's own work while the nodes are set up: wf_install,
                                ; wf_kernel and xl_make call it some 25 ms apart at most
wf_bgcall_
        jmp (wf_bghook)         ; +152
        .elsif WFF_TIMEOUT
        .fill 5, 0              ; reserve the hook slots only when a later entry is needed
        .endif
        .if WFF_TIMEOUT
        jmp wf_wait_for_        ; +155
        .endif
        .if WFF_HOOK
bg_none rts
        .endif

; =================================================================================================
; wf_wake: the gather and command timing for the installed nodes (they are awake from wf_install
; on). In: A = drive 8 switch (reserved: every installed drive takes part).
; Out: A = nodes.
wf_wake_
        lda #0                  ; x81: every node a 1581 (FRAMEF and gather delay)
        ldx wf_nnodes
        beq dw_out
-       ldy wf_ntype - 1,x
        cpy #WF_1581
        bne dw_out
        dex
        bne -
        lda #$80
dw_out  sta x81
        lda #0
        sta x2mhz
        ldx wf_nnodes
        beq dw_done
-       lda wf_ntype - 1,x
        cmp #WF_1570
        bcc dw_done
        cmp #WF_1581 + 1
        bcs dw_done
        dex
        bne -
        lda #$80
        sta x2mhz
dw_done
        lda wf_timing           ; the gather timing (Spindle and BitFire choose theirs at install)
        bne +
        lda #WF_T_FAST          ; auto: fast if every drive on the bus is a 1570, 1571 or 1581
        bit wf_bus81
        bvs +
        lda #WF_T_NORMAL
+       cmp #WF_T_EOR           ; eor: on 1581 nodes only (1571 followers answer too late), else
                                ; fast
        bne +
        bit x81
        bmi +
        lda #WF_T_FAST
+       bit x2mhz
        bmi +
        cmp #WF_T_SAFE          ; with a 1541 node: safe, or normal for all the others; on an NTSC
                                ; C64 always
        beq dw_safe             ; safe (its cycles are 4% shorter, so the reads of the normal loop
                                ; come too
        lda wf_bus81            ; soon after their edges for a 1541's answer)
        and #$20
        cmp #$20                ; C = NTSC
        lda #WF_T_NORMAL
        adc #WF_T_SAFE - WF_T_NORMAL - 1
+       cmp #WF_T_SAFE
        bne +
dw_safe ldx #0                  ; safe: the 1541 family's command timing as well
        stx x2mhz
+       jsr x_timing
        lda wf_nnodes
        clc
        rts

; wf_park (WFF_PARK): a part's end that keeps the 1581s other than drive 8 for the next part.
; They get the boot receiver (src/drive/boot81.s) into the scratch page and wait in it,
; invisible on the bus, also to Krill's Loader; other followers and drive 8 (unless X/Y gives it
; a program: the framework's loader) reset into their DOS once ATN is released, as after
; wf_uninstall. The next part sets WF_F_PARKED for them before wf_install.
wf_park_
        .if WFF_PARK
        lda wf_nnodes           ; (no cluster: nothing to park)
        bne +
        clc
        rts
+       stx pk_dv               ; X/Y: device 8's program (Y = 0: its DOS)
        sty pk_dv + 1
        .if WFF_DISK            ; before ss_uninstall: its wf_wait needs a consumer for full rings
        jsr dk_uninstall
        .endif
        .if WFF_STREAM
        inc fbusy
        jsr ss_uninstall
        dec fbusy
        .elsif !WFF_DISKONLY
        jsr wf_wait_            ; a frame still running first (its nodes would take ATN's release
        .endif                  ; for a block's go edge and never reset)
        .if WFF_PARK == 1
        lda #0                  ; the followers by type: 1581s get the receiver, the others
        sta pk_m81              ; go back to their DOS (no boot receiver for them yet)
        sta pk_m41
        lda #WF_1581            ; (drive 8's type: pk_t8)
        sta pk_t8
        ldx wf_nnodes           ; (the installed nodes: device, type)
        dex
        bmi pk_scd
pk_scan lda wf_ndev,x
        sec
        sbc #8
        tay
        bne +
        lda wf_ntype,x
        sta pk_t8
        jmp pk_nx
+       lda #0                  ; A = 1 << (device - 8)
        sec
-       rol a
        dey
        bpl -
        ldy wf_ntype,x
        cpy #WF_1581
        bne +
        ora pk_m81
        sta pk_m81
        jmp pk_nx
+       ora pk_m41
        sta pk_m41
pk_nx   dex
        bpl pk_scan
pk_scd
        lda #0
        sta zcnt + 1
        lda #pk_end - pk_img
        sta zcnt
        lda pk_m81              ; 1581 followers: the receiver
        beq +
        ldx #<pk_img
        ldy #>pk_img
        jsr pk_up
+       lda #pk_dos41_end - pk_dos41
        sta zcnt
        lda pk_m41              ; the others: their DOS
        beq +
        ldx #<pk_dos41
        ldy #>pk_dos41
        jsr pk_up
+       lda pk_dv
        sta pk_d8
        lda pk_dv + 1
        sta pk_d8 + 1
        bne pk_prog
        lda #pk_dos41_end - pk_dos41    ; device 8: back to its DOS
        sta zcnt
        ldx #<pk_dos41
        ldy #>pk_dos41
        lda pk_t8
        cmp #WF_1581
        bne +
        lda #pk_dos_end - pk_dos
        sta zcnt
        ldx #<pk_dos
        ldy #>pk_dos
+       lda #1
        jsr pk_up
        jmp pk_call
        .else                   ; (WFF_PARK = 2: 1581s only, the receiver to devices 9-11)
        lda #pk_end - pk_img
        sta zcnt
        lda #0
        sta zcnt + 1
        lda #$0e                ; devices 9-11: the receiver
        ldx #<pk_img
        ldy #>pk_img
        jsr pk_up
        lda pk_dv
        sta pk_d8
        lda pk_dv + 1
        sta pk_d8 + 1
        bne pk_prog
        lda #pk_end - pk_img    ; (the reset code is shorter: the rest does no harm)
        sta zcnt
        lda #1                  ; device 8: back to its DOS
        ldx #<pk_dos
        ldy #>pk_dos
        jsr pk_up
        jmp pk_call
        .endif
pk_prog ldy #2                  ; device 8: a program for the scratch page instead (+0 its address,
        lda (pk_d8),y           ; +2 its length: src/drive/ldr81.s, the framework's loader)
        sta zcnt
        iny
        lda (pk_d8),y
        sta zcnt + 1
        ldy #0
        lda (pk_d8),y
        tax
        iny
        lda (pk_d8),y
        tay
        lda #1
        jsr pk_up
pk_call jsr x_ready
        lda #WFP_CALL
        jsr x_send
        lda #<WFP_SCRATCH
        jsr x_send
        lda #>WFP_SCRATCH
        jsr x_send
        jmp du_tail
pk_up   sta kmask
        stx zptr2
        sty zptr2 + 1
        jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask
        jsr x_send
        lda #<WFP_SCRATCH
        jsr x_send
        lda #>WFP_SCRATCH
        jsr x_send
        jsr sendlen
        jmp sendmem
pk_d8   = zptr                  ; (the descriptor's address while wf_park runs)
pk_dv   .word 0
pk_dos  .logical WFP_SCRATCH
-       bit $4001               ; (the DOS starts on an idle bus)
        bmi -
        lda #0
        sta $4001
        jmp ($fffc)
        .endlogical
pk_dos_end
        .if WFF_PARK == 1
pk_dos41 .logical WFP_SCRATCH   ; (the 1541 family's port)
-       bit $1800
        bmi -
        lda #0
        sta $1800
        jmp ($fffc)
        .endlogical
pk_dos41_end
pk_m81  .byte 0
pk_m41  .byte 0
pk_t8   .byte 0
        .endif
pk_img  .binary BOOT81BIN
pk_end
        .else
        clc
        rts
        .endif

wf_join8_
wf_leave8_
wf_store_init_
wf_store_get_
        .if !WFF_STATS
wf_stats_
        .endif
        lda #WF_ERR_STATE       ; reserved calls
        sec
        rts

; wf_uninstall: every node resets to its DOS, the C64 gives the bus back to the KERNAL. A frame
; still running is finished first, into the job's destination. Without nodes it returns at once.
wf_uninstall_
        lda wf_nnodes           ; (no cluster: nothing to give back)
        bne +
        clc
        rts
+
        .if WFF_DISK            ; before ss_uninstall: its wf_wait needs a consumer for full rings
        jsr dk_uninstall
        .endif
        .if WFF_STREAM
        inc fbusy
        jsr ss_uninstall
        dec fbusy
        .elsif !WFF_DISKONLY
        jsr wf_wait_            ; a frame still running first (its nodes would take ATN's release
        .endif                  ; for a block's go edge and never reset)
        jsr x_ready
        lda #WFP_EXIT
        jsr x_send
du_tail jsr x_end
        ldy #2                  ; the nodes have taken the whole byte
        jsr delayms
        lda #DDRA_KERNAL        ; ATN released: the nodes reset
        sta CIA2_DDRA
        lda #0
        sta wf_nnodes
        sta fstate
        sta jok
        sta x81
        sta x2mhz
        sta fbigk               ; (the nodes' DOS, then their lockstep cores after wf_install)
        sta xidle
        .if WFF_TIMEOUT && WFF_FREE
        sta w_pending           ; (a sender waited for in an abandoned frame: forgotten)
        .endif
        lda #WF_T_NORMAL        ; x_block as assembled
        jsr x_timing
        clc
        rts

; =================================================================================================
; wf_kernel: uploads a part's kernels and runs their k_init. In: X/Y = kernel set: +0 variants
; (bit 7 set: each record has a role mask; bit 6, WF_KS_BIG81: the 1581 free mode core first,
; +1 the free mode package, the records from +3), then per variant: drive type mask, address of the
; kernel binary (load address first), length, and with bit 7 a role mask (bit r: wf_nrole r). A
; variant goes to the nodes of a type in its type mask and a role in its role mask.
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
wf_kernel_
        jsr cl_idle             ; no nodes, or a frame still running: returns to the caller with the
                                ; error
        txa
        pha
        tya
        pha
        jsr f41fix              ; after free mode on the 1541 family: its core's own code back
        lda #0                  ; wf_xdeb: on if a variant sent has WF_KV_X2 (below)
        sta wf_xdeb
        pla
        tay
        pla
        tax
        stx zptr
        sty zptr + 1
        ldy #0
        lda (zptr),y
        and #$3f
        sta zt2                 ; variants left
        lda (zptr),y
        asl                     ; C = role masks
        lda #5
        adc #0
        sta krec                ; bytes per record
        iny
        sty zt1                 ; offset of the next variant
        jsr kbinit
        ldy #0
        lda (zptr),y
        and #WF_KS_BIG81
        beq +
        jsr dk_big              ; the free mode core first; the records follow its package
        bcc +
        rts
+
dk_var  lda zt2
        bne +
        jmp dk_init
+       lda #$ff                ; every role, unless the record has a role mask
        sta nmrole
        lda zt1
        tay
        clc
        adc krec
        sta knext
        lda krec
        cmp #6
        bcc +
        iny
        iny
        iny
        iny
        iny
        lda (zptr),y
        sta nmrole
+       ldy zt1
        lda (zptr),y            ; type mask
        jsr nodemask
        bne +
        lda knext               ; no node of these types and roles: skip the variant
        sta zt1
        dec zt2
        jmp dk_var
+       sta kmask
        ldy zt1                 ; WF_KV_X2: a 2-bit exchange kernel, so its frames need wf_xdeb
        lda (zptr),y
        bpl +
        sta wf_xdeb             ; ($80 or more: not 0)
+       lda kfast
        beq +
        jmp dk_fast
+       jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask               ; node mask
        jsr x_send
        ldy zt1
        iny
        lda (zptr),y
        sta zptr2
        iny
        lda (zptr),y
        sta zptr2 + 1
        iny
        lda (zptr),y            ; length - 2: the bytes after the load address
        sec
        sbc #2
        sta zcnt
        iny
        lda (zptr),y
        sbc #0
        sta zcnt + 1
        lda knext
        sta zt1
        ldy #0                  ; load address, then the length
        lda (zptr2),y
        jsr x_send
        iny
        lda (zptr2),y
        jsr x_send
        jsr sendlen
        clc
        lda zptr2
        adc #2
        sta zptr2
        bcc +
        inc zptr2 + 1
+       jsr sendmem
        dec zt2
        jmp dk_var
; a variant through the cores' broadcast receiver (1581 nodes only): about 93 cycles a byte
dk_fast ldy zt1
        iny
        lda (zptr),y            ; the binary: load address, then the bytes
        sta bcsrc
        iny
        lda (zptr),y
        sta bcsrc + 1
        iny
        lda (zptr),y            ; length - 2
        sec
        sbc #2
        sta zcnt
        iny
        lda (zptr),y
        sbc #0
        sta zcnt + 1
        lda knext
        sta zt1
        lda bcsrc
        sta zptr2
        lda bcsrc + 1
        sta zptr2 + 1
        ldy #0
        lda (zptr2),y           ; the load address: where the nodes store it
        pha
        iny
        lda (zptr2),y
        sta zptr2 + 1
        pla
        sta zptr2
        clc
        lda bcsrc
        adc #2
        sta bcsrc
        bcc +
        inc bcsrc + 1
+       lda #<WFP_BCAST81
        sta bclib
        lda #>WFP_BCAST81
        sta bclib + 1
        lda kmask
        sta bcmask
        jsr bc_send
        dec zt2
        jmp dk_var
dk_init jsr x_ready
        lda #WFP_INIT
        jsr x_send
        jsr x_end
        jsr x_signal
-       bit CIA2_PRA            ; every k_init done
        bpl -
        clc
        rts

; kbinit: kfast = 1 with 1581 nodes only: the variants go through the cores' broadcast receiver
        .weak
KUPFAST = 1                     ; 0: every variant as command bytes (for comparisons)
        .endweak
kbinit  lda #0
        sta kfast
        .if KUPFAST
        jsr all81
        bcc +
        inc kfast
+       .endif
        rts
kfast   .byte 0

; cl_idle: the calls that send the nodes a command between frames start with it. It comes back when
; there are nodes, no frame runs and no stream frame is pending (drain it with wf_stream_next
; first), X and Y kept. Else it leaves the call that called it: C = 1 and A = the error
cl_idle lda wf_nnodes
        beq ci_none
        lda fstate
        .if WFF_STREAM
        ora sactive
        .endif
        bne ci_busy
        rts
ci_none ldx #WF_ERR_NODRIVE
        .byte $2c               ; (bit abs: skips the next ldx)
ci_busy ldx #WF_ERR_STATE
        pla
        pla
        txa
        sec
        rts
ci_st   lda #WF_ERR_STATE
        sec
        rts
        .endif                  ; (!WFF_DISKONLY)
fbigk   .byte 0                 ; 1: the 1581 nodes run the free mode core (WF_KS_BIG81)

; all81: C = 1 if every node is a 1581. Uses Y
all81   ldy wf_nnodes
        beq a81_no
-       lda wf_ntype - 1,y
        cmp #WF_1581
        bne a81_no
        dey
        bne -
        sec
        rts
a81_no  clc
        rts

; UPLOAD's length zcnt: the low byte, then the pages counting a partial one
sendlen lda zcnt
        jsr x_send
        lda zcnt
        cmp #1                  ; C = 1 if the low byte is not 0
        lda zcnt + 1
        adc #0
        jmp x_send

; send zcnt bytes (1..65535) from (zptr2)
sendmem ldy #0
-       lda (zptr2),y
        jsr x_send
        inc zptr2
        bne +
        inc zptr2 + 1
+       lda zcnt
        bne +
        dec zcnt + 1
+       dec zcnt
        lda zcnt
        ora zcnt + 1
        bne -
        rts

zcnt    .word 0
krec    .byte 0
knext   .byte 0
kmask   .byte 0

; =================================================================================================
; wf_peer: opens a peer window between frames (every node idle): one node talks, the others
; listen, the C64 keeps every line released and is free until wf_peer_wait. In: X/Y = window: +0
; the peer library's address on the nodes (word), +2 the talker (node number, unit order), +3
; address on the nodes (word; page aligned), +5 bytes (0: 256).
PLREC   = 10                    ; wf_plan: bytes per placement record
JDLEN   = 17
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
wf_peer_
        jsr cl_idle             ; no nodes, or a frame still running: returns to the caller with the
                                ; error
        stx zptr
        sty zptr + 1
        jsr all81               ; (every node runs the library: 1581s only)
        bcc ci_st
        jsr x_ready
        lda #WFP_CALL
        jsr x_send
        ldy #0
        lda (zptr),y            ; the library
        jsr x_send
        iny
        lda (zptr),y
        jsr x_send
        iny
        lda (zptr),y            ; the talker's slot: device - 8
        tax
        lda wf_ndev,x
        sec
        sbc #8
        jsr x_send
        iny
-       lda (zptr),y            ; address, count
        jsr x_send
        iny
        cpy #6
        bne -
        ldx #20                 ; every node has the whole command
-       dex
        bne -
        lda #DDRA_KERNAL        ; every line released: the nodes talk
        sta CIA2_DDRA
        clc
        rts

; wf_peer_wait: until the window is over: CLK and DATA high for PQUIET reads in a row (inside a
; window both are high only for a few cycles at a time); then ATN asserted again for the next
; command.
PQUIET  = 24
wf_peer_wait_
        ldx #0
pw_poll lda CIA2_PRA
        and #$c0
        cmp #$c0
        bne pw_busy
        inx
        cpx #PQUIET
        bne pw_poll
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        clc
        rts
pw_busy ldx #0
        beq pw_poll

; =================================================================================================
; wf_state: declares the nodes' state area: SLOTS slots of SIZE bytes, version v in slot v mod
; SLOTS. In: X/Y = +0 its address on the 1541 family (word), +2 on the 1581 (word), +4 the slot
; size (word), +6 slots (1, 2 or 4). Out: C = 1, A = WF_ERR_DATA for another slot count.
wf_state_
        .if WFF_STREAM
        lda sactive
        beq +
        jmp wf_join8_           ; WF_ERR_STATE: drain with wf_stream_next first
+
        .endif
        stx zptr
        sty zptr + 1
        ldy #6
        lda (zptr),y
        cmp #1
        beq +
        cmp #2
        beq +
        cmp #4
        beq +
        lda #WF_ERR_DATA
        sec
        rts
+       sec
        sbc #1
        sta stmask
        dey
-       lda (zptr),y
        sta stb41,y
        dey
        bpl -
        clc
        rts

; wf_data: bytes into version A's slot on every node in a mask. In: X/Y = +0 version, +1 offset in
; the slot (word), +3 source in C64 memory (word), +5 length (word, 1-65535), +7 nodes (bit n:
; device 8 + n, $ff every node). Every node idle. Through the cores' broadcast receiver on a
; cluster of 1581s (about 93 C64 cycles per byte), else as command bytes (about 370). Out: C = 1,
; A = WF_ERR_DATA for zero length or if the bytes reach past the slot.
wf_data_
        jsr cl_idle             ; no nodes, or a frame still running: returns to the caller with the
                                ; error
        stx zptr
        sty zptr + 1
        ldy #5                  ; both send loops would count zero as 65536 bytes
        lda (zptr),y
        iny
        ora (zptr),y
        beq dd_err
        ldy #0
        lda (zptr),y
        jsr slotoff             ; stoff = the slot's offset in the area
        ldy #1                  ; end = offset + length, against the slot size
        lda (zptr),y
        ldy #5
        clc
        adc (zptr),y
        sta zt0
        ldy #2
        lda (zptr),y
        ldy #6
        adc (zptr),y
        bcs dd_err
        cmp stsz + 1            ; the high bytes, then the low ones
        bcc dd_ok
        bne dd_err
        lda stsz
        cmp zt0
        bcs dd_ok
dd_err  lda #WF_ERR_DATA
        sec
        rts
dd_ok   ldy #1                  ; stoff += offset
        clc
        lda (zptr),y
        adc stoff
        sta stoff
        iny
        lda (zptr),y
        adc stoff + 1
        sta stoff + 1
        ldy #7
        lda (zptr),y
        sta dmask
        jsr all81
        bcc dd_slow
        lda #<WFP_BCAST81       ; through the broadcast receiver
        sta bclib
        lda #>WFP_BCAST81
        sta bclib + 1
        lda dmask
        sta bcmask
        clc
        lda stb81
        adc stoff
        sta zptr2
        lda stb81 + 1
        adc stoff + 1
        sta zptr2 + 1
        jsr ddsrc
        jsr bc_send
        clc
        rts
; as command bytes: an UPLOAD per drive family that has nodes in the mask
dd_slow lda #1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571
        ldx #0
        jsr ddup
        lda #1 << WF_1581
        ldx #2
        jsr ddup
        clc
        rts
; ddup: A = the family's types, X = its base offset (stb41 + X)
ddup    stx zt0
        ldy #$ff
        sty nmrole
        jsr nodemask
        and dmask
        beq dp_out
        sta kmask
        ldx zt0                 ; the address on this family's nodes
        clc
        lda stb41,x
        adc stoff
        sta ddaddr
        lda stb41 + 1,x
        adc stoff + 1
        sta ddaddr + 1
        jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask
        jsr x_send
        lda ddaddr
        jsr x_send
        lda ddaddr + 1
        jsr x_send
        jsr ddsrc
        lda bcsrc
        sta zptr2
        lda bcsrc + 1
        sta zptr2 + 1
        jsr sendlen
        jsr sendmem
dp_out  rts
; ddsrc: bcsrc = the source, zcnt = the length
ddsrc   ldy #3
        lda (zptr),y
        sta bcsrc
        iny
        lda (zptr),y
        sta bcsrc + 1
        iny
        lda (zptr),y
        sta zcnt
        iny
        lda (zptr),y
        sta zcnt + 1
        rts

; wf_slot: the address of version A's slot on the nodes of drive type X (WF_1541 .. WF_1581), for
; wf_peer windows into a slot. Out: X/Y
wf_slot_
        pha
        txa
        ldx #2
        cmp #WF_1581
        beq +
        ldx #0
+       stx zt0
        pla
        jsr slotoff
        ldx zt0
        clc
        lda stb41,x
        adc stoff
        pha
        lda stb41 + 1,x
        adc stoff + 1
        tay
        pla
        tax
        rts

; slotoff: stoff = (A mod slots) * the slot size. Uses X
slotoff and stmask
        tax
        lda #0
        sta stoff
        sta stoff + 1
-       dex
        bmi +
        clc
        lda stoff
        adc stsz
        sta stoff
        lda stoff + 1
        adc stsz + 1
        sta stoff + 1
        jmp -
+       rts

stb41   .word 0                 ; wf_state's descriptor: bases, slot size
stb81   .word 0
stsz    .word 0
stmask  .byte 0                 ; slots - 1
stoff   .word 0
dmask   .byte 0
ddaddr  .word 0

; =================================================================================================
; wf_bcast: bytes from C64 memory to the nodes at once, 2 bits per ATN edge, through the 1581
; cores' broadcast receiver (1581 nodes only). Every node idle. In: X/Y = broadcast: +0 address on
; the nodes (word), +2 source in C64 memory (word), +4 length (word, 1-65535), +6 node mask (bit
; n: device 8 + n; $ff: every node).
wf_bcast_
        jsr cl_idle             ; no nodes, or a frame still running: returns to the caller with the
                                ; error
        stx zptr
        sty zptr + 1
        jsr all81               ; (the receiver is in the 1581's core only, and every node is
                                ; called)
        bcs +
        jmp ci_st
+       ldy #6
        lda (zptr),y
        sta bcmask
        ldy #0
        lda (zptr),y
        sta zptr2               ; the address, for bc_send
        iny
        lda (zptr),y
        sta zptr2 + 1
        iny
        lda (zptr),y            ; the source
        sta bcsrc
        iny
        lda (zptr),y
        sta bcsrc + 1
        iny
        lda (zptr),y            ; the length
        sta zcnt
        iny
        lda (zptr),y
        sta zcnt + 1
        ora zcnt                ; reject an empty transfer before issuing WFP_CALL
        bne +
        jmp dd_err
+
        lda #<WFP_BCAST81
        sta bclib
        lda #>WFP_BCAST81
        sta bclib + 1
; bc_send: zcnt bytes from bcsrc to the nodes' address zptr2 through the library at bclib, for
; the nodes in bcmask
bc_send jsr x_ready
        lda #WFP_CALL
        jsr x_send
        lda bclib
        jsr x_send
        lda bclib + 1
        jsr x_send
        lda bcmask
        jsr x_send
        lda zptr2
        jsr x_send
        lda zptr2 + 1
        jsr x_send
        lda bcsrc
        sta zptr2
        lda bcsrc + 1
        sta zptr2 + 1
        jsr sendlen
        lda zcnt                ; pages, counting a partial one; Y runs to zt0 in each
        cmp #1
        lda zcnt + 1
        adc #0
        sta bcpages
        lda #0
        ldx bcpages
        dex
        bne +
        lda zcnt                ; one page: the low byte (0: 256)
+       sta zt0
        ldx #20                 ; every node waits for the first edge
-       dex
        bne -
        ldy #0
; per byte four edges: ATN released, asserted, released, asserted; DATA and CLK carry bits 2e and
; 2e + 1 of edge e. At least 16 cycles from edge to edge.
bc_byte lda (zptr2),y
        and #$0f
        tax
        lda bce0,x
        sta CIA2_DDRA           ; edge 0
        lda bce1,x
        nop
        nop
        nop
        nop
        sta CIA2_DDRA           ; edge 1
        lda (zptr2),y
        lsr a
        lsr a
        lsr a
        lsr a
        tax
        lda bce0,x
        sta CIA2_DDRA           ; edge 2
        lda bce1,x
        nop
        nop
        nop
        nop
        sta CIA2_DDRA           ; edge 3
        nop                     ; the node stores the byte: 32 cycles to the next edge 0
        nop
        nop
        nop
        iny
        cpy zt0
        bne bc_byte
        dec bcpages             ; the page is done
        beq bc_done
        inc zptr2 + 1
        .if WFF_HOOK
        jsr wf_bgcall_          ; (the part's own work: the nodes wait for the next edge)
        ldy #0
        .endif
        lda bcpages
        cmp #1
        bne bc_byte             ; a full page again (zt0 = 0, Y = 0)
        lda zcnt                ; the last page
        sta zt0
        jmp bc_byte
bc_done
        .if BC_END_HOLD
        ldx #BC_END_HOLD
bc_hold_wait
        dex
        bne bc_hold_wait
        .endif
        nop                     ; the nodes have read edge 3
        nop
        nop
        nop
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        clc
        rts
bcpages .byte 0
bclib   .word 0
bcsrc   .word 0
bcmask  .byte 0
; FRAMEF sends consecutive low-to-high pairs. ATN is released on edges
; 0/2 and asserted on 1/3. ALR indexes the high nibble at 8 * n.
ffe0    .byte $3f & ~(((range(16) & 1) << 5) | ((range(16) & 2) << 3))
ffe1    .byte $37 & ~(((range(16) & 4) << 3) | ((range(16) & 8) << 1))
ffeh    .for n = 0, n < 16, n += 1
        .byte $3f & ~(((n & 1) << 5) | ((n & 2) << 3)), $37 & ~(((n & 4) << 3) | ((n & 8) << 1))
        .if n < 15
        .fill 6, 0
        .endif
        .next
; the DDR value of an edge for two bits (bit 0: DATA, bit 1: CLK asserted), for a nibble's low
; pair: ATN released (edges 0, 2) and asserted (edges 1, 3); the high pair through bce1
bce0    .byte $3f & ~(((range(16) & 1) << 5) | ((range(16) & 2) << 3))
bce1    .byte $37 & ~(((range(16) & 4) << 3) | ((range(16) & 8) << 1))

        .if WFF_PLAN
; =================================================================================================
; wf_budget: the C64 cycles per frame that the part's main program gets (docs/planning.md).
; In: A = WF_BUDGET_MEASURE: counted over 16 frames with the part's interrupts running (about
; 0.33 s; an interrupt handler that holds the CPU through all of raster lines 256-311 hides a frame
; and the count comes out high); WF_BUDGET_SET: X/Y = the cycles. Out: X/Y = the budget, also in
; wf_cbudget.
wf_budget_
        cmp #WF_BUDGET_SET
        bne bu_meas
        stx wf_cbudget
        sty wf_cbudget + 1
        clc
        rts
bu_meas lda #0
        sta zptr2               ; the count
        sta zptr2 + 1
        sta zt0                 ; bit 8 of the raster line, as seen last
        lda #16
        sta zt1                 ; frames
-       bit VIC_CR1             ; to the start of a frame: bit 8 set (line 256 on), then clear
        bpl -
-       bit VIC_CR1
        bmi -
bu_lp   lda VIC_CR1             ; 4: 19 cycles a count
        and #$80                ; 2
        cmp zt0                 ; 3
        bne bu_edge             ; 2
bu_cnt  inc zptr2               ; 5
        bne bu_lp               ; 3
        inc zptr2 + 1
        jmp bu_lp
bu_edge sta zt0
        tay
        bne bu_cnt              ; line 256
        dec zt1                 ; line 0: a frame more
        bne bu_cnt
        lda zptr2               ; count * 19 / 16
        sta pm_a
        lda zptr2 + 1
        sta pm_a + 1
        lda #19
        sta pm_b
        lda #0
        sta pm_b + 1
        jsr pmul
        ldx #4
-       lsr pm_p + 2
        ror pm_p + 1
        ror pm_p
        dex
        bne -
        lda zptr2 + 1           ; + count / 512 (the high byte's inc) + 21 (two edges a frame)
        lsr
        clc
        adc #21
        adc pm_p
        sta wf_cbudget
        tax
        lda pm_p + 1
        adc #0
        sta wf_cbudget + 1
        tay
        clc
        rts

; =================================================================================================
; wf_plan: picks the placement with the shortest picture time (docs/planning.md). After wf_install
; and wf_budget (it measures the budget if none is set), before wf_kernel and wf_job. In: X/Y =
; plan: +0 placements (1-WF_MAXPLACE), +1 the one to take ($ff: the fastest), then per placement
; PLREC bytes: +0 C64 work per picture while the nodes compute, +2 C64 transfers per picture (the
; C64 and the nodes busy), both in units of 256 C64 cycles; +4 render work per picture, spread over
; the renderers by speed, +6 the work of each coordinator per picture, both in units of 256 cycles
; of a 1541 (speed 16); +8 coordinators; +9 their drive types (bit mask). Estimate: max(C64 work * a
; frame's cycles / budget, render / renderer speeds, coordinator / its speed) + transfers * a
; frame's cycles / budget. Out: A = the placement, also in wf_place; wf_pest: each one's estimate
; ($ffff: it cannot run on these nodes); wf_nrole: WF_ROLE_COORD for the chosen placement's
; coordinators (the fastest nodes of their types, the last on ties), WF_ROLE_RENDER for the others.
; C = 1, A = WF_ERR_JOB if no placement (or not the one asked for) can run, WF_ERR_NODRIVE without
; nodes.
wf_plan_
        .if WFF_STREAM
        lda sactive
        beq +
        jmp wf_join8_           ; WF_ERR_STATE: drain with wf_stream_next first
+
        .endif
        lda wf_nnodes
        bne +
        lda #WF_ERR_NODRIVE
        sec
        rts
+       stx zptr
        sty zptr + 1
        lda wf_cbudget
        ora wf_cbudget + 1
        bne +
        lda #WF_BUDGET_MEASURE
        jsr wf_budget_
+       ldy #0
        lda (zptr),y
        beq pl_bad1
        cmp #WF_MAXPLACE + 1
        bcc +
pl_bad1 jmp pl_bad
+       sta pcount
        iny
        lda (zptr),y
        sta pforce
        lda #$ff
        sta pbest
        sta pbt
        sta pbt + 1
        lda #0
        sta pidx2
pl_rec  jsr pest
        lda pm_p                ; shorter than the best so far?
        cmp pbt
        lda pm_p + 1
        sbc pbt + 1
        bcs +
        lda pm_p
        sta pbt
        lda pm_p + 1
        sta pbt + 1
        lda pidx2
        sta pbest
+       inc pidx2
        lda pidx2
        cmp pcount
        bne pl_rec
        lda pforce
        bmi pl_take
        cmp pcount
        bcs pl_bad
        sta pbest
        asl
        tax
        lda wf_pest,x
        and wf_pest + 1,x
        cmp #$ff
        beq pl_bad              ; it cannot run here
pl_take lda pbest
        bmi pl_bad              ; none can
        sta pidx2
        sta wf_place
        jsr pest                ; its roles
        ldx #WFP_MAXNODES - 1
-       lda prole,x
        sta wf_nrole,x
        dex
        bpl -
        lda wf_place
        clc
        rts
pl_bad  lda #WF_ERR_JOB
        sec
        rts

; pest: placement pidx2's estimate into pm_p (16 bits) and wf_pest, its roles into prole
pest    lda pidx2               ; its record: 2 + 10 * index
        asl
        sta zt0
        asl
        asl
        adc zt0
        adc #2
        tay
        ldx #0
-       lda (zptr),y
        sta prec,x
        iny
        inx
        cpx #PLREC
        bne -
        ldx #WFP_MAXNODES - 1
        lda #WF_ROLE_RENDER
-       sta prole,x
        dex
        bpl -
        lda #$ff
        sta pcmin               ; the slowest coordinator
        lda prec + 8
        sta zt1                 ; coordinators still to pick
pe_pick lda zt1
        beq pe_rend
        lda #$ff
        sta pbn                 ; the fastest free node of the types so far
        lda #0
        sta zt2                 ; its speed
        ldx #0
pe_node lda prole,x
        bne pe_nn               ; taken
        ldy wf_ntype,x
        lda prec + 9
-       lsr                     ; C = bit (type) of the mask
        dey
        bpl -
        bcc pe_nn
        jsr nspeed
        cmp zt2
        bcc pe_nn
        sta zt2
        stx pbn
pe_nn   inx
        cpx wf_nnodes
        bne pe_node
        ldx pbn
        bmi pe_no               ; too few nodes of these types
        lda #WF_ROLE_COORD
        sta prole,x
        lda zt2
        cmp pcmin
        bcs +
        sta pcmin
+       dec zt1
        jmp pe_pick
pe_no   lda #$ff
        sta pm_p
        sta pm_p + 1
        jmp pe_out

pe_rend lda #0                  ; the renderers' speeds
        sta pm_d
        sta pm_d + 1
        ldx #0
-       lda prole,x
        bne +
        jsr nspeed
        clc
        adc pm_d
        sta pm_d
        bcc +
        inc pm_d + 1
+       inx
        cpx wf_nnodes
        bne -
        ldx #4                  ; render * 16 / speeds (0 without renderers: $ffff)
        jsr pscale16
        lda pm_p
        sta pt_n
        lda pm_p + 1
        sta pt_n + 1
        lda prec + 8
        beq pe_c64
        lda pcmin               ; coordinator * 16 / the slowest one's speed
        sta pm_d
        lda #0
        sta pm_d + 1
        ldx #6
        jsr pscale16
        jsr pmaxn
pe_c64  ldx #0                  ; C64 work * a frame's cycles / budget
        jsr pscalef
        jsr pmaxn
        ldx #2                  ; + transfers * a frame's cycles / budget
        jsr pscalef
        clc
        lda pm_p
        adc pt_n
        sta pm_p
        lda pm_p + 1
        adc pt_n + 1
        sta pm_p + 1
        bcc pe_out
        lda #$ff
        sta pm_p
        sta pm_p + 1
pe_out  lda pidx2
        asl
        tax
        lda pm_p
        sta wf_pest,x
        lda pm_p + 1
        sta wf_pest + 1,x
        rts

; pmaxn: pt_n = max(pt_n, pm_p)
pmaxn   lda pm_p
        cmp pt_n
        lda pm_p + 1
        sbc pt_n + 1
        bcc +
        lda pm_p
        sta pt_n
        lda pm_p + 1
        sta pt_n + 1
+       rts

; pscale16: pm_p = prec word X * 16 / pm_d; pscalef: pm_p = prec word X * 19656 / wf_cbudget.
; 0 for 0, $ffff when it overflows or the divisor is 0
pscalef lda wf_cbudget
        sta pm_d
        lda wf_cbudget + 1
        sta pm_d + 1
        lda wf_bus81            ; a frame's cycles
        and #$20
        bne +
        lda #<19656             ; PAL
        ldy #>19656
        bne ps_mul
+       lda #<17095             ; NTSC
        ldy #>17095
        bne ps_mul
pscale16
        lda #16
        ldy #0
ps_mul  sta pm_b
        sty pm_b + 1
        lda prec,x
        sta pm_a
        ora prec + 1,x
        bne +
        sta pm_p
        sta pm_p + 1
        rts
+       lda prec + 1,x
        sta pm_a + 1
        jsr pmul
        ; fall through

; pdiv: pm_p (16 bits) = pm_p (32 bits) / pm_d; $ffff when the quotient needs more than 16 bits
; or pm_d is 0
pdiv    lda pm_d
        ora pm_d + 1
        beq pd_ovf
        lda pm_p + 2
        cmp pm_d
        lda pm_p + 3
        sbc pm_d + 1
        bcs pd_ovf
        ldx #16
pd_lp   asl pm_p
        rol pm_p + 1
        rol pm_p + 2
        rol pm_p + 3
        bcs pd_sub              ; 17 bits: more than the divisor
        lda pm_p + 2
        cmp pm_d
        lda pm_p + 3
        sbc pm_d + 1
        bcc pd_nx
pd_sub  lda pm_p + 2            ; C = 1
        sbc pm_d
        sta pm_p + 2
        lda pm_p + 3
        sbc pm_d + 1
        sta pm_p + 3
        inc pm_p
pd_nx   dex
        bne pd_lp
        rts
pd_ovf  lda #$ff
        sta pm_p
        sta pm_p + 1
        rts

; pmul: pm_p (32 bits) = pm_a * pm_b (pm_a is lost)
pmul    lda #0
        sta pm_p + 2
        sta pm_p + 3
        ldx #16
pm_lp   lsr pm_a + 1
        ror pm_a
        bcc +
        clc
        lda pm_p + 2
        adc pm_b
        sta pm_p + 2
        lda pm_p + 3
        adc pm_b + 1
        sta pm_p + 3
+       ror pm_p + 3
        ror pm_p + 2
        ror pm_p + 1
        ror pm_p
        dex
        bne pm_lp
        rts

        .else
wf_budget_ = wf_join8_          ; (built without the planner: WF_ERR_STATE)
wf_plan_ = wf_join8_
        .endif
        .endif                  ; (!WFF_DISKONLY)
; =================================================================================================
; wf_job: the work per frame, split over the nodes. In: X/Y = job descriptor (docs/jobs.md): +0
; units, +1 bytes per unit, +2 parameter bytes, +3 transfer mode, +4 layout, +5 destination or
; table, +7 stride, +8 frame store slots, +9 assignment, +10 units per chunk, +11 flags. Out:
; C = 1, A = WF_ERR_JOB if it does not fit, WF_ERR_STATE during a frame or for a lockstep job
; on the free mode core (WF_KS_BIG81). Both callers (gd_job and wf_job2_) check fstate first.
jb_bad0 jmp jb_bad
jb_st   lda #WF_ERR_STATE
        sec
        rts
wf_job_
        .if WFF_STREAM
        lda sactive
        beq +
        jmp wf_join8_           ; WF_ERR_STATE: drain with wf_stream_next first
+
        .endif
        .if WFF_FREEJOBS
        lda #1                  ; one job (wf_job2 adds the second)
        sta fjobs
        .endif
        lda #0
        .if WFF_FREEJOBS
        sta fcur
        .endif
        sta jok                 ; (no job until this one is accepted: gd_job, wf_job2_)
        stx zptr
        sty zptr + 1
        ldy #JDLEN - 1
-       lda (zptr),y
        sta jdesc,y
        dey
        bpl -
        lda #0                  ; only a new descriptor invalidates WF_CHARCOL's generated code
        sta ghok
        lda wf_nnodes
        bne +
        lda #WF_ERR_NODRIVE
        sec
        rts
+
        .if WFF_DISK
        lda jmode               ; (a disk job has no units: before their checks)
        cmp #WF_DISK
        bne +
        jmp dk_job
+
        .endif
        .if WFF_DISKONLY        ; (no other jobs or frames in a diskonly build)
        jmp jb_bad
        .else
        lda junits
        beq jb_bad0
        lda jbytes
        beq jb_bad0
        lda jparams
        cmp #WFP_MAXPARAM + 1
        bcs jb_bad0
        lda jmode
        .if WFF_STREAM
        cmp #WF_STREAM
        bne +
        jmp ss_job
+
        .endif
        cmp #WF_FREE + 1
        bcs jb_bad0
        cmp #WF_FREE
        beq +                   ; free mode: the assignment is dynamic
        lda fbigk
        bne jb_st               ; the free mode core runs free mode jobs only
        lda jassign
        cmp #WF_INTERLEAVED + 1
        bcs jb_bad2
+       lda jflags
        and #WF_JF_VARLEN
        beq jb_fix
        lda jmode               ; variable-length runs: free mode, an adapter's layout; lockstep:
        cmp #WF_FREE            ; variable-length blocks (checked after the plan, jb_vl)
        bne jb_fix
        lda jlayout
        cmp #WF_CHARCOL
        bcc jb_bad2
        cmp #WF_RUNS + 1
        bcs jb_bad2
        cmp #WF_CHARCOL
        bne jb_lay
        .if WFF_COLS
        lda jbytes
        cmp #WF_CHARMAX + 1
        bcc +
        .endif
jb_bad2 jmp jb_bad
        .if WFF_COLS
+
        jsr genchc              ; the code for a character column
        jmp jb_lay
        .endif
jb_fix  lda jlayout
        cmp #WF_TABLE + 1
        bcs jb_bad2
        cmp #WF_COLUMNS
        bne jb_lay
        .if WFF_COLS
        lda jbytes
        cmp #WF_COLMAX + 1
        bcs jb_bad2
        jsr gencol              ; the copy code for a column
        .else
        beq jb_bad2             ; (built without the column layouts)
        .endif
jb_lay  lda jflags
        and #WF_JF_IDLE         ; background work: lockstep (with a 1541-family node: unmeasured,
        beq +                   ; one pass a frame, idchk)
        lda jmode
        bne jb_bad2
        lda #$80
        sta xidle               ; x_ready pulses ATN from now on
+       lda jflags
        and #WF_JF_MEASURED | WF_JF_TIMES
        beq +
        lda #1                  ; (the nodes get WFP_JF_TIME, sendjob)
+       sta jtime
        lda #0
        sta jfree
        sta pfast               ; free-mode runs must never use the lockstep cache
        lda jmode
        beq +
        jmp ff_job
+       jsr f41fix
        jsr nominal
        jsr jroles
        bcs jb_bad
        jsr place
        bcs jb_bad
        lda jflags              ; lockstep WF_JF_VARLEN: a cached plan (one block a node,
        and #WF_JF_VARLEN       ; WF_LINEAR, no times)
        beq jb_ok
        lda pfast
        bne jb_ok
        .endif                  ; (WFF_DISKONLY)
jb_bad  lda #WF_ERR_JOB
        sec
        rts
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
jb_ok   jsr sendjob
        jmp bkset

; bkset: the bus key (wf_bkey): when the part asks for it, every 1581 node gets one at
; WFP_BKEY81 (wfn_bkey; its kernels xor every block byte with it): the eor gather's bus constant
; for the bank now, when the job takes the eor loop of a cached plan on a cluster of 1581s,
; else 0. wf_bkeyv: that key; the eor loop leaves out what it covers (xe_bank). C = 0
bkset   lda #0
        sta wf_bkeyv
        .if WFF_EOR
        lda #$ff                ; (the loop's constant anew: xe_bank)
        sta xe_c
        .endif
        lda wf_bkey
        beq bk_out
        .if WFF_EOR
        bit x81
        bpl bk_up
        lda pfast
        beq bk_up
        bit xeor
        bpl bk_up
        lda CIA2_PRA            ; the constant (as xe_bank)
        and #7
        sta zt0
        lsr a
        lsr a
        eor zt0
        eor #8
        sta wf_bkeyv
        .endif
bk_up   lda #$ff
        sta nmrole
        lda #1 << WF_1581
        jsr nodemask
        beq bk_out
        sta kmask
        jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask
        jsr x_send
        lda #<WFP_BKEY81
        jsr x_send
        lda #>WFP_BKEY81
        jsr x_send
        lda #1
        sta zcnt
        lda #0
        sta zcnt + 1
        jsr sendlen
        lda #<wf_bkeyv
        sta zptr2
        lda #>wf_bkeyv
        sta zptr2 + 1
        jsr sendmem
bk_out  clc
        rts



; place: the units, blocks and plan from the weights in nwgt. C = 1 if the plan is too long
place   jsr split
        jsr blocks
        bcs +
        jmp plan
+       rts

; nominal: the job's weights from the nodes' speeds (not calibrated: a 1541's 16), scaled so that
; the fastest node has 64: w = speed * 64 / fastest, at least 1
nominal lda #0
        sta smax                ; the fastest
        ldx #0
-       jsr nspeed
        cmp smax
        bcc +
        sta smax
+       inx
        cpx wf_nnodes
        bne -
        ldx #0
no_node jsr nspeed              ; speed * 64
        sta num
        lda #0
        sta num + 1
        ldy #6
-       asl num
        rol num + 1
        dey
        bne -
        lda smax
        sta den
        lda #0
        sta den + 1
        jsr div16x              ; keeps X
        lda quot
        bne +
        lda #1
+       sta nwgt,x
        inx
        cpx wf_nnodes
        bne no_node
        lda #0
        sta fdone
        rts

; jroles: with WF_JF_ROLES, weight 0 (no units) for the nodes whose role is not in the job's role
; mask. C = 1 if no node is left
jroles  lda jflags
        and #WF_JF_ROLES
        beq jr_ok
        ldx #0
        stx zt0                 ; nodes left
jr_node ldy wf_nrole,x
        lda jrmask
-       lsr                     ; C = bit y of the mask
        dey
        bpl -
        bcc +
        inc zt0
        bcs ++
+       lda #0
        sta nwgt,x
+       inx
        cpx wf_nnodes
        bne jr_node
        lda zt0
        bne jr_ok
        sec
        rts
jr_ok   clc
        rts

nspeed  lda wf_nspeed,x         ; A = node X's speed, 1-255
        bne +
        lda #16
+       rts

; div16x: div16 keeping X
div16x  stx zt3
        jsr div16
        ldx zt3
        rts

; balance: for a measured job, before a frame: the nodes' kernel times of the last frame
; (wf_ntime, units of 256 cycles at each node's clock) in units of 128 microseconds; if the
; slowest is more than 1/16 over the average, new weights from the measured rates, damped by half,
; and if they differ, the job is resplit and sent again
balance lda jflags
        and #WF_JF_MEASURED
        beq ba_none
        lda fdone               ; a frame since the job was sent?
        bne +
ba_none rts
+       lda #0
        sta tmax
        sta tmax + 1
        sta tacc
        sta tacc + 1
        sta tacc + 2
        sta nbusy
        ldx #0
ba_t    lda ncount,x
        beq ba_tn
        inc nbusy
        txa
        asl
        tay
        lda wf_ntime,y
        sta tlo,x
        lda wf_ntime + 1,y
        sta thi,x
        lda wf_ntype,x          ; a 1541 counts at 1 MHz: twice as long
        cmp #WF_1541
        bne +
        asl tlo,x
        rol thi,x
        bcc +
        lda #$ff
        sta tlo,x
        sta thi,x
+       clc
        lda tacc
        adc tlo,x
        sta tacc
        lda tacc + 1
        adc thi,x
        sta tacc + 1
        bcc +
        inc tacc + 2
+       lda thi,x               ; the slowest
        cmp tmax + 1
        bcc ba_tn
        bne +
        lda tlo,x
        cmp tmax
        bcc ba_tn
+       lda tlo,x
        sta tmax
        lda thi,x
        sta tmax + 1
ba_tn   inx
        cpx wf_nnodes
        bne ba_t
        lda nbusy
        cmp #2
        bcs +
bal_out rts                     ; one node computes: nothing to balance
+       lda #0                  ; the average: tacc / nbusy
        sta zt0
        ldx #24
-       asl tacc
        rol tacc + 1
        rol tacc + 2
        rol zt0
        lda zt0
        cmp nbusy
        bcc +
        sbc nbusy
        sta zt0
        inc tacc
+       dex
        bne -
        lda tacc + 1            ; the limit: average + average / 16
        sta zt1
        lda tacc
        sta zt0
        ldx #4
-       lsr zt1
        ror zt0
        dex
        bne -
        clc
        lda zt0
        adc tacc
        sta zt0
        lda zt1
        adc tacc + 1
        sta zt1
        bcs bal_out             ; beyond 16 bits: balanced enough
        lda zt1                 ; the slowest within the limit: balanced
        cmp tmax + 1
        bcc ba_rate
        bne bal_out
        lda zt0
        cmp tmax
        bcs bal_out

ba_rate lda tmax                ; rates: units * 256 / time, the times shifted below 256
        sta zt0
        lda tmax + 1
        sta zt1
        ldy #0
-       lda zt1
        beq +
        lsr zt1
        ror zt0
        iny
        bne -
+       sty bshift              ; the shift
        lda #0
        sta rmax
        sta rmax + 1
        ldx #0
ba_r    lda ncount,x
        beq ba_rn
        lda tlo,x
        sta den
        lda thi,x
        sta den + 1
        ldy bshift
        beq +
-       lsr den + 1
        ror den
        dey
        bne -
+       lda den
        bne +
        inc den                 ; at least 1
+       lda #0
        sta num
        lda ncount,x
        sta num + 1
        jsr div16x
        lda quot
        sta rawlo,x
        lda quot + 1
        sta rawhi,x
        cmp rmax + 1            ; the fastest
        bcc ba_rn
        bne +
        lda quot
        cmp rmax
        bcc ba_rn
+       lda quot
        sta rmax
        lda quot + 1
        sta rmax + 1
ba_rn   inx
        cpx wf_nnodes
        bne ba_r
ba_sh   lda rmax + 1            ; every rate shifted until the fastest is below 1024
        cmp #4
        bcc +
        lsr rmax + 1
        ror rmax
        ldx wf_nnodes
-       lsr rawhi - 1,x
        ror rawlo - 1,x
        dex
        bne -
        beq ba_sh
+       ldx #0                  ; the weights so far, for when the new ones do not fit
-       lda nwgt,x
        sta wold,x
        inx
        cpx wf_nnodes
        bne -
        ldx #0                  ; new weights: rate * 64 / fastest, at least 1, and the
        stx wchg                ; old weight's half (wchg: weights changed)
ba_w    lda ncount,x
        beq ba_wn
        lda rawlo,x
        sta num
        lda rawhi,x
        sta num + 1
        ldy #6
-       asl num
        rol num + 1
        dey
        bne -
        lda rmax
        sta den
        lda rmax + 1
        sta den + 1
        jsr div16x
        lda quot
        bne +
        lda #1
+       clc                     ; (old + measured + 1) / 2
        adc nwgt,x
        adc #1
        lsr
        cmp nwgt,x
        beq ba_wn
        sta nwgt,x
        inc wchg
ba_wn   inx
        cpx wf_nnodes
        bne ba_w
        lda wchg
        bne +
        rts                     ; the same weights: nothing to resend
+       jsr place
        bcc +
        ldx #0                  ; the plan does not fit with them: keep the old ones
-       lda wold,x
        sta nwgt,x
        inx
        cpx wf_nnodes
        bne -
        jmp place
+       lda #0
        sta fdone
        inc wf_resplits
        jmp sendjob

; split: the round jround and each node's run in it, by weight. A node computes its run of units
; from nfirst in every round: nfirst, nfirst + jround, ... up to the last unit.
;   WF_RANGES: one round of all the units; end(i) = (units * (w(0) + .. + w(i)) + total / 2) /
;   total, first(i) = end(i - 1), run(i) = end(i) - first(i).
;   WF_INTERLEAVED: q(i) = w(i) / the smallest weight, rounded; run(i) = chunk * q(i), the round
;   the sum of the runs.
; Then each node's units: full rounds F = units / round, the rest r: count(i) = F * run(i) +
; min(max(r - first(i), 0), run(i)).
split   lda jassign
        beq +
        jmp sp_int
+       lda junits
        sta jround
        lda #0                  ; total weight
        sta zt0
        sta zt1
        ldx #0
-       lda nwgt,x
        clc
        adc zt0
        sta zt0
        bcc +
        inc zt1
+       inx
        cpx wf_nnodes
        bne -
        lda #0
        sta cum
        sta cum + 1
        sta prevend
        ldx #0
sp_node lda nwgt,x
        clc
        adc cum
        sta cum
        bcc +
        inc cum + 1
+       lda junits              ; units * cum
        sta mula
        lda cum
        sta mulb
        lda cum + 1
        sta mulb + 1
        jsr mul8x16
        lda zt1                 ; + total / 2
        lsr
        lda zt0
        ror
        clc
        adc prod
        sta num
        lda prod + 1
        adc #0
        sta num + 1
        lda zt0
        sta den
        lda zt1
        sta den + 1
        jsr div16               ; quot = end(i)
        lda prevend
        sta nfirst,x
        lda quot
        sec
        sbc prevend
        sta nrun,x
        lda quot
        sta prevend
        inx
        cpx wf_nnodes
        bne sp_node
        jmp sp_cnt

sp_int  lda #255                ; the smallest weight (not 0: a node without units)
        ldx #0
-       ldy nwgt,x
        beq +
        cmp nwgt,x
        bcc +
        tya
+       inx
        cpx wf_nnodes
        bne -
        sta den
        lsr
        sta wround              ; half of it, for rounding
        lda #0
        sta den + 1
        sta prevend             ; the next run's first unit
        lda jchunk
        bne +
        lda #1
+       sta mula                ; units per chunk
        ldx #0
sp_irun lda nwgt,x              ; run = (chunk * w + smallest / 2) / smallest, at least 1
        bne +
        sta nrun,x              ; weight 0: no units
        lda prevend
        sta nfirst,x
        jmp sp_inxt
+       sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        clc
        lda prod
        adc wround
        sta num
        lda prod + 1
        adc #0
        sta num + 1
        jsr div16x
        lda quot + 1
        bne sp_long
        lda quot
        bne +
        lda #1
+       sta nrun,x
        lda prevend
        sta nfirst,x
        clc
        adc nrun,x
        bcs sp_long
        sta prevend
sp_inxt inx
        cpx wf_nnodes
        bne sp_irun
        lda prevend             ; the round
        cmp junits
        bcc +
sp_long lda junits              ; a round longer than the job: ranges
        sta jround
        lda #WF_RANGES
        sta jassign
        jmp split
+       sta jround

sp_cnt  lda junits              ; full rounds and the rest
        sta num
        lda #0
        sta num + 1
        sta den + 1
        lda jround
        sta den
        jsr div16               ; quot = F, rem = r
        ldx #0
-       lda quot
        sta mula
        lda nrun,x
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16             ; F * run
        lda rem                 ; r - first, clamped to 0 .. run
        sec
        sbc nfirst,x
        bcs +
        lda #0
+       cmp nrun,x
        bcc +
        lda nrun,x
+       clc
        adc prod
        sta ncount,x
        sta wf_nunits,x
        inx
        cpx wf_nnodes
        bne -
        rts

; blocks: whole units per block (the same for every node: jfull bytes), then per node its bytes
; (units * bytes, and the time's two bytes if the job is measured), its blocks: full ones and a
; last one, and its queue pages. C = 1 if a node needs more than 255 blocks
blocks  lda jflags               ; units per block: 255 / bytes (128 / bytes with WF_JF_Q1 alone:
        and #WF_JF_Q1 | WF_JF_Q1L ; the 1581 kernel owns its queue page from $0380, WFK_Q1R)
        cmp #WF_JF_Q1
        bne +
        lda #128
        bne ++
+       lda #255
+       cmp wf_blkmax           ; and at most wf_blkmax
        bcc +
        lda wf_blkmax
+       sta num
        lda #0
        sta num + 1
        sta den + 1
        lda jbytes
        sta den
        jsr div16
        lda quot
        bne +
        lda #1                  ; (at least one unit)
+       sta jper                ; units per block
        sta mula
        lda jbytes
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        lda prod
        sta jfull
        ldx #0
bl_node lda jfull
        sta nfull,x
        lda #0
        sta nnb,x
        sta nlast,x
        lda ncount,x
        beq bl_next             ; no units: no blocks, no time
        sta mula                ; bytes: units * bytes, the time, minus one
        jsr mul8x16             ; mulb = bytes still
        lda jtime
        asl                     ; 0 or 2
        clc
        adc prod
        sta num
        lda prod + 1
        adc #0
        sta num + 1
        lda num
        bne +
        dec num + 1
+       dec num
        lda jfull
        sta den
        lda #0
        sta den + 1
        jsr div16               ; blocks - 1, bytes in the last block - 1
        lda quot + 1
        bne bl_bad
        ldy quot
        iny
        beq bl_bad
        tya
        sta nnb,x
        ldy rem
        iny
        tya
        sta nlast,x
bl_next ldy wf_ntype,x           ; queue pages of the node's type
        lda tqpages,y
        sta nk,x
        lda jflags              ; WF_JF_Q1: one page (the slim core)
        and #WF_JF_Q1
        beq +
        lda #1
        sta nk,x
+
        lda nfirst,x            ; WF_LINEAR: where its first unit goes, dest + first * bytes
        sta mula
        jsr mul8x16
        clc
        lda prod
        adc jdest
        sta nbaselo,x
        lda prod + 1
        adc jdest + 1
        sta nbasehi,x
        lda jround              ; and from the end of a run to the next: (round - run) * bytes
        sec
        sbc nrun,x
        sta mula
        jsr mul8x16
        lda prod
        sta njumplo,x
        lda prod + 1
        sta njumphi,x
        inx
        cpx wf_nnodes
        beq +
        jmp bl_node
+       clc
        rts
bl_bad  sec
        rts

; plan: pass after pass, each node's next blocks up to its queue pages, in node order (the node
; cores take it in). C = 1 if it has more than WFP_PLANMAX blocks.
plan    ldx #0
-       lda nnb,x
        sta nleft,x
        lda ncount,x
        sta nuleft,x
        inx
        cpx wf_nnodes
        bne -
        ldy #0                  ; plan index
pl_pass sty zt0                 ; the pass starts here
        ldx #0
pl_node lda nk,x
        sta zt1                 ; blocks of this node in this pass
pl_blk  lda nleft,x
        beq pl_nxt
        lda zt1
        beq pl_nxt
        dec zt1
        cpy #WFP_PLANMAX
        bcs pl_full
        txa
        sta pnode,y
        lda nleft,x
        cmp #2                  ; C = 0: the node's last block
        lda nfull,x
        bcs +
        lda nlast,x
+       sta plen,y
        lda nuleft,x            ; its units: a block's worth, or what is left
        cmp jper
        bcc +
        lda jper
+       sta pun,y
        eor #$ff
        sec
        adc nuleft,x
        sta nuleft,x
        lda #0
        sta pflg,y
        iny
        dec nleft,x
        jmp pl_blk
pl_nxt  inx
        cpx wf_nnodes
        bne pl_node
        cpy zt0
        beq +                   ; no block in this pass: the plan is complete
        lda #WFP_PEND
        sta pflg - 1,y
        bne pl_pass
+       sty nplan
        jsr cacheplan
        clc
        rts
pl_full sec
        rts

; Cache a linear plan with one contiguous block per node and no time bytes.
; Other jobs retain nextseg. A bounded call may use nextseg for a cached job:
; each node occurs only once, so an earlier cached block cannot affect it.
cacheplan
        lda #0
        sta pfast
        lda jlayout
        ora jtime
        bne cp_out
        ldx #0
cp_node lda nnb,x
        cmp #2
        bcs cp_out
        lda nrun,x
        cmp ncount,x
        bcc cp_out
        inx
        cpx wf_nnodes
        bne cp_node
        ldy #0
cp_entry
        ldx pnode,y
        clc
        lda nbaselo,x
        adc plen,y
        sta pdlo,y              ; x_block stores at destination + length - 256
        lda nbasehi,x
        adc #$ff
        sta pdhi,y
        lda plen,y
        eor #$ff
        sta pstart,y            ; Y = 255 - length
        iny
        cpy nplan
        bne cp_entry
        inc pfast
        .if WFF_EOR
        jmp xe_prep
        .endif
cp_out  rts

        .if WFF_COLS
; gencol: the column copy code for WF_COLUMNS: per row r, lda stage + r,y and sta dest + r *
; stride,x, then rts. Called with X = the unit (its column), Y = its offset in the staging page.
gencol  lda #<colcode
        sta zptr2
        lda #>colcode
        sta zptr2 + 1
        lda jdest
        sta zt0                 ; dest + r * stride
        lda jdest + 1
        sta zt1
        ldx #0                  ; r
gc_row  ldy #0
        lda #$b9                ; lda abs,y
        sta (zptr2),y
        iny
        txa                     ; stage + r
        clc
        adc #<stage
        sta (zptr2),y
        iny
        lda #>stage
        adc #0
        sta (zptr2),y
        iny
        lda #$9d                ; sta abs,x
        sta (zptr2),y
        iny
        lda zt0
        sta (zptr2),y
        iny
        lda zt1
        sta (zptr2),y
        clc
        lda zt0
        adc jstride
        sta zt0
        bcc +
        inc zt1
+       clc
        lda zptr2
        adc #6
        sta zptr2
        bcc +
        inc zptr2 + 1
+       inx
        cpx jbytes
        bne gc_row
        ldy #0
        lda #$60                ; rts
        sta (zptr2),y
        rts
        .endif

; sendjob: the job code for each drive type in the cluster to the scratch page, then the job
; through it
sendjob ldx #0
sj_var  stx zt0
        lda #$ff
        sta nmrole
        lda jvmask,x
        jsr nodemask
        beq sj_skip             ; no node of this type
        sta kmask
        jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask
        jsr x_send
        lda #<WFP_SCRATCH
        jsr x_send
        lda #>WFP_SCRATCH
        jsr x_send
        ldx zt0                 ; the job code with this type's getbyte
        lda jvgblo,x
        sta jobcode + 1
        lda jvgbhi,x
        sta jobcode + 2
        lda #<(jobcode_end - jobcode)
        sta zcnt
        lda #0
        sta zcnt + 1
        jsr sendlen
        lda #<jobcode
        sta zptr2
        lda #>jobcode
        sta zptr2 + 1
        jsr sendmem
sj_skip ldx zt0
        inx
        cpx #JVARS
        bne sj_var
        jsr x_ready
        lda #WFP_CALL
        jsr x_send
        lda #<WFP_JOBENTRY
        jsr x_send
        lda #>WFP_JOBENTRY
        jsr x_send
        lda jbytes
        jsr x_send
        lda jlayout
        jsr x_send
        lda jparams
        jsr x_send
        lda nplan
        jsr x_send
        lda junits
        jsr x_send
        lda jround
        jsr x_send
        jsr xm_set              ; (the marker's timer; none is open: x_ready above)
        lda #0                  ; (no marker unless the one pass has a node without a block)
        sta xmark
        lda jflags              ; mflags: WFP_JF_TIME, WFP_JF_IDLE, WFP_JF_ONEPASS
        and #WF_JF_IDLE
        beq sj_fl
        bit x81                 ; one pass and every node a 1581: idle81.inc's gather (a pulse
        bpl sj_mx               ; before every block, x_pggo)
        ldx nplan               ; one pass: no WFP_PEND before the last block
        dex
-       dex
        bmi +
        lda pflg,x
        bpl -
        lda #WFP_JF_IDLE
        bne sj_fl
sj_mx   ldx wf_nnodes           ; not every node a 1581: with 1581s beside 1541-family nodes the
-       lda wf_ntype - 1,x      ; 1581s keep the port released after the pass (WFP_JF_MIXED)
        cmp #WF_1581
        beq sj_mx1
        dex
        bne -
        lda #WFP_JF_IDLE        ; the 1541 family only
        bne sj_fl
sj_mx1  lda #WFP_JF_IDLE | WFP_JF_MIXED
        bne sj_fl
+       lda #0                  ; a node without a block in the one pass: WFP_JF_MARK
        sta xmark
        ldx wf_nnodes
-       lda nnb - 1,x
        beq +
        dex
        bne -
        lda #WFP_JF_IDLE | WFP_JF_ONEPASS
        bne sj_fl
+       lda #$80
        sta xmark
        lda #WFP_JF_IDLE | WFP_JF_ONEPASS | WFP_JF_MARK
sj_fl   pha
        and #WFP_JF_ONEPASS
        asl a
        asl a
        sta xpg
        pla
        ldx jtime
        beq +
        ora #WFP_JF_TIME
+       tax
        lda jflags
        and #WF_JF_VARLEN
        beq +
        txa
        ora #WFP_JF_VARLEN
        tax
+       txa
        ldx wf_nnodes           ; a 1541 on the cluster: WFP_JF_SLOW (xchg81.inc keeps its timing)
-       ldy wf_ntype - 1,x
        cpy #WF_1541
        bne +
        ora #WFP_JF_SLOW
+       dex
        bne -
        jsr x_send
        lda #0                  ; a record per device 8-11
        sta zt0
sj_slot ldy #0
-       cpy wf_nnodes
        beq sj_none
        lda wf_ndev,y
        sec
        sbc #8
        cmp zt0
        beq +
        iny
        bne -
+       tya                     ; node y is in this slot (x_send keeps Y)
        jsr x_send
        lda nfirst,y
        jsr x_send
        lda nrun,y
        jsr x_send
        lda nnb,y
        jsr x_send
        lda nfull,y
        jsr x_send
        lda nlast,y
        jsr x_send
        lda nk,y
        jsr x_send
        jmp sj_next
sj_none lda #$ff
        jsr x_send
        ldy #WFP_NREC - 1
-       lda #0
        jsr x_send
        dey
        bne -
sj_next inc zt0
        lda zt0
        cmp #WFP_MAXNODES
        bne sj_slot
        ldy #0                  ; the plan: length, sender slot and end of pass
-       cpy nplan
        beq +
        lda plen,y
        jsr x_send
        ldx pnode,y
        lda wf_ndev,x
        sec
        sbc #8
        ora pflg,y
        jsr x_send
        iny
        bne -
+       clc
        rts

        .endif                  ; (!WFF_DISKONLY)
        .if WFF_FREE
        .weak
FPROF   = 0                     ; 1: free mode times its steps (CIA 2 timer B, tests only)
FLOG    = 0                     ; 1: free mode logs its headers and polls (tests only): a ring of
FLOGBUF = $c000                 ; 4 KB from FLOGBUF, a header byte, then $f0 | ack per poll; 2: each
                                ; header with CIA 2 timer B (low) and A (high, low) after it
        .endweak
        .if WFF_FREEJOBS       ; (free mode itself, not its wire helpers)
; =================================================================================================
; Free mode: WF_FREE jobs on 1581 nodes. The C64 hands out runs of units, one node at a time,
; and reads a node's results as soon as it is done, while the others compute (src/drive/free81.s
; has the protocol). The run sizes follow the units left: ceil(left * weight / (2 * weights)),
; between the job's chunk (at least 1) and what the node's queue holds.


        .if FLOG
flogb   php                     ; keeps A, X, Y and the flags
        pha
flw     sta FLOGBUF
        inc flw + 1
        bne +
        inc flw + 2
        lda flw + 2
        cmp #(>FLOGBUF) + $10
        bne +
        lda #>FLOGBUF
        sta flw + 2
+       pla
        plp
        rts
        .endif
        .if FPROF
; fp_in: remember the time in fpt + 2 * A; fp_out: add the time since to fpsum + 3 * A
fp_in   pha
        asl
        tax
        lda $dd06
        sta fpt,x
        lda $dd07
        sta fpt + 1,x
        pla
        rts
fp_out  sta fpa
        asl
        tax
        sec
        lda fpt,x
        sbc $dd06
        sta fpd
        lda fpt + 1,x
        sbc $dd07
        sta fpd + 1
        lda fpa
        asl
        adc fpa
        tax
        clc
        lda fpsum,x
        adc fpd
        sta fpsum,x
        lda fpsum + 1,x
        adc fpd + 1
        sta fpsum + 1,x
        bcc +
        inc fpsum + 2,x
+       rts
fpt     .fill 16
fpa     .byte 0
fpd     .word 0
fpsum   .fill 24
fpin    .macro
        php
        pha
        txa
        pha
        lda #\1
        jsr fp_in
        pla
        tax
        pla
        plp
        .endm
fpout   .macro
        php
        pha
        txa
        pha
        lda #\1
        jsr fp_out
        pla
        tax
        pla
        plp
        .endm
        .else
fpin    .macro
        .endm
fpout   .macro
        .endm
        .endif

; ff_job: the rest of wf_job for a free job: weights, block sizes, the overlay to every node
ff_job  lda jfpkg                ; the free mode package (tools/build.py: wffree.bin)
        sta fpkg
        lda jfpkg + 1
        sta fpkg + 1
        ora fpkg
        bne +
        lda fbigk               ; (the free mode core needs none)
        bne +
        jmp jb_bad
+       lda #$80                ; SAFE transfers unless every node is a 1581
        sta fsafe
        jsr all81
        bcc +
        lsr fsafe
+       jsr nominal
        jsr jroles
        bcc +
        jmp jb_bad
+       lda #0
        sta fwsum
        sta fwsum + 1
        ldx #0
-       lda nwgt,x
        clc
        adc fwsum
        sta fwsum
        bcc +
        inc fwsum + 1
+       inx
        cpx wf_nnodes
        bne -
        asl fwsum               ; 2 * weights
        rol fwsum + 1
        ldx #0                  ; each node's share of a run: weight * 256 / (2 * weights)
-       lda #0
        sta num
        lda nwgt,x
        sta num + 1
        lda fwsum
        sta den
        lda fwsum + 1
        sta den + 1
        jsr div16x
        lda quot + 1
        beq +
        lda #255
        sta quot
+       lda quot
        bne +
        lda nwgt,x
        beq +
        lda #1
+       sta fwn,x
        inx
        cpx wf_nnodes
        bne -
        lda #255                ; units per block, bytes in a full block
        sta num
        lda #0
        sta num + 1
        sta den + 1
        lda jbytes
        sta den
        jsr div16
        lda quot
        sta jper
        sta mula
        lda jbytes
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        lda prod
        sta jfull
        lda jper                ; the most per run: FQPAGES blocks (SAFE: one), at most 255 units
        sta mula
        lda #1
        bit fsafe
        bmi +
        ldx fbigk               ; (the free mode core: one block too)
        bne +
        lda #FQPAGES
+       sta mulb
        jsr mul8x16
        lda prod + 1
        beq +
        lda #255
        bne ++
+       lda prod
+       cmp junits
        bcc +
        lda junits
+       sta fcmax
        lda jflags              ; variable-length runs: at most 253 bytes, the length in front
        and #WF_JF_VARLEN
        beq ffj_fix
        lda #253
        sta num
        lda #0
        sta num + 1
        sta den + 1
        sta jfull               ; (0 tells the nodes)
        lda jbytes
        sta den
        jsr div16
        lda quot
        cmp fcmax
        bcs ffj_fix
        sta fcmax
ffj_fix lda jchunk
        bne +
        lda #1
+       cmp fcmax
        bcc +
        lda fcmax
+       sta fcmin
        lda junits
        sta jround
        lda fbigk               ; the free mode core has it
        bne ffj_end
        lda #$ff                ; the free mode code for each drive type, by command bytes
        sta nmrole
        lda #1 << WF_1581
        jsr nodemask
        beq ffj_41
        sta kmask
        ldy #FP_81
        bit fsafe
        bpl +
        ldy #FP_81S
+       jsr fpimg
        jsr fupnl
ffj_41  lda #1 << WF_1541
        jsr nodemask
        beq +
        sta kmask
        ldy #FP_41
        jsr fpimg
        jsr fupnl
        inc f41sw
+       lda #1 << WF_1570 | 1 << WF_1571
        jsr nodemask
        beq +
        sta kmask
        ldy #FP_41
        jsr fpimg
        jsr fupnl
        inc f41sw
+
ffj_end lda #1
        sta jfree
        clc
        rts

; wf_job2: a second free mode job for the same frames (after wf_job): a node gets its runs once
; the first job has no units left, so per node the first job's runs come first. In: X/Y = its
; job descriptor (WF_FREE). The frame block then holds the first job's frame number and
; parameters, then the second's. Out: C = 1, A = WF_ERR_STATE without a free first job or during
; a frame, WF_ERR_JOB if it does not fit or both jobs need generated placement code
; (WF_COLUMNS, WF_CHARCOL)
wf_job2_
        lda fstate
        bne dj2_st
        lda jok
        beq dj2_st
        lda fjobs
        cmp #1
        bne dj2_st
        lda jfree
        beq dj2_st
        stx zt0
        sty zt1
        jsr fxchg               ; the first job into ctxo
        ldx zt0
        ldy zt1
        jsr wf_job_             ; the second one into the context (fjobs = 1, fcur = 0)
        bcs dj2_bad
        lda jfree
        beq dj2_job
        lda jlayout             ; generated placement code: one job only
        jsr dj2_gen
        bcc dj2_ok
        lda ctxo + jlayout - jdesc      ; (the first job's)
        jsr dj2_gen
        bcc dj2_ok
dj2_job lda #WF_ERR_JOB
dj2_bad pha                     ; the first job back alone, its generated code too (the second one's
        jsr fxchg               ; may be in its place)
        lda #0
        sta ghok
        ldx jdest
        ldy jdest + 1
        jsr dd_set
        lda #1
        sta fjobs
        sta jok
        pla
        sec
        rts
dj2_ok  lda #1
        sta jok
        sta fcur
        lda #2
        sta fjobs
        lda #0
        jsr fswap
        clc
        rts
dj2_st  lda #WF_ERR_STATE
        sec
        rts
; C = 0 if layout A has no generated placement code
dj2_gen cmp #WF_COLUMNS
        beq +
        cmp #WF_CHARCOL
        beq +
        clc
        rts
+       sec
        rts

; ff_frame: wf_frame for a free job: every node into the overlay, nothing handed out yet
ff_frame
        jsr x_ready
        lda #WFP_CALL
        jsr x_send
        ldx #<FREEORG
        ldy #>FREEORG
        lda fbigk
        beq +
        ldx #<WFP_FREE81
        ldy #>WFP_FREE81
+       txa
        jsr x_send
        tya
        jsr x_send
        lda #0                  ; each slot's place in the job (device 8 + slot); the job itself
                                ; comes with each node's first START
        sta zt0
ffr_slot ldx #0
-       lda wf_ndev,x
        sec
        sbc #8
        cmp zt0
        beq +
        inx
        cpx wf_nnodes
        bne -
        ldx #$ff
+       txa
        jsr x_send
        inc zt0
        lda zt0
        cmp #WFP_MAXNODES
        bne ffr_slot
        jsr x_end
        lda fjobs               ; two jobs: the second's part of the frame block, its context
        cmp #2
        bne ffr_one
        lda #1
        jsr fswap
        jsr ffr_rst
        clc
        lda ctxo + fblock - jdesc       ; behind the first job's frame number and parameters
        adc ctxo + jparams - jdesc
        tax
        lda ctxo + fblock + 1 - jdesc
        adc #0
        tay
        txa
        clc
        adc #2
        sta fblock
        tya
        adc #0
        sta fblock + 1
        lda #0
        jsr fswap
ffr_one jsr ffr_rst
        ldx #0
        txa
-       sta fnst,x
        sta fjob,x
        inx
        cpx #WFP_MAXNODES
        bne -
        sta wf_jdone
        .if FPROF
        lda #$ff
        sta $dd06
        sta $dd07
        lda #$11
        sta $dd0f
        .endif
        lda #FS_FREE
        sta fstate
        ldy #2                  ; the nodes reach the marker loop
        jsr delayms
        clc
        rts

; ffr_rst: the job in the context from its first unit
ffr_rst ldx #0
        txa
-       sta fpar,x
        inx
        cpx #WFP_MAXNODES
        bne -
        sta fnext
        sta fgot
        rts

; fswap: job A (0, 1) into the context; the other one into ctxo. Keeps X and Y
fswap   cmp fcur
        beq fsw_out
        sta fcur
fxchg   stx fswx                ; (the exchange alone)
        sty fswy
        ldx #CTXLEN - 1
-       lda jdesc,x
        ldy ctxo,x
        sta ctxo,x
        tya
        sta jdesc,x
        dex
        bpl -
        ldx #5
-       lda fcont,x
        ldy ctxo + CTXLEN,x
        sta ctxo + CTXLEN,x
        tya
        sta fcont,x
        dex
        bpl -
        ldx fswx
        ldy fswy
fsw_out rts
fswx    .byte 0
fswy    .byte 0

; fpick: the job that node X's next START is for: the first one with units left that the node takes
; part in (a role that is not in a job's mask has no share of it). Out: C = 1 if there is none, else
; that job in the context. Keeps X
fpick   ldy #0
-       jsr fhas
        bcs fpk_nx
        lda fwn,x               ; (in the context or in ctxo)
        cpy fcur
        beq +
        lda ctxo + fwn - jdesc,x
+       cmp #0                  ; (no share)
        bne fpk_ok
fpk_nx  iny
        cpy fjobs
        bcc -
        rts                     ; (C = 1)
fpk_ok  tya
        jsr fswap
        clc
        rts
; fany: C = 0 if a job has units left. Keeps X
fany    ldy #0
-       jsr fhas
        bcc +
        iny
        cpy fjobs
        bcc -
+       rts
; fhas: C = 0 if job Y has units to hand out (from the context or ctxo). Keeps X and Y
fhas    cpy fcur
        bne +
        lda fnext
        cmp junits
        rts
+       lda ctxo + fnext - jdesc
        cmp ctxo + junits - jdesc
        rts

; ff_step: one step of a free frame (wf_service). Out: C = 1 when the frame is complete
ff_step
        .if WFF_TIMEOUT
        lda w_pending           ; already acknowledged: don't send a second READ
        beq +
        ldx fx
        jsr ffr_resume
        clc
        rts
+
        .endif
        lda #CLOCK_ATN_HI
        sta x_atnhi
        ldx #0                  ; a node whose results wait: read them, it gets its next run
ffs_rd  lda fnst,x
        cmp #FN_READY
        bne ffs_rn
        lda fjob,x              ; its run's job
        jsr fswap
        jsr ff_read
        clc
        rts
ffs_rn  inx
        cpx wf_nnodes
        bne ffs_rd
        jsr fany                ; units left: start an idle node
        bcs ffs_cen
        ldx #0
-       lda fnst,x              ; (an idle node that had a run gets the run only)
        bne +
        jsr fpick
        bcs +                   ; (none that it takes part in)
        jsr ff_give
        bcc +                   ; not started: on to the census
        clc
        rts
+       inx
        cpx wf_nnodes
        bne -
ffs_cen ldx #0                  ; a node computes: ask who is done
-       lda fnst,x
        bne ff_census
        inx
        cpx wf_nnodes
        bne -
        jsr fany                ; nothing computes: units left (no node took a START yet), try
        bcs +                   ; again at the next call
        clc
        rts
+       lda #0                  ; the first job in the context again
        jsr fswap
        lda #FC_EXIT            ; nothing computes, nothing waits: the frame is complete
        jsr fmark
        ldy #1
        jsr delayms
        lda #FS_IDLE
        sta fstate
        inc fdone
        sec
        rts

ff_census
        #fpin 3
        inc fstat
        lda #FC_CENSUS
        jsr fmark
        lda #1
        sta fcnone
        lda #0
        sta zt0                 ; slot
fc_slot jsr fpoll
        bcc fc_next
        ldx #0                  ; the node in this slot has its results ready
fc_find lda wf_ndev,x
        sec
        sbc #8
        cmp zt0
        beq fc_hit
        inx
        cpx wf_nnodes
        bne fc_find
        beq fc_next
fc_hit  lda fnst,x
        beq fc_next             ; (a node with no run cannot answer)
        lda #FN_READY
        sta fnst,x
        lda #0
        sta fcnone
fc_next inc zt0
        lda zt0
        cmp #WFP_MAXNODES
        bne fc_slot
        #fpout 3
        clc
        rts

; ff_size: node X's next run: ceil(left * weight / (2 * weights)) between fcmin and fcmax, at
; most what is left; into ffirst and fcnt, fnext moved on. Out: A = its count (0: no units
; left), fx = X; keeps X
ff_size #fpin 4
        stx fx
        lda fnext
        cmp junits
        bcc +
        lda #0
        sta fcnt,x
        #fpout 4
        rts
+       lda junits              ; the units left * share / 256, rounded up
        sec
        sbc fnext
        sta mula
        sta fleft
        lda fwn,x
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        lda prod
        cmp #1                  ; C = a remainder
        lda prod + 1
        adc #0
        sta quot
        lda #0
        sta quot + 1
        lda quot
        cmp fcmin
        bcs +
        lda fcmin
+       cmp fcmax
        bcc +
fz_max  lda fcmax
+       cmp fleft
        bcc +
        lda fleft
+       ldx fx
        sta fcnt,x
        lda fnext
        sta ffirst,x
        clc
        adc fcnt,x
        sta fnext
        #fpout 4
        lda fcnt,x
        rts

; ff_give: START node X on its first run of the frame, with the frame and its parameters. Keeps X
ff_give jsr ff_size
        bne +
        clc                     ; C = 1: started
        rts
+       inc fstat + 2
        lda wf_ndev,x
        sec
        sbc #8
        ora #FC_START
        ldy fpar,x
        beq +
        ora #FC_CACHED          ; it has this frame's parameters: the run only
+       jsr fmark
        jsr fpoll
        ldx fx
        bcs +
        inc fstat + 3
        lda fnext               ; no ack: not listening yet; the units go back, try again later
        sec
        sbc fcnt,x
        sta fnext
        clc
        rts
+       lda ffirst,x
        jsr fbyte
        ldx fx
        lda fcnt,x
        jsr fbyte
        ldx fx
        lda fpar,x
        bne ffg_on
        lda jbytes              ; the job: bytes per unit, layout, parameter bytes, units and
        jsr fbyte               ; bytes in a full block
        lda jlayout
        jsr fbyte
        lda jparams
        jsr fbyte
        lda jper
        jsr fbyte
        lda jfull
        jsr fbyte
        lda fblock              ; frame number and parameters
        sta zptr
        lda fblock + 1
        sta zptr + 1
        lda jparams
        clc
        adc #2
        sta zt0
        ldy #0
-       lda (zptr),y
        jsr fbyte
        iny
        cpy zt0
        bne -
ffg_on  ldx fx
        lda #1
        sta fpar,x
        lda fcur
        sta fjob,x
        lda #FN_BUSY
        sta fnst,x
        sec
        rts

; ff_read: node X's results into their place, then its next run. Keeps X
ff_read #fpin 0
        stx fx
        inc fstat + 1
        lda wf_ndev,x
        sec
        sbc #8
        ora #FC_READ
        jsr fmark
        jsr fpoll
        ldx fx
        bcs +
        inc fstat + 3
        lda #FN_BUSY            ; no ack: ask again later
        sta fnst,x
        #fpout 0
        rts
+       .if WFF_TIMEOUT
ffr_resume
        jsr w_sender
        bcs +
        rts
+
        .endif
        lda jflags
        and #WF_JF_VARLEN
        beq ffr_fix
        .if !WFF_TIMEOUT
-       bit CIA2_PRA            ; variable length: the node's sender is ready
        bpl -
        .endif
        bit fsafe
        bmi ffr_vs
        ldx #XG_G1              ; Krill's 2bit+ATN: the go edge, the length, then the rest
-       dex
        bne -
        lda #CLOCK_ATN_LO
        sta CIA2_DDRA
        ldx #XG_G2
-       dex
        bne -
        lda #<(flen - 255)
        sta xb_store + 1
        lda #>(flen - 255)
        sta xb_store + 2
        ldy #254
        jsr x_block
        ldy flen
        beq ffr_vp              ; (that was the final edge)
        sta rsave
        clc
        lda #<stage
        adc flen
        sta xb_store + 1
        lda #(>stage) - 1
        adc #0
        sta xb_store + 2
        lda #0
        sec
        sbc flen
        tay
        lda rsave
        jsr x_cont
        jmp ffr_vp
ffr_vs  jsr frecvv
ffr_vp  jsr fplace
        jmp ffr_next
ffr_fix bit fsafe
        bpl ffr_fast
        lda fcnt,x              ; SAFE: the run's bytes into the staging page, then in place
        jsr mul8
        sta flen
        .if !WFF_TIMEOUT
-       bit CIA2_PRA            ; the node's sender is ready
        bpl -
        .endif
        jsr frecv
        jsr fplace
        jmp ffr_next
ffr_fast
        lda ffirst,x            ; the run: from its first unit, nothing to jump over
        sta nu,x
        sta mula
        lda fcnt,x
        sta nl,x
        sta nrun,x
        sta nrem,x
        sta fleft
        lda #0
        sta ntleft,x
        sta njumplo,x
        sta njumphi,x
        lda jbytes
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        ldx fx
        clc
        lda prod
        adc jdest
        sta nptrlo,x
        lda prod + 1
        adc jdest + 1
        sta nptrhi,x
        .if !WFF_TIMEOUT
-       bit CIA2_PRA            ; the node's send loop is ready
        bpl -
        .endif
        #fpin 1
frd_blk lda fleft               ; the next block: a full one or the rest
        cmp jper
        bcc +
        lda jper
+       sta pun
        jsr mul8
        sta plen
        lda fx
        sta pnode
        lda #0
        sta fidx
        jsr rblocka
        lda fleft
        sec
        sbc pun
        sta fleft
        bne frd_blk
        #fpout 1
ffr_next
        ldx fx
        lda fcnt,x
        clc
        adc fgot
        sta fgot
        cmp junits
        bcc +
        ldy fcur                ; every result of this job is in
        lda tbit,y
        ora wf_jdone
        sta wf_jdone
+       jsr ff_size             ; the next run, straight away
        .if FLOG == 2
        pha
        lda #$ee
        jsr flogb
        pla
        jsr flogb
        pha
        lda fcur
        jsr flogb
        pla
        .endif
        jsr fbyte
        ldx fx
        lda fcnt,x
        beq +
        lda ffirst,x
        jsr fbyte
        ldx fx
        lda #FN_BUSY
        sta fnst,x
        #fpout 0
        rts
+       lda #FN_IDLE
        sta fnst,x
        #fpout 0
        rts

; fmark: the marker, then header A and its complement, one bit per ATN edge on CLK
        .endif                  ; (WFF_FREEJOBS)
fmark   sta fhdr
        .if FLOG
        jsr flogb
        .if FLOG == 2           ; and the time: CIA 2 timer B low, timer A high and low
        pha
        lda $dd06
        jsr flogb
        lda $dd05
        jsr flogb
        lda $dd04
        jsr flogb
        pla
        .endif
        .endif
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        ldx #6
-       lda #DDRA_CLEAR & ~SER_CLK_OUT
        sta CIA2_DDRA
        .fill FNOPS, $ea
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        .fill FNOPS, $ea
        dex
        bne -
fmark_hdr                       ; (disk.inc dk_mark: after a slow marker)
        lda fhdr
        jsr fbyte
        lda fhdr
        eor #$ff
        jsr fbyte
        ldx #12                 ; the nodes decode the header
-       dex
        bne -
        rts

; fbyte: A to the listening nodes, two bits per ATN edge (DATA, then CLK; asserted = 1), LSB
; first; ends with ATN asserted, CLK and DATA released. Keeps Y
fbyte   bit fsafe
        bmi fbyte_s
fbyte_f sta fbits
        ldx #2
-       lda #CLOCK_ATN_LO       ; ATN released
        lsr fbits
        bcc +
        eor #SER_DATA_OUT
+       lsr fbits
        bcc +
        eor #SER_CLK_OUT
+       sta CIA2_DDRA
        .fill FNOPS, $ea
        lda #DDRA_CLEAR         ; ATN asserted
        lsr fbits
        bcc +
        eor #SER_DATA_OUT
+       lsr fbits
        bcc +
        eor #SER_CLK_OUT
+       sta CIA2_DDRA
        .fill FNOPS, $ea
        dex
        bne -
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; fpoll: CLK asserted, read DATA (a node acks by pulling it), CLK released. Out: C = 1 on an ack
fpoll   lda #DDRA_CLEAR & ~SER_CLK_OUT
        sta CIA2_DDRA
        ldx #5
-       dex
        bne -
        lda CIA2_PRA
        eor #SER_DATA_IN
        sta fack
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        ldx #4
-       dex
        bne -
        lda fack
        asl                     ; C = DATA was asserted
        .if FLOG
        php
        lda #$f0
        adc #0
        jsr flogb
        plp
        .endif
        rts


; fbyte_s: A to the listening nodes with SAFE transfers: two bits per pair of ATN edges, on DATA
; and CLK while ATN is asserted, MSB first (free.inc). Keeps Y
fbyte_s sta fbits
        ldx #4
-       lda #CLOCK_ATN_LO       ; ATN released: the nodes take the last bits in
        sta CIA2_DDRA
        .fill FSN1, $ea
        lda #DDRA_CLEAR         ; ATN asserted, with two bits
        asl fbits
        bcc +
        eor #SER_DATA_OUT
+       asl fbits
        bcc +
        eor #SER_CLK_OUT
+       sta CIA2_DDRA
        .fill FSN2, $ea         ; the nodes read them
        dex
        bne -
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; fr_get: a byte from the addressed node with SAFE transfers: per pair of ATN edges the node puts
; two bits out while ATN is released, the C64 reads them while it is asserted (DATA, then CLK, MSB
; first, a pulled line for a 1). Out: A. Keeps Y
        .if WFF_FREEJOBS       ; (free mode itself, not its wire helpers)
fr_get  ldx #4
fr_pair lda #CLOCK_ATN_LO       ; released: the node sets its two bits
        sta CIA2_DDRA
        .fill FRN1, $ea
        lda #DDRA_CLEAR         ; asserted
        sta CIA2_DDRA
        nop
        nop
        lda CIA2_PRA            ; bit 7 DATA, bit 6 CLK
        asl
        rol facc
        asl
        rol facc
        dex
        bne fr_pair
        lda facc
        eor #$ff
        rts

; frecv: flen bytes into the staging page, then a last pair for the node to release its lines;
; frecvv: the length first (into flen), then the bytes
frecvv  jsr fr_get
        sta flen
frecv   ldy #0
-       cpy flen
        beq +
        jsr fr_get
        sta stage,y
        iny
        bne -
+       lda #CLOCK_ATN_LO       ; the end: the node releases its lines
        sta CIA2_DDRA
        .fill FRN1, $ea
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; fplace: node fx's run, fcnt units from ffirst in the staging page, into its place by the layout
fplace  ldx fx
        lda ffirst,x
        sta fpu
        lda fcnt,x
        sta fleft
        ldy jlayout
        .if WFF_COLS
        cpy #WF_CHARCOL
        bne +
        jmp fp_chc
+
        .endif
        cpy #WF_RUNS
        bne +
        jmp fp_run
+       cpy #0
        beq fp_lin
        .if WFF_COLS
        dey
        beq fp_col
        .endif
        lda #0                  ; WF_TABLE: unit by unit to the address in its entry
        sta fpo
fp_tab  lda fpu
        asl
        sta zptr2
        lda #0
        rol
        sta zptr2 + 1
        clc
        lda zptr2
        adc jdest
        sta zptr2
        lda zptr2 + 1
        adc jdest + 1
        sta zptr2 + 1
        ldy #0
        lda (zptr2),y
        sta zptr
        iny
        lda (zptr2),y
        sta zptr + 1
        ldx fpo
        ldy #0
-       lda stage,x
        sta (zptr),y
        inx
        iny
        cpy jbytes
        bne -
        stx fpo
        inc fpu
        dec fleft
        bne fp_tab
        rts
        .if WFF_COLS
fp_col  ldy #0                  ; WF_COLUMNS: the column copy code, unit by unit
-       ldx fpu
        jsr colcode
        tya
        clc
        adc jbytes
        tay
        inc fpu
        dec fleft
        bne -
        rts
        .endif
fp_lin  lda fpu                 ; WF_LINEAR: dest + first * bytes
        sta mula
        lda jbytes
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        clc
        lda prod
        adc jdest
        sta zptr
        lda prod + 1
        adc jdest + 1
        sta zptr + 1
        ldy #0
-       lda stage,y
        sta (zptr),y
        iny
        cpy flen
        bne -
        rts


        .if WFF_COLS
; fp_chc: WF_CHARCOL, unit u = screen column u: $80 + n when its top n rows take the fill codes,
; then its other rows' codes, through genchc's code. In: fpu, fleft
fp_chc  ldy #0                  ; Y: the stream
ch_unit ldx fpu                 ; the column
        lda stage,y
        bpl ch_code
        iny
        and #$7f                ; n fill rows
        sta zt0
        asl                     ; the codes from row n: chcdb + 7 n
        asl
        asl
        sec
        sbc zt0
        clc
        adc chcdb
        sta fcont
        lda chcdb + 1
        adc #0
        sta fcont + 1
        lda jbytes              ; the fill rows n - 1 .. 0: colcode + 6 (rows - n)
        sec
        sbc zt0
        sta zt1
        asl
        adc zt1
        asl
        clc
        adc #<colcode
        sta fsky
        lda #>colcode
        adc #0
        sta fsky + 1
        jsr ch_sky
        jmp ch_next
ch_code jsr ch_cdb
ch_next inc fpu
        dec fleft
        bne ch_unit
        rts
ch_sky  jmp (fsky)
ch_cdb  jmp (chcdb)

; fp_run: WF_RUNS, changed only: records of n (1-255), the offset from the destination (word),
; then n bytes, to the end of the run's stream
        .endif
fp_run  ldy #0
ru_rec  cpy flen
        beq ru_end
        lda stage,y             ; n
        tax
        iny
        clc
        lda stage,y             ; dest + offset
        adc jdest
        sta zptr
        iny
        lda stage,y
        adc jdest + 1
        sta zptr + 1
        iny
        sty zt0                 ; less Y, so that (zptr),y is the destination
        sec
        lda zptr
        sbc zt0
        sta zptr
        bcs +
        dec zptr + 1
+
-       lda stage,y
        sta (zptr),y
        iny
        dex
        bne -
        jmp ru_rec
ru_end  rts

        .if WFF_COLS
; genchc: WF_CHARCOL's code in colcode, for jbytes rows: the fill rows from the last up (lda fill
; + r, sta dest + r * stride,x), jmp (fcont), then at chcdb the code rows from the first (lda
; stage,y, iny, sta dest + r * stride,x), rts
genchc  lda jdest
        sta ghdest
        lda jdest + 1
        sta ghdest + 1
        lda #1
        sta ghok
        lda #<colcode
        sta zptr2
        lda #>colcode
        sta zptr2 + 1
        ldx jbytes              ; the last row: dest + (rows - 1) * stride, fill + rows - 1
        dex
        stx mula
        lda jstride
        sta mulb
        lda #0
        sta mulb + 1
        jsr mul8x16
        clc
        lda prod
        adc jdest
        sta zt0
        lda prod + 1
        adc jdest + 1
        sta zt1
        clc
        lda jfill
        adc mula
        sta fsky
        lda jfill + 1
        adc #0
        sta fsky + 1
        ldx jbytes
gh_sky  lda #$ad                ; lda fill + r
        jsr gh_put
        lda fsky
        jsr gh_put
        lda fsky + 1
        jsr gh_put
        lda #$9d                ; sta dest + r * stride,x
        jsr gh_put
        lda zt0
        jsr gh_put
        lda zt1
        jsr gh_put
        sec                     ; the row above
        lda zt0
        sbc jstride
        sta zt0
        bcs +
        dec zt1
+       lda fsky
        bne +
        dec fsky + 1
+       dec fsky
        dex
        bne gh_sky
        lda #$6c                ; jmp (fcont)
        jsr gh_put
        lda #<fcont
        jsr gh_put
        lda #>fcont
        jsr gh_put
        lda zptr2
        sta chcdb
        lda zptr2 + 1
        sta chcdb + 1
        lda jdest
        sta zt0
        lda jdest + 1
        sta zt1
        ldx jbytes
gh_code lda #$b9                ; lda stage,y
        jsr gh_put
        lda #<stage
        jsr gh_put
        lda #>stage
        jsr gh_put
        lda #$c8                ; iny
        jsr gh_put
        lda #$9d                ; sta dest + r * stride,x
        jsr gh_put
        lda zt0
        jsr gh_put
        lda zt1
        jsr gh_put
        clc
        lda zt0
        adc jstride
        sta zt0
        bcc +
        inc zt1
+       dex
        bne gh_code
        lda #$60                ; rts
gh_put  ldy #0
        sta (zptr2),y
        inc zptr2
        bne +
        inc zptr2 + 1
+       rts

; ghpatch: WF_CHARCOL's code for a new destination: the stores' operands moved by jdest - ghdest
; (genchc's code is kept: same rows, stride and fill)
ghpatch sec
        lda jdest
        sbc ghdest
        sta zt0
        lda jdest + 1
        sbc ghdest + 1
        sta zt1
        lda jdest
        sta ghdest
        lda jdest + 1
        sta ghdest + 1
        lda #<(colcode + 4)     ; the fill rows: lda fill + r, sta dest + r * stride,x
        sta zptr2
        lda #>(colcode + 4)
        sta zptr2 + 1
        ldx jbytes
        lda #6
        jsr ghp_rows
        lda #4                  ; jmp (fcont), then the code rows: lda stage,y, iny, sta dest,x
        jsr ghp_skip
        ldx jbytes
        lda #7
ghp_rows sta zcnt               ; X operands, each A bytes after the one before
-       ldy #0
        clc
        lda (zptr2),y
        adc zt0
        sta (zptr2),y
        iny
        lda (zptr2),y
        adc zt1
        sta (zptr2),y
        lda zcnt
        jsr ghp_skip
        dex
        bne -
        rts
ghp_skip clc
        adc zptr2
        sta zptr2
        bcc +
        inc zptr2 + 1
+       rts
        .else
genchc  rts
ghpatch rts
        .endif
        .endif                  ; (WFF_FREEJOBS)
ghok    .byte 0                 ; colcode holds genchc's code for the job's rows, stride and fill
ghdest  .word 0                 ; ... with this destination

; fupnl: the non-linear image at A/X (per region its length, address and bytes; a zero length
; ends it) to the nodes in kmask, by command bytes
fupnl   sta zptr2
        stx zptr2 + 1
fu_rec  ldy #0
        lda (zptr2),y
        sta zcnt
        iny
        lda (zptr2),y
        sta zcnt + 1
        ora zcnt
        beq fu_done
        jsr x_ready
        lda #WFP_UPLOAD
        jsr x_send
        lda kmask
        jsr x_send
        ldy #2
        lda (zptr2),y
        jsr x_send
        iny
        lda (zptr2),y
        jsr x_send
        jsr sendlen
        clc
        lda zptr2
        adc #4
        sta zptr2
        bcc +
        inc zptr2 + 1
+       jsr sendmem
        jmp fu_rec
fu_done rts

; fpimg: Y = an entry of the free mode package's header (FP_*); out: A/X = that image's address
        .if WFF_FREEJOBS       ; (free mode itself, not its wire helpers)
fpimg   lda fpkg
        sta zptr2
        lda fpkg + 1
        sta zptr2 + 1
        lda (zptr2),y
        clc
        adc fpkg
        pha
        iny
        lda (zptr2),y
        adc fpkg + 1
        tax
        pla
        rts

; f41fix: after free mode on the 1541 family, its core's own code back (src/drive/free41.s)
f41fix  lda f41sw
        beq ++
        lda #0
        sta f41sw
        lda #$ff
        sta nmrole
        lda #1 << WF_1541
        jsr nodemask
        beq +
        sta kmask
        ldy #FP_R41
        jsr fpimg
        jsr fupnl
+       lda #1 << WF_1570 | 1 << WF_1571
        jsr nodemask
        beq +
        sta kmask
        ldy #FP_R71
        jsr fpimg
        jsr fupnl
+       rts

; dk_big: wf_kernel with WF_KS_BIG81: the free mode core (src/drive/freecore81.s) in place of
; the lockstep core on every node, once: its image and copier from the package named at kernel
; set +1 through the broadcast receiver to $0400, then WFP_CALL the copier. Out: zt1 = the first
; record's offset; C = 1, A = WF_ERR_STATE unless every node is a 1581 and the broadcast is on
dkb_bad lda #WF_ERR_STATE
        sec
        rts
dk_big  jsr all81
        bcc dkb_bad
        lda kfast
        beq dkb_bad
        lda fbigk
        bne dkb_ok
        ldy #1
        lda (zptr),y
        sta fpkg
        iny
        lda (zptr),y
        sta fpkg + 1
        ldy #FP_BIG81
        jsr fpimg               ; one region: length, address, bytes
        sta zptr2
        stx zptr2 + 1
        ldy #0
        lda (zptr2),y
        sta zcnt
        iny
        lda (zptr2),y
        sta zcnt + 1
        clc
        lda zptr2
        adc #4
        sta bcsrc
        lda zptr2 + 1
        adc #0
        sta bcsrc + 1
        ldy #2
        lda (zptr2),y
        pha
        iny
        lda (zptr2),y
        sta zptr2 + 1
        pla
        sta zptr2
        lda #<WFP_BCAST81
        sta bclib
        lda #>WFP_BCAST81
        sta bclib + 1
        lda #$ff
        sta bcmask
        jsr bc_send
        jsr x_ready
        lda #WFP_CALL
        jsr x_send
        lda #<BIGCOPY
        jsr x_send
        lda #>BIGCOPY
        jsr x_send
        jsr x_end
        lda #0                  ; (a job sent to the other core is gone with it)
        sta jok
        lda #1
        sta fbigk
dkb_ok  lda #3
        sta zt1
        clc
        rts

        .endif                  ; (WFF_FREEJOBS)
        .endif                  ; (WFF_FREE)
        .if !WFF_FREEJOBS && !WFF_DISKONLY
dk_big  lda #WF_ERR_STATE       ; (built without free mode: no big kernels)
        sec
        rts
ff_job  jmp jb_bad              ; (built without free mode: WF_FREE jobs are refused)
ff_frame = wf_join8_
wf_job2_ = wf_join8_
ff_step = wf_join8_
f41fix  rts
genchc  rts
ghpatch rts
        .endif
        .if !WFF_FREE
ghok    .byte 0
        .endif
; =================================================================================================
; wf_dest: a new destination for the job (another screen buffer, for example); wf_dest2: for the
; second job (wf_job2). In: X/Y. Between frames. Out: C = 1, A = WF_ERR_STATE during a frame or
; without a job (wf_dest2: without a second one), WF_ERR_NODRIVE without installed nodes.
wf_dest2_
        .if WFF_FREEJOBS
        lda wf_nnodes
        beq dd_none
        lda fjobs
        cmp #2
        bne dd_st
        lda fstate
        bne dd_st
        lda #1
        jsr fswap
        jsr dd_set
        lda #0
        jsr fswap
        clc
        rts
        .endif
dd_st   lda #WF_ERR_STATE
        sec
        rts
dd_none lda #WF_ERR_NODRIVE
        sec
        rts
wf_dest_
        lda wf_nnodes           ; the zero-based loop in dd_set needs at least one node
        beq dd_none
        lda fstate
        bne dd_st
        lda jok                 ; (no job, or a refused one: its layout may not fit the code
                                ; buffers)
        beq dd_st
        .if WFF_FREEJOBS
        lda #0                  ; (the first job's destination)
        jsr fswap
        .endif
dd_set  sec                     ; the move: new - old destination
        txa
        sbc jdest
        sta zt0
        tya
        sbc jdest + 1
        sta zt1
        stx jdest
        sty jdest + 1
        .if WFF_COLS
        lda jlayout
        cmp #WF_COLUMNS
        bne +
        jsr gencol
        jmp dt_ok
+       cmp #WF_CHARCOL
        bne +
        lda ghok                ; the job's code is there: only its destination moves
        beq dd_gen
        jsr ghpatch
        jmp dt_ok
dd_gen  jsr genchc
        jmp dt_ok
+
        .endif
        lda jfree               ; lockstep WF_LINEAR: the nodes' first places move with it (the
        bne dt_ok               ; blocks stay as wf_job planned them)
        ldx #0
-       clc
        lda nbaselo,x
        adc zt0
        sta nbaselo,x
        lda nbasehi,x
        adc zt1
        sta nbasehi,x
        inx
        cpx wf_nnodes
        bne -
        lda pfast
        beq dt_ok
        ldx #0
-       clc
        lda pdlo,x
        adc zt0
        sta pdlo,x
        lda pdhi,x
        adc zt1
        sta pdhi,x
        inx
        cpx nplan
        bne -
        .if WFF_EOR
        jsr xe_prep
        .endif
dt_ok   clc
        rts

; =================================================================================================
; wf_frame: starts a frame. In: X/Y = frame block: +0 frame number (word), +2 the job's
; parameter bytes. Out: C = 1, A = WF_ERR_STATE while a frame is still being received, or without
; a job that wf_job accepted.
wf_frame_
        lda fstate
        bne fr_no
        lda jok                 ; no job, or wf_job refused it: its plan is not to be used
        bne +
fr_no   lda #WF_ERR_STATE
        sec
        rts
+
        .if WFF_FREE
        .if WFF_FREEJOBS || WFF_TIMEOUT
        lda #0                  ; (the first job in the context)
        .endif
        .if WFF_TIMEOUT
        sta w_pending           ; (a new frame resumes no read of an earlier one)
        .endif
        .if WFF_FREEJOBS
        jsr fswap
        .endif
        .endif
        stx fblock
        sty fblock + 1
        .if WFF_STREAM
        lda jmode
        cmp #WF_STREAM
        bne +
        jmp ss_prime
+
        .endif
        .if WFF_DISK
        lda jmode
        cmp #WF_DISK
        bne +
        jmp dk_prime
+
        .endif
        .if WFF_DISKONLY        ; (no other jobs or frames in a diskonly build)
        jmp jb_bad
        .else
        lda jfree
        beq +
        jmp ff_frame
+       jsr balance             ; a measured job may be resplit first
        lda fblock
        sta zptr
        lda fblock + 1
        sta zptr + 1
        jsr x_ready
        lda jparams
        clc
        adc #2
        sta zt0                 ; end of the frame block
        .if !FRAME_SAFE_FORCE
        bit x81
        bmi fr_fast
        .endif
        lda #WFP_FRAME
        jsr x_send
        ldy #0
-       lda (zptr),y            ; frame number, then the parameters
        jsr x_framebyte
        iny
        cpy zt0
        bne -
        jmp fr_end
; Every node a 1581: compact FRAMEF, decoded while receiving.
; Match core1581.s: edge intervals 20/21/20, next byte 33 C64 cycles.
        .endif                  ; (WFF_DISKONLY)
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
fr_fast lda #WFP_FRAMEF
        jsr x_send
        ldx #8
-       dex
        bne -
        ldy #0
fr_byte lda (zptr),y
        and #$0f
        tax
        lda ffe0,x
        sta CIA2_DDRA
        lda ffe1,x
        .fill 6, $ea
        sta CIA2_DDRA
        lda (zptr),y
        alr #$f0
        tax
        lda ffeh,x
        nop
        nop
        sta CIA2_DDRA
        lda ffeh + 1,x
        .fill 6, $ea
        sta CIA2_DDRA
        .fill 4, $ea
        iny
        cpy zt0
        bne fr_byte
fr_end  jsr x_end
        jsr x_signal
        lda pfast               ; a cached plan: one block a node, no placement state for a whole
        sta pnst                ; block (rblock); a bounded call (wf_rxlimit) sets it up first
        bne fr_nst
        jsr frnod
fr_nst  lda #0
        sta fidx
        sta ractive
        lda jflags              ; WF_JF_IDLE: a pulse before the gather (dsv_step)
        and #WF_JF_IDLE
        sta fwake
        lda #FS_WAIT
        sta fstate
        clc
        rts

; frnod: every node's first run, its units and its time to come
frnod   ldx #0
-       lda nfirst,x
        sta nu,x
        lda nbaselo,x
        sta nptrlo,x
        lda nbasehi,x
        sta nptrhi,x
        jsr runlen
        lda ncount,x
        sta nrem,x
        lda jtime
        asl
        sta ntleft,x
        inx
        cpx wf_nnodes
        bne -
        rts

; wf_service: receives at most wf_rxlimit bytes of the next block when ready.
; Zero receives the rest of the ready pass. Out: C = 1 when the frame is complete.
; wf_poll: wf_service for an interrupt handler that runs with interrupts enabled (a raster
; chain's tick after its player: tools/raster.py poll=True): one step of the frame, unless none
; runs or the main program is inside wf_service (or another call that changes the frame). The
; handler saves the registers. A census that finds no node ready makes the next wf_pollcen polls
; return at once, so a poll costs little while the nodes compute
        .endif                  ; (!WFF_DISKONLY)
wf_poll_
        lda fbusy
        bne dpl_out
        lda fstate
        beq dpl_out
        lda fpwait
        beq +
        dec fpwait
dpl_out rts
+       sta fcnone              ; (A = 0)
        jsr wf_service_
        lda fcnone              ; a census found no node ready: wait
        beq dpl_out
        lda wf_pollcen
        sta fpwait
        rts
fpwait  .byte 0                 ; polls left before wf_poll serves again
fcnone  .byte 0                 ; the last step was a census that found no node ready
fbusy   .byte 0                 ; wf_service runs (wf_poll leaves it alone)

; the calls that change the frame's state, guarded against wf_poll
gd_job  inc fbusy
        lda fstate              ; keep both job contexts intact while wf_poll is excluded
        bne gd_busy
        jsr wf_job_
        bcs gdout
        inc jok                 ; accepted (keeps C)
        jmp gdout
gd_frame inc fbusy
        .if WFF_STATS
        jsr st_mark
        jsr wf_frame_
        php                     ; (keep wf_frame's A and C)
        pha
        lda jmode               ; a stream job's wf_frame only primes: its frames are timed from
        cmp #WF_STREAM          ; wf_stream_next
        beq +
        pla
        plp
        jsr st_begin            ; (keeps A and C)
        jmp gdout
+       pla
        plp
        .else
        jsr wf_frame_
        .endif
        jmp gdout
gd_dest inc fbusy
        jsr wf_dest_
        jmp gdout
gd_job2 inc fbusy
        jsr wf_job2_            ; checks fstate before exchanging the two contexts
        jmp gdout
gd_busy lda #WF_ERR_STATE
        sec
        bcs gdout               ; always, restoring fbusy and preserving carry
gd_dest2 inc fbusy
        jsr wf_dest2_
        jmp gdout
gd_snext
        .if WFF_STREAM
        inc fbusy
        .if WFF_STATS
        jsr st_mark
        jsr ss_next
        jsr st_begin
        .else
        jsr ss_next
        .endif
        jmp gdout
        .else
        jmp wf_join8_
        .endif
gdout   php
        dec fbusy
        plp
        rts

wf_service_
        inc fbusy
        .if WFF_STATS
        jsr st_call0
        jsr dsv_step
        jsr st_call1
        .else
        jsr dsv_step
        .endif
        dec fbusy               ; (keeps C)
        rts

        .if WFF_STATS
; ---- wf_stats (feature 'stats', docs/c64-api.md#wf_stats) ------------------------------------------
; Every frame is timed with CIA 2's timer A counting cycles and timer B counting its underflows (a
; 32-bit down counter, of which 24 bits are used: up to 16.7 million cycles a frame; their NMIs
; off). A frame runs from the start of the wf_frame (or wf_stream_next) call that started it to the
; end of the wf_service call that completed it. Out: X/Y = the record of the last complete frame
; (st_out), C = 0.
wf_stats_
        ldx #<st_out
        ldy #>st_out
        clc
        rts

; st_now: CIA 2's count, the low 24 bits, into st_n (read until timer A's high byte and timer B's
; low byte are the same before and after: no borrow between the reads). Uses A
st_now  lda $dd06
        sta st_n + 2
        lda $dd05
        sta st_n + 1
        lda $dd04
        sta st_n
        lda $dd05
        cmp st_n + 1
        bne st_now
        lda $dd06
        cmp st_n + 2
        bne st_now
        rts

; st_mark: before wf_frame or wf_stream_next: the timers started (once), the time in st_m.
; Keeps X and Y (the call's frame block)
st_mark stx st_x
        sty st_y
        lda st_on
        bne +
        lda #$03                ; timers A and B: no NMI
        sta $dd0d
        lda #$ff
        sta $dd04
        sta $dd05
        sta $dd06
        sta $dd07
        lda #%01010001          ; B: count A's underflows, force load, start
        sta $dd0f
        lda #%00010001          ; A: continuous, force load, start
        sta $dd0e
        inc st_on
+       jsr st_now
        ldx #2
-       lda st_n,x
        sta st_m,x
        dex
        bpl -
        ldx st_x
        ldy st_y
        rts
st_x    .byte 0
st_y    .byte 0

; st_begin: after wf_frame or wf_stream_next (keeps A and C): when it started a frame, the
; frame's record starts at st_m, with the call's own time in it
st_begin
        php
        pha
        bcs sb_out              ; (refused: a frame still runs, its record stays)
        ldx #st_acc_end - st_acc - 1
        lda #0
-       sta st_acc,x
        dex
        bpl -
        ldx #2
-       lda st_m,x
        sta st_t0,x
        sta st_c0,x
        dex
        bpl -
        jsr st_in               ; the call's time: inside the framework
        lda #1
        sta st_run
sb_out  pla
        plp
        rts

; st_in: st_inside += now - st_c0; st_n = now
st_in   jsr st_now
        sec
        lda st_n
        sbc st_c0
        sta st_d
        lda st_n + 1
        sbc st_c0 + 1
        sta st_d + 1
        lda st_n + 2
        sbc st_c0 + 2
        sta st_d + 2            ; (the counter counts down: c0 - now; negated below)
        sec
        lda st_inside
        sbc st_d
        sta st_inside
        lda st_inside + 1
        sbc st_d + 1
        sta st_inside + 1
        lda st_inside + 2
        sbc st_d + 2
        sta st_inside + 2
        rts

; st_since: st_d = st_t0 - st_n (the time since the frame started; st_n read before)
st_since
        sec
        lda st_t0
        sbc st_n
        sta st_d
        lda st_t0 + 1
        sbc st_n + 1
        sta st_d + 1
        lda st_t0 + 2
        sbc st_n + 2
        sta st_d + 2
        rts

; st_call0: before a wf_service step: the time, the frame state, no census yet
st_call0
        lda st_run
        beq +
        jsr st_now
        ldx #2
-       lda st_n,x
        sta st_c0,x
        dex
        bpl -
        lda fstate
        sta st_fs
        lda #0
        sta fcnone
+       rts

; st_call1: after it (keeps A and C): the call's time and kind; C = 1 completes the record
st_call1
        php
        pha
        lda st_run
        bne +
        jmp sc_out
+       jsr st_in
        inc st_calls
        bne +
        inc st_calls + 1
+       lda st_fs               ; a wait: every node still computing (lockstep), or a census
        cmp #FS_WAIT            ; that found no node ready (free mode)
        bne sc_cen
        lda fstate
        cmp #FS_WAIT
        beq sc_wait
        lda st_ready + 2        ; lockstep: the first pass ready (the slowest node of it done)
        ora st_ready + 1
        ora st_ready
        bne sc_end
        sec                     ; the call's start: when the C64 found them ready
        lda st_t0
        sbc st_c0
        sta st_ready
        lda st_t0 + 1
        sbc st_c0 + 1
        sta st_ready + 1
        lda st_t0 + 2
        sbc st_c0 + 2
        sta st_ready + 2
        jmp sc_end
sc_cen  lda fcnone
        beq sc_end
sc_wait inc st_waits
        bne sc_end
        inc st_waits + 1
sc_end  pla
        pha
        tsx
        lda $0102,x             ; the P pushed by php: C = 1, the frame is complete
        lsr
        bcc sc_out
        jsr st_since            ; (st_n: st_in's)
        ldx #2
-       lda st_d,x
        sta st_frame,x
        dex
        bpl -
        ldx #st_acc_end - st_frame - 1
-       lda st_frame,x
        sta st_out,x
        dex
        bpl -
        inc st_count
        bne +
        inc st_count + 1
+       lda st_count
        sta st_out + 13
        lda st_count + 1
        sta st_out + 14
        lda #0
        sta st_run
sc_out  pla
        plp
        rts

st_on   .byte 0                 ; the timers run
st_run  .byte 0                 ; a frame is being timed
st_fs   .byte 0                 ; fstate before the step
st_n    .fill 3                 ; the time now
st_m    .fill 3                 ; at the start of wf_frame / wf_stream_next
st_t0   .fill 3                 ; the frame's start
st_c0   .fill 3                 ; the call's start
st_d    .fill 3
st_count .word 0                ; frames completed
st_acc                          ; the record being filled (the layout of st_out)
st_frame .fill 3                ; +0 the frame: from its start to the end of the call that completed
                                ; it
st_inside .fill 3               ; +3 inside wf_frame, wf_service and wf_poll during it
st_calls .word 0                ; +6 wf_service and wf_poll calls
st_waits .word 0                ; +8 calls that found every node still computing (lockstep), or
                                ;    whose census found no node ready (free mode)
st_ready .fill 3                ; +10 lockstep: when the first pass was ready (0: other modes)
st_acc_end
st_out  .fill 15                ; the last complete frame: as st_acc, then +13 frames completed
                                ; (word)
        .endif
dsv_step
        lda fstate
        bne +
        sec
        rts
+       .if WFF_STREAM
        cmp #FS_STREAM
        bne +
        jmp ss_step
+
        .endif
        .if WFF_DISK
        cmp #FS_DISK
        bne +
        jmp dk_step
+
        .endif
        .if WFF_DISKONLY        ; (no other jobs or frames in a diskonly build)
        sec
        rts
        .else
        cmp #FS_FREE
        bne +
        jmp ff_step
+       cmp #FS_WAIT
        bne +
        lda fwake               ; WF_JF_IDLE: the nodes' background work stops (once a frame)
        beq fw_no
        lda #0
        sta fwake
        bit x81                 ; a 1541-family node clears its ATN latch some 100 cycles after
        bmi fw_wk               ; the compute signal (core1541.s compute): the pulse after that
        ldx #50
-       dex
        bne -
        .endif                  ; (WFF_DISKONLY)
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
fw_wk   jsr x_wake              ; (a named label: the bne + above goes to the gather)
fw_no   bit CIA2_PRA            ; DATA released: every node of the pass is done
        bmi fw_db
fw_nd   clc
        rts
fw_db   lda wf_xdeb             ; wf_xdeb: DATA released for 9 reads 6 cycles apart, timed by the
        beq sv_go               ; marker's timer (free while a frame computes), so that nothing
        lda #$ff                ; between two reads (an interrupt, a badline, sprites past the
xd_tl   sta $dd04               ; slack) passes: a 2-bit exchange releases DATA for at most 33
xd_th   sta $dd05               ; microseconds, then holds it low for at least 19 (tools/xchggen.py)
        lda #%00011001          ; (one-shot, force load, start; as xm_t)
xd_c    sta $dd0e
        .rept XD_N
        bit CIA2_PRA
        bpl fw_nd
        .endrept
xd_rl   lda $dd04               ; the time: low byte, then high (a wrap of the low one shows there)
        sta xd_v
xd_rh   ldx $dd05
        cpx #$ff
        bne fw_nd
        cmp #XD_MIN
        bcc fw_nd               ; (too long: an interruption; the next call reads again)
sv_go   lda #FS_GATHER
        sta fstate
+       lda #CLOCK_ATN_HI
        sta x_atnhi
        lda jflags              ; WF_JF_VARLEN (lockstep): each block whole (no wf_rxlimit)
        and #WF_JF_VARLEN
        bne sv_full
        lda ractive
        ora wf_rxlimit
        beq sv_full
        lda pnst                ; a cached plan's placement state, for the bounded receive
        beq +
        jsr frnod
        lda #0
        sta pnst
+
        lda wf_rxlimit
        bne +
        lda #255
+       sta rbudget
        jsr rlimited
        bcc sv_more
        jmp sv_block_done
sv_full
        ldx fidx                ; the part's gate (wf_gate): it returns when the block may start
        lda plen,x
        jsr gate_j
        jsr rblocka
sv_block_done
        ldx fidx
        inx
        stx fidx
        lda pflg - 1,x
        bpl sv_next             ; the pass goes on
        cpx nplan
        bne +
        lda #FS_IDLE            ; the frame is complete
        sta fstate
        inc fdone               ; (for balance)
        jsr x_mark0             ; (WFP_JF_MARK: the marker starts)
        sec
        rts
+       jsr x_signal            ; the next pass computes
        lda #FS_WAIT
        sta fstate
sv_more clc
        rts
sv_next lda wf_rxlimit          ; bounded calls still return after one block
        bne sv_more
        jmp sv_full             ; every node of this pass is already ready

; wf_wait: wf_service until the frame is complete
        .endif                  ; (!WFF_DISKONLY)
wf_wait_
-       jsr wf_service_
        bcc -
        rts

        .if WFF_TIMEOUT
; A zero budget checks the frame without touching the bus. A timeout leaves the
; frame resumable. Exclude wf_poll while checking the state and spending the budget.
wf_wait_for_
        inc fbusy
        stx w_left
        sty w_left + 1
        lda fstate
        beq w_done
w_try   lda w_left
        bne w_step
        lda w_left + 1
        beq w_timeout
        dec w_left + 1
w_step  dec w_left
        jsr wf_service_
        bcc w_try
w_done  dec fbusy
        clc
        rts
w_timeout
        dec fbusy
        lda #WF_ERR_TIMEOUT
        sec
        rts
w_left  .word 0
        .if WFF_FREE
; A READ ack can arrive before DATA is released. Keep the node and cursor
; until it is ready, so a stopped sender cannot trap one service call.
w_sender
        ldy #0
-       bit CIA2_PRA
        bmi w_ready
        dey
        bne -
        iny
        sty w_pending
        clc
        rts
w_ready lda #0
        sta w_pending
        sec
        rts
w_pending .byte 0
        .endif
        .endif

        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
gate_j  jmp (wf_gate)
gate_none
        rts

; wf_gwait: a gate (wf_gate) that starts a block only at a raster line inside one of the two
; windows of wf_gwin (first and last line, words, 0-311; first > last: none) and, with wf_gtimer
; not 0, while CIA 1's timer A (high byte) is at least wf_gtimer's: its next underflow (a tune's
; interrupt) is that far. A part sets the windows to its quiet lines less a block's lines
gwait   lda $d012               ; the line, 9 bits (again if it changed meanwhile)
        ldx $d011
        cmp $d012
        bne gwait
        sta gw_l
        txa
        asl a
        lda #0
        rol a
        sta gw_l + 1
        ldx #0
gw_win  lda gw_l                ; first <= line
        cmp wf_gwin,x
        lda gw_l + 1
        sbc wf_gwin + 1,x
        bcc gw_next
        lda wf_gwin + 2,x       ; line <= last
        cmp gw_l
        lda wf_gwin + 3,x
        sbc gw_l + 1
        bcs gw_tune
gw_next inx
        inx
        inx
        inx
        cpx #8
        bne gw_win
        beq gwait               ; (always)
gw_tune lda wf_gtimer + 1
        beq gw_out
        cmp $dc05
        beq gw_out
        bcs gwait               ; the timer is nearer than that: wait
gw_out  rts
gw_l    .word 0

; rblock with WF_JF_ATOMIC: no interrupts inside the block (they come between blocks)
rblocka php
        lda jflags
        and #WF_JF_ATOMIC
        beq +
        sei
+       jsr rblock
        plp
        rts

; receive block fidx: its segments, the first with the go edge. A node's blocks carry its units in
; its run order, then the time's two bytes if the job is measured (the last block, or for one
; byte each the last two when a unit is one byte). Units never straddle blocks.
rblock  ldx fidx
        lda pfast
        bne rb_cached
        lda plen,x
        sta rbleft              ; bytes of the block not yet placed
        lda pun,x
        sta uin                 ; its units
        lda pnode,x
        sta rnode
        jsr nextseg
        lda #255
        sec
        sbc rlen
        tay                     ; Y = 255 - n
        jsr rb_start
rb_seg  ldx rbleft
        beq rb_done
        sta rsave               ; the next byte's first bit pair
        jsr nextseg
        lda #0
        sec
        sbc rlen
        tay                     ; Y = 256 - n
        lda rsave
        jsr x_cont
        jmp rb_seg
rb_done lda #0
        sta ractive
        .if WFF_COLS
        lda ucol                ; WF_COLUMNS: copy the block's units to their columns
        beq +
        ldy #0                  ; offset in the staging page
-       ldx rnode
        lda nu,x
        tax
        jsr colcode
        ldx rnode
        lda #1
        jsr adv
        tya
        clc
        adc jbytes
        tay
        dec ucol
        bne -
+
        .endif
        sec
        rts

rb_cached
        .if WFF_EOR
        bit xeor
        bpl +
        jmp rb_eor
+
        .endif
        lda jflags              ; WF_JF_VARLEN: a length byte, then that many bytes
        and #WF_JF_VARLEN
        bne rb_vlx
        lda wf_xloop + 1        ; a part's own fast loop (wf_xkind $80) for the whole block
        beq +
        bit wf_xkind
        bpl +
        lda pstart,x            ; wf_xdest: the place's low byte - $37 (pdlo + pstart + 1)
        sec
        adc pdlo,x
        sec
        sbc #$37
        sta wf_xdest
        jmp rb_xgo
+       lda pdlo,x
        sta xb_store + 1
        lda pdhi,x
        sta xb_store + 2
        ldy pstart,x
        ; No runtime placement state is needed after this node's only block.
rb_start
        ldx #XG_G1
        bit x81                 ; 1581s reach their send loop about 50 cycles after the last
        bpl +                   ; block's final edge, before this point
        ldx #4
+
-       dex
        bne -
        jsr x_pggo              ; (WF_JF_IDLE, one pass: the block's pulse), the go edge
        ldx #XG_G2
-       dex
        bne -
        jmp x_block

; rb_xgo: the go edge as rb_start, then a part's fast loop (wf_xloop, wf_xkind $80) for the
; whole block: it starts with the first byte's edge 1 (C = 1, as x_block's entry)
rb_xgo  ldx #XG_G1
        bit x81
        bpl +
        ldx #4
+
-       dex
        bne -
        jsr x_pggo
        ldx #XG_G2
-       dex
        bne -
        sec
        jmp (wf_xloop)

; rb_vlx: WF_JF_VARLEN through x_block (as rb_vl for the eor loop): the length n at the block's
; place, then n bytes after it; the rest of the place is left as it was
rb_vlx  lda pstart,x            ; the place: pdlo/hi + pstart + 1 (= destination + length - 256
        sec                     ; + 255 - length + 1)
        adc pdlo,x
        sta zptr2
        lda pdhi,x
        adc #0
        sta zptr2 + 1
        clc                     ; one byte: x_block stores at place + 1 - 256 + 255
        lda zptr2
        adc #1
        sta xb_store + 1
        lda zptr2 + 1
        sbc #0
        sta xb_store + 2
        ldy #254
        jsr rb_start            ; out: edge 1 of the next byte given (or the final edge), A its pair
        sta rsave
        ldy #0
        lda (zptr2),y           ; n
        beq vx_out              ; none: that edge was the final one
        sta zt0
        ldy wf_xloop + 1        ; a part's own fast loop: the n bytes from here
        beq vx_runs
        bit wf_xkind
        bpl vx_runs
        sta wf_xlen
        lda zptr2               ; wf_xdest: the bytes' place (after n) low byte - $37
        clc
        adc #(1 - $37) & $ff
        sta wf_xdest
        lda rsave
        jmp (wf_xloop)
vx_runs sec                     ; the n bytes: x_block's place + 1 + n - 256, Y = 256 - n
        adc zptr2
        sta xb_store + 1
        lda zptr2 + 1
        sbc #0
        sta xb_store + 2
        lda #0
        sec
        sbc zt0
        tay
        lda rsave
        jmp x_cont
vx_out  rts

; A limited call may stop inside a unit, segment or block. Preserve the first
; pair of the next byte across calls; only a new block gets a go edge. The
; drive sender and followers wait with ATN asserted between calls.
rlimited
        lda ractive
        bne rl_segment
        ldx fidx
        lda plen,x
        sta rbleft
        lda pun,x
        sta uin
        lda pnode,x
        sta rnode
        lda #1
        sta ractive
        sta rfirst
        lda #0
        sta rsegleft
rl_segment
        lda rsegleft
        bne rl_size
        jsr nextseg             ; logical placement advances once per full segment
        lda rlen
        sta rsegleft
rl_size
        cmp rbudget
        bcc +
        lda rbudget
+       sta rlen
        lda rbudget
        sec
        sbc rlen
        sta rbudget
        lda rsegleft
        sec
        sbc rlen
        sta rsegleft
        clc
        lda rdst
        adc rlen
        sta rdst
        sta xb_store+1
        lda rdst+1
        adc #0
        sta rdst+1
        sec
        sbc #1
        sta xb_store+2
        lda rfirst
        beq rl_continue
        lda #0
        sta rfirst
        lda #255
        sec
        sbc rlen
        tay
        ldx #XG_G1
-       dex
        bne -
        jsr x_pggo              ; (WF_JF_IDLE, one pass: the block's pulse), the go edge
        ldx #XG_G2
-       dex
        bne -
        jsr x_block
        jmp rl_received
rl_continue
        lda #0
        sec
        sbc rlen
        tay
        lda rsave
        jsr x_cont
rl_received
        sta rsave
        lda rsegleft
        ora rbleft
        bne +
        jmp rb_done
+       lda rbudget
        beq +
        jmp rl_segment
+       clc
        rts

; nextseg: the next segment of the block from node rnode: rlen bytes, xb_store set for them
nextseg ldx rnode
        lda uin
        bne +
        jmp ns_time
+       ldy jlayout
        beq ns_lin
        .if WFF_COLS
        dey
        beq ns_col
        .endif
        lda nu,x                ; WF_TABLE: one unit, to the address in its table entry
        asl
        sta zptr2
        lda #0
        rol
        sta zptr2 + 1
        clc
        lda zptr2
        adc jdest
        sta zptr2
        lda zptr2 + 1
        adc jdest + 1
        sta zptr2 + 1
        ldy #0
        lda (zptr2),y
        sta rdst
        iny
        lda (zptr2),y
        sta rdst + 1
        lda #1
        jsr adv
        lda #1
        bne ns_units
        .if WFF_COLS
ns_col  lda #<stage             ; WF_COLUMNS: all units of the block into the staging page
        sta rdst
        lda #>stage
        sta rdst + 1
        lda uin
        sta ucol                ; copied once the block is in
        bne ns_units
        .endif
ns_lin  lda nptrlo,x             ; WF_LINEAR: the units of this run in this block, together
        sta rdst
        lda nptrhi,x
        sta rdst + 1
        lda nl,x
        cmp uin
        bcc +
        lda uin
+       jsr adv                 ; (the pointer jumps if the run ends here)
        jsr ns_units
        clc                     ; and moves on by the segment's bytes
        adc nptrlo,x
        sta nptrlo,x
        bcc +
        inc nptrhi,x
+       rts
ns_units
        sta zt0                 ; units in this segment
        lda uin
        sec
        sbc zt0
        sta uin
        lda nrem,x
        sec
        sbc zt0
        sta nrem,x
        lda zt0                 ; bytes: units * bytes per unit (at most 255)
        jsr mul8
        jmp ns_len
ns_time txa                     ; the time: the bytes still to come, to wf_ntime + 2 * node
        asl
        clc
        adc #<wf_ntime
        sta rdst
        lda #>wf_ntime
        adc #0
        sta rdst + 1
        lda #2
        sec
        sbc ntleft,x
        clc
        adc rdst
        sta rdst
        bcc +
        inc rdst + 1
+       lda ntleft,x
        cmp rbleft
        bcc +
        lda rbleft
+       sta zt0
        lda ntleft,x
        sec
        sbc zt0
        sta ntleft,x
        lda zt0
ns_len  sta rlen
        lda rbleft
        sec
        sbc rlen
        sta rbleft
        clc                     ; xb_store: destination + n - 256
        lda rdst
        adc rlen
        sta xb_store + 1
        lda rdst + 1
        adc #$ff
        sta xb_store + 2
        lda rlen                ; A = the segment's bytes, X kept
        rts

; adv: node X's next A units are placed (at most what is left of its run): on to the next run
; when this one is done, WF_LINEAR's pointer with it. Keeps X and Y; returns A as it came
adv     sta zt1
        jsr adv2
        lda zt1
        rts
adv2    lda nu,x
        clc
        adc zt1
        sta nu,x
        lda nl,x
        sec
        sbc zt1
        sta nl,x
        bne ++
        clc                     ; the next round: the pointer jumps over the other nodes' runs
        lda nptrlo,x
        adc njumplo,x
        sta nptrlo,x
        lda nptrhi,x
        adc njumphi,x
        sta nptrhi,x
        lda nu,x                ; and the unit: - run + round (in this order: unit + round may pass
                                ; 255
        sec                     ; when the next run's first unit does not)
        sbc nrun,x
        clc
        adc jround
        bcs +                   ; (beyond unit 255: no more runs)
        sta nu,x
        ; fall through
; runlen: node X's run from nu: its run length, or what is left of the units
runlen  lda junits
        sec
        sbc nu,x
        bcc +
        beq +
        cmp nrun,x
        bcc ++
        lda nrun,x
        bcs ++
+       lda #0
+       sta nl,x
        rts

; mul8: A = A * bytes per unit, for products of at most 255. Keeps X and Y
mul8    cmp #1                  ; one unit: the common case when runs are short
        bne +
        lda jbytes
        rts
+       sta zt2
        lda #0
        stx mt
        ldx #8
-       asl
        asl zt2
        bcc +
        clc
        adc jbytes
+       dex
        bne -
        ldx mt
        rts

; nodemask: A = the nodes (bit n: device 8 + n) of a type in A (bit n: type n) and a role in
; nmrole (bit r: role r). Uses X and Y.
        .endif                  ; (!WFF_DISKONLY)
nodemask
        sta nmtype
        lda #0
        sta nmout
        ldy wf_nnodes
        beq nm_out
nm_node ldx wf_ntype - 1,y
        lda tbit,x
        and nmtype
        beq +
        ldx wf_nrole - 1,y
        lda tbit,x
        and nmrole
        beq +
        lda wf_ndev - 1,y
        tax
        lda tbit - 8,x
        ora nmout
        sta nmout
+       dey
        bne nm_node
nm_out  lda nmout
        rts
nmtype  .byte 0
nmrole  .byte 0
nmout   .byte 0

; bit n; per drive type (WF_NONE, WF_1541, WF_1570, WF_1571, WF_1581) the type's bit, and queue
; pages (as many as the core has: QPAGES in src/drive/core1581.inc)
tbit    .byte 1, 2, 4, 8, 16, 32, 64, 128
tqpages .byte 1, 1, 1, 1, 4

; =================================================================================================
; x_end: after a command whose nodes no longer take bytes: CLK and DATA released once every node
; has taken the last bit
x_end   ldx #10
        bit x2mhz               ; (2 MHz clusters: 3)
        bpl +
        ldx #3
+
-       dex
        bne -
        lda #DDRA_CLEAR
        sta CIA2_DDRA
        rts

; delay of Y milliseconds (about 985 cycles each, more with interrupts)
delayms ldx #196
-       dex
        bne -
        dey
        bne delayms
        rts

; mul8x16: prod = mula * mulb (16 bits kept)
        .if !WFF_DISKONLY       ; (feature diskonly: not for disk streams; tools/build.py)
mul8x16 lda #0
        sta prod
        sta prod + 1
        lda mulb
        sta mt
        lda mulb + 1
        sta mt + 1
        lda mula
        sta ma
-       lsr ma
        bcc +
        clc
        lda prod
        adc mt
        sta prod
        lda prod + 1
        adc mt + 1
        sta prod + 1
+       asl mt
        rol mt + 1
        lda ma
        bne -
        rts

; div16: quot = num / den (16 bits)
div16   lda #0
        sta rem
        sta rem + 1
        ldy #16
-       asl num
        rol num + 1
        rol rem
        rol rem + 1
        lda rem
        sec
        sbc den
        sta zt2 + 0
        lda rem + 1
        sbc den + 1
        bcc +
        sta rem + 1
        lda zt2
        sta rem
        inc num                 ; the quotient builds up in num
+       dey
        bne -
        lda num
        sta quot
        lda num + 1
        sta quot + 1
        rts

        .if WFF_STREAM
        .cerror !WFF_FREE, "stream requires the free wire helpers"
        .include "stream.inc"
        .endif
        .endif                  ; (!WFF_DISKONLY)
        .if WFF_DISKONLY
; feature diskonly: the calls left out return C = 1 with WF_ERR_JOB; the jump table keeps its
; layout, so wulf64.inc and programs stay as they are
wf_left lda #WF_ERR_JOB
        sec
        rts
wf_kernel_ = wf_left
wf_peer_ = wf_left
wf_peer_wait_ = wf_left
wf_bcast_ = wf_left
wf_state_ = wf_left
wf_data_ = wf_left
wf_slot_ = wf_left
wf_budget_ = wf_left
wf_plan_ = wf_left
wf_job2_ = wf_left
gwait   = wf_left
gate_none = wf_left             ; (wf_gate's default: a lockstep gather's, never called here)
        .endif
        .if WFF_DISK
        .cerror !WFF_FREE, "disk requires the free wire helpers"
        .include "disk.inc"
        .endif
        .include "xfer.s"
        .if WFF_DISK
        .include "diskend.inc"
        .endif

; =================================================================================================
; job code for the node cores (src/drive/job.s): one image, sent per drive type with the type
; mask and that type's getbyte in its first jmp
JVARS   = 2
jvmask  .byte 1 << WF_1541 | 1 << WF_1570 | 1 << WF_1571, 1 << WF_1581
jvgblo  .byte <WFP_GETBYTE41, <WFP_GETBYTE81
jvgbhi  .byte >WFP_GETBYTE41, >WFP_GETBYTE81
jobcode .binary JOBBIN
jobcode_end
        .cerror jobcode_end - jobcode > 128, "job code reaches WFK_Q1R ($0380)"
        .if WFF_EOR
        .include "xeor.s"
        .endif

; ---- variables ----
        .if WFF_DISK && (<(* + 15)) == $ff  ; dk_pagef: NMOS JMP ($xxff) wraps the high byte to
                                            ; $xx00
        .byte 0
        .endif
jdesc
junits  .byte 0
jbytes  .byte 0
jparams .byte 0
jmode   .byte 0
jlayout .byte 0
jdest   .word 0
jstride .byte 0
jslots  .byte 0
jassign .byte 0
jchunk  .byte 0
jflags  .byte 0
jrmask  .byte 0                 ; with WF_JF_ROLES: the roles that take units
jfpkg   .word 0                 ; WF_FREE: the free mode package
jfill   .word 0                 ; WF_CHARCOL: fill codes. WF_DISK: unrolled receiver
        .cerror WFF_DISK && (<jfill) == $ff, "dk_pagef's indirect vector crosses a page"
jfree   .byte 0                 ; a free job
; the rest of a free job's context (with jdesc: fswap exchanges it with the other job's)
        .if WFF_FREEJOBS
fpar    .fill WFP_MAXNODES      ; the node has this job's frame and parameters
fnext   .byte 0                 ; the next unit to hand out
fgot    .byte 0                 ; units received
fcmax   .byte 0
fcmin   .byte 0
fwsum   .word 0                 ; 2 * the weights
fwn     .fill WFP_MAXNODES      ; each node's share of a run, of 256
        .endif
jround  .byte 0                 ; units per round
jfull   .byte 0                 ; bytes in a full block
jper    .byte 0                 ; units in a full block
jtime   .byte 0                 ; 1: the nodes send their times (WFP_JF_TIME), else 0
fwake   .byte 0                 ; WF_JF_IDLE: the first pass's pulse is still to come
pnst    .byte 0                 ; wf_frame left the placement state out (a cached plan): frnod
fblock  .word 0                 ; wf_frame's frame block (the job's part of it)
ctx_end
CTXLEN  = ctx_end - jdesc
        .if WFF_FREEJOBS
ctxo    .fill CTXLEN + 6        ; the other job's context, and its fcont, fsky, chcdb
fcur    .byte 0                 ; the job in the context: 0 (wf_job), 1 (wf_job2)
fjobs   .byte 1                 ; jobs in the frame
fjob    .fill WFP_MAXNODES      ; the job of the node's run
fnst    .fill WFP_MAXNODES      ; free mode: FN_* per node
ffirst  .fill WFP_MAXNODES      ; its run
fcnt    .fill WFP_MAXNODES
fleft   .byte 0
fx      .byte 0
fpkg    .word 0                 ; the free mode package of the last free job
f41sw   .byte 0                 ; the 1541 family's lockstep code is replaced by free mode's
flen    .byte 0
facc    .byte 0
fpu     .byte 0
fpo     .byte 0
        .align 2                ; (jmp indirect vectors: never at a page end)
fcont   .word 0                 ; WF_CHARCOL: where the codes start (jmp indirect)
fsky    .word 0                 ; where the fill rows start
chcdb   .word 0                 ; the code rows in colcode
fstat   .fill 4, 0              ; free mode counts: censuses, reads, starts, polls without an ack
        .endif                  ; (WFF_FREEJOBS)
        .if WFF_FREE
fhdr    .byte 0
fbits   .byte 0
fack    .byte 0
fsafe   .byte 0                 ; $80: SAFE transfers (1541 family nodes take part)
        .endif
jok     .byte 0                 ; not 0: wf_job accepted the job (wf_frame, wf_dest and wf_job2 need
                                ; one)
zt      .byte 0
fstate  .byte FS_IDLE
fidx    .byte 0
pfast   .byte 0                 ; cached linear plan, one block per node
pdlo    .fill WFP_MAXNODES
pdhi    .fill WFP_MAXNODES
pstart  .fill WFP_MAXNODES
nplan   .byte 0
rnode   .byte 0
rlen    .byte 0
rsave   .byte 0
rbleft  .byte 0                 ; bytes of the block being received not yet placed
ractive .byte 0                 ; a partial block is kept between service calls
rfirst  .byte 0                 ; its first segment still needs the go edge
rsegleft .byte 0                ; bytes still to receive in the current segment
rbudget .byte 0                 ; remaining byte allowance in this service call
rdst    .word 0
uin     .byte 0                 ; units of that block not yet placed
ucol    .byte 0                 ; units in the staging page to copy to their columns
wround  .byte 0
zt3     .byte 0
smax    .byte 0
bshift  .byte 0
wchg    .byte 0
fdone   .byte 0                 ; frames completed since the job was sent
nbusy   .byte 0
tmax    .word 0
tacc    .fill 3
rmax    .word 0
cum     .word 0
prevend .byte 0
mula    .byte 0
mulb    .word 0
ma      .byte 0
mt      .word 0
prod    .word 0
num     .word 0
den     .word 0
rem     .word 0
quot    .word 0
pcount  .byte 0                 ; wf_plan
pforce  .byte 0
pbest   .byte 0
pidx2   .byte 0
pbt     .word 0
pcmin   .byte 0
pbn     .byte 0
prec    .fill PLREC
prole   .fill WFP_MAXNODES
pt_n    .word 0
pm_a    .word 0
pm_b    .word 0
pm_d    .word 0
        .if !WFF_DISKONLY       ; (feature diskonly: the planner's and lockstep's buffers)
pm_p    .fill 4
nwgt    .fill WFP_MAXNODES      ; the job's weights, the fastest 64
wold    .fill WFP_MAXNODES
tlo     .fill WFP_MAXNODES      ; balance: times in units of 128 microseconds
thi     .fill WFP_MAXNODES
rawlo   .fill WFP_MAXNODES      ; balance: rates
rawhi   .fill WFP_MAXNODES
nfirst  .fill WFP_MAXNODES      ; first unit of the first run
nrun    .fill WFP_MAXNODES      ; units per run
ncount  .fill WFP_MAXNODES      ; units per frame
nnb     .fill WFP_MAXNODES
nfull   .fill WFP_MAXNODES
nlast   .fill WFP_MAXNODES
nk      .fill WFP_MAXNODES
nleft   .fill WFP_MAXNODES
nu      .fill WFP_MAXNODES      ; receiving: next unit
nl      .fill WFP_MAXNODES      ; units left in its run
nrem    .fill WFP_MAXNODES      ; units left in the frame
ntleft  .fill WFP_MAXNODES      ; time bytes left
nuleft  .fill WFP_MAXNODES      ; plan: units left
nbaselo .fill WFP_MAXNODES      ; WF_LINEAR: where the node's first unit goes
nbasehi .fill WFP_MAXNODES
njumplo .fill WFP_MAXNODES      ; WF_LINEAR: from the end of one of its runs to the next
njumphi .fill WFP_MAXNODES
nptrlo  .fill WFP_MAXNODES      ; WF_LINEAR: where its next unit goes
nptrhi  .fill WFP_MAXNODES
pnode   .fill WFP_PLANMAX
plen    .fill WFP_PLANMAX
pflg    .fill WFP_PLANMAX
pun     .fill WFP_PLANMAX       ; units per block
        .if WFF_COLS
colcode .fill 6 * WF_COLMAX + 1 ; WF_COLUMNS: the copy code gencol writes
        .endif
        .if WFF_COLS || WFF_FREEJOBS
stage   .fill 255               ; WF_COLUMNS: a block's units before they go to their columns
        .endif
        .else
nbaselo .fill WFP_MAXNODES      ; (wf_dest's lockstep path still refers to them)
nbasehi .fill WFP_MAXNODES
        .endif                  ; (!WFF_DISKONLY)
wf_resident_end
