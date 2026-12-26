; testk.s - test kernel: byte r of unit u in frame f is (u * 29 + r * 7 + f + param0) &
; 255. Before each unit it burns about (param1 + u * param2 / 16) * 1,280 drive cycles, a stand-in
; for computing whose cost may grow with the unit number. Emits unit by unit.

        .weak
WF_TYPE = WF_1541               ; run.py builds it for each type
PUT     = 0                     ; 1: wfk_put instead of jsr WFK_EMIT
IDLE    = 0                     ; 1: WF_JF_IDLE (idle81.inc, idle41.inc); k_idle sums a frame's task
                                ; in the background, k_frame checks the last one (spoils its bytes
                                ; if wrong), counts
Q1      = 0                     ; 1 (1581): the job has WF_JF_Q1; k_init fills $0380-$06ff, every
                                ; frame checks it and spoils its bytes if the core wrote there;
                                ; 2: the same from $0400 (WF_JF_Q1L: blocks fill the queue page)
IPOLL   = 1                     ; 0: k_idle never calls idle_poll (the 1570 and 1571 only: the
                                ; pulse's interrupt stops the task)
ROLE    = 0                     ; and with ROLES=1 for each role: k_init leaves $a0 + ROLE in kmark
BKEY    = 0                     ; 1 (1581): every byte xored with wfn_bkey (the C64's wf_bkey)
VARLEN  = 0                     ; 1 (WF_JF_VARLEN, a unit a node): unit u's block is its
                                ; length n = (frame * 11 + u * 37) mod bytes, then n bytes; every
                                ; node sets every block's wfn_plen to 1 + n (block b carries unit b)
SNDLY   = 10
SNBAD   = 0                     ; 1 (SNOOP): a negative control, snchk expects other bytes
SNOOP   = 0                     ; 1 (1581, IDLE, a unit a node, unit = slot): IDLE_SNOOP; k_frame
                                ; checks every byte of the other nodes' blocks of the last gather
                                ; (spoils its bytes if one is wrong or missing)
STREAMK = 0                     ; 1 with VARLEN: a WF_STREAM job (the overlay holds $0220 on: no
                                ; wfn_plen; the node sends 1 + its block's first byte)
        .endweak
        .include "wfkernel.inc"
SLIM    = IDLE && WF_TYPE != WF_1581        ; (the 1541 family's 704 bytes: no burn, param1 and 2
                                            ; unused)
        .if VARLEN && WF_TYPE != WF_1581
IDLE_PASSES = 0                 ; (a varlen job is one pass: a block a node; room for vlen)
        .endif

ku      = WFK_ZP                ; unit
kn      = WFK_ZP + 1            ; units left in the run
kv      = WFK_ZP + 2            ; value
kt      = WFK_ZP + 3
kt2     = WFK_ZP + 4
kb      = WFK_ZP + 5            ; 2 bytes: burn count
kmark   = WFK_ZP + 7            ; set by k_init: which role's kernel runs here

        * = WFK_START - 2
        .word WFK_START
        jmp k_init
        jmp k_frame
        jmp k_begin
        .if IDLE
        jmp idle_wait           ; k_wait (the core's waits, idle81.inc and idle41.inc)
        .endif

k_init  lda #$a0 + ROLE
        sta kmark
        .if IDLE
        jsr idle_init
        lda #0
        sta kbad
        .if SLIM
        ldx #7                  ; imiss .. iwrong
-       sta imiss,x
        dex
        bpl -
        .endif
        lda #$ff                ; frame -1's task, done
        sta ifor
        sta ifor + 1
        sta idone
        sta idone + 1
        sta iprev
        sta iprev + 1
        jsr itask
        .endif
        .if Q1
        lda #0
        sta kbad
        clc
        jsr q1walk              ; fill
        .endif
        .if IDLE && WF_TYPE != WF_1581
        rts
k_begin jmp idle_begin          ; (not from k_init: no job yet)
        .else
k_begin rts
        .endif

        .if IDLE
        .if WF_TYPE == WF_1581
        .if SNOOP
IDLE_SNOOP = 1
IDLE_MIXED = 0
IDLE_SNMAX = 96
IDLE_SNBUF = $1c00
IDLE_SNDLY = SNDLY
        .endif
        .include "../../src/drive/idle81.inc"
        .else
        .include "../../src/drive/idle41.inc"
        .endif
; the task for frame F: isum = the sum of (i ^ F) for i < ITASKN (16 bits), a loop of about 12
; cycles
ITASKN  = WF_TYPE == WF_1581 ? 3000 : 600   ; (the 1541 family polls in the loop: shorter)
        .if SLIM                ; (the 1541 family: in zero page, for room)
isum    = WFK_ZP + 8
idone   = WFK_ZP + 10
ifor    = WFK_ZP + 12
icnt    = WFK_ZP + 14
imiss   = WFK_ZP + 16
iextra  = WFK_ZP + 18
icut    = WFK_ZP + 21
iwrong  = WFK_ZP + 23
iprev   = WFK_ZP + 24
        .else
isum    .word 0                 ; the task's result and the frame it is for
idone   .word 0
ifor    .word 0                 ; the frame being summed
icnt    .word 0                 ; (the loop)
imiss   .word 0                 ; frames whose task k_frame had to do itself
iextra  .fill 3                 ; optional work done after the task (anytime counting)
icut    .word 0                 ; frames whose task a pulse cut off (idle_sync finished it)
iwrong  .byte 0
iprev   .word 0                 ; the frame k_frame last ran
        .endif
k_idle  lda wfn_frame           ; the task for this frame, if not done yet
        cmp idone
        bne it_do
        lda wfn_frame + 1
        cmp idone + 1
        beq it_extra
it_do   lda wfn_frame
        sta ifor
        lda wfn_frame + 1
        sta ifor + 1
        jsr itask
        lda ifor
        sta idone
        lda ifor + 1
        sta idone + 1
it_extra
-       lda idle_syncm          ; optional work until a pulse (or idle_sync) ends it
        bne +
        .if WF_TYPE != WF_1581 && IPOLL
        jsr idle_poll
        .endif
        inc iextra
        bne -
        inc iextra + 1
        bne -
        inc iextra + 2
        jmp -
+       rts
itask   lda #0
        sta isum
        sta isum + 1
        sta icnt
        sta icnt + 1
-       lda icnt
        eor ifor
        clc
        adc isum
        sta isum
        lda icnt + 1
        eor ifor + 1
        adc isum + 1
        sta isum + 1
        .if WF_TYPE != WF_1581 && IPOLL
        jsr idle_poll           ; (the 1541 has no interrupt for it: the task polls)
        .endif
        inc icnt
        bne +
        inc icnt + 1
+       lda icnt
        cmp #<ITASKN
        bne -
        lda icnt + 1
        cmp #>ITASKN
        bne -
        rts
; k_frame: the last frame's task must be done and right
idle_check
        lda idle_busy
        beq +
        inc icut
        bne +
        inc icut + 1
+       jsr idle_sync
        lda iprev               ; the last frame's task
        sta kt
        lda iprev + 1
        sta kt2
        lda wfn_frame
        sta iprev
        lda wfn_frame + 1
        sta iprev + 1
        lda kt2
        cmp idone + 1
        bne ic_miss
        lda kt
        cmp idone
        beq ic_check
ic_miss inc imiss
        bne +
        inc imiss + 1
+       lda kt                  ; do it here
        sta ifor
        sta idone
        lda kt2
        sta ifor + 1
        sta idone + 1
        jsr itask
ic_check
        lda isum                ; the reference: summed again here
        sta kb
        lda isum + 1
        sta kb + 1
        lda idone
        sta ifor
        lda idone + 1
        sta ifor + 1
        jsr itask
        lda isum
        cmp kb
        bne +
        lda isum + 1
        cmp kb + 1
        beq ++
+       lda #$55
        sta kbad
        inc iwrong
+       rts
        .endif
        .if Q1 || IDLE
kbad    .byte 0                 ; $55 once $0400-$06ff changed
        .endif
        .if Q1
; q1walk: C clear: fill each byte of Q1FROM .. WFK_Q1_END - 1 with its address's low ^ high byte;
; C set: compare, kbad = $55 on a difference
Q1FROM  = Q1 == 2 ? WFK_Q1 : WFK_Q1R
q1walk  php
        lda #<Q1FROM
        sta kb
        lda #>Q1FROM
        sta kb + 1
        ldy #0
-       lda kb + 1
        eor kb
        plp
        php
        bcs +
        sta (kb),y
        bcc ++
+       cmp (kb),y
        beq +
        lda #$55
        sta kbad
+       inc kb
        bne -
        inc kb + 1
        lda kb + 1
        cmp #>WFK_Q1_END
        bne -
        plp
        rts
        .endif

k_frame
        .if IDLE
        jsr idle_check
        .endif
        .if SNOOP && WF_TYPE == WF_1581
        jsr snchk
        .endif
        .if VARLEN && !STREAMK
        ldx #0                  ; every block's length this frame: 1 + n of its unit (a unit a
-       cpx wfn_nplan           ; node: the plan's blocks in unit order, block b unit b)
        beq +
        txa
        jsr vlen
        clc
        adc #1
        sta wfn_plen,x
        inx
        bne -
+
        .endif
        .if Q1
        sec
        jsr q1walk              ; check
        .endif
        lda wfn_first
        sta ku
        lda wfn_count
        sta kn
kf_unit
        .if !SLIM
        jsr burn
        .endif
        lda ku
        jsr value
        .if Q1 || IDLE
        eor kbad
        .endif
        sta kv
        .if VARLEN
        lda ku                  ; the first byte: n
        jsr vlen
        .if BKEY
        eor wfn_bkey
        .endif
        jsr WFK_EMIT
        lda kv                  ; then bytes 1 .. bytes - 1 of the formula (the block's tail past
        clc                     ; 1 + n is not sent)
        adc #7
        sta kv
        ldy wfn_bytes
        dey
        beq vl_nx
-       lda kv
        .if BKEY
        eor wfn_bkey
        .endif
        jsr WFK_EMIT
        lda kv
        clc
        adc #7
        sta kv
        dey
        bne -
vl_nx
        .elsif PUT
        ldx wfn_bytes           ; wfk_put keeps X
-       lda kv
        #wfk_put
        lda kv
        clc
        adc #7
        sta kv
        dex
        bne -
        .else
        ldy wfn_bytes
-       lda kv
        .if BKEY
        eor wfn_bkey
        .endif
        jsr WFK_EMIT
        lda kv
        clc
        adc #7
        sta kv
        dey
        bne -
        .endif
        inc ku
        dec kn
        bne kf_unit
        .if IDLE
        jmp idle_end            ; after the frame's last run (the 1541 family: the background)
        .else
k_leave rts                     ; (tests/stream traces the frame's end here)
        .endif

        .if VARLEN
; A = (frame * 11 + A * 37) mod bytes (X kept)
vlen    ldy #37                 ; (by adds modulo bytes: room on the 1541 family)
        jsr vl_mul
        sta kb
        lda wfn_frame
        ldy #11
        jsr vl_mul
        ldy kb
        sty kt
        ldy #1
        bne vl_acc
; A = A * Y mod bytes (Y > 0)
vl_mul
-       cmp wfn_bytes           ; A mod bytes
        bcc +
        sbc wfn_bytes
        bcs -
+       sta kt
        lda #0
vl_acc  clc                     ; Y times: A = (A + kt) mod bytes, A and kt below bytes
        adc kt
        bcs +
        cmp wfn_bytes
        bcc ++
+       sbc wfn_bytes
+       dey
        bne vl_acc
        rts
        .endif

        .if SNOOP && WF_TYPE == WF_1581
; snchk: the last gather's other blocks, slot s's byte r = s * 29 + 7 r + (frame + param0 then)
snchk   lda snv
        beq sc_new
        jsr idle_sndec
        lda wfn_bytes           ; 3 blocks of bytes samples
        asl a
        adc wfn_bytes
        cmp idle_sny
        bne sc_bad
        ldx #3
sc_slot cpx wfn_slot
        beq sc_nx
        stx kt                  ; slot * 29 + the last frame's value
        txa
        asl a
        asl a
        asl a
        asl a
        asl a
        sec
        sbc kt
        sec
        sbc kt
        sec
        sbc kt
        clc
        adc snf
        .if SNBAD
        eor #$10                ; (a negative control: every check fails)
        .endif
        sta kv
        lda idle_sno,x
        tay
        lda wfn_bytes
        sta kn
-       lda IDLE_SNBUF,y
        cmp kv
        bne sc_bad
        lda kv
        clc
        adc #7
        sta kv
        iny
        dec kn
        bne -
        ldx kt
sc_nx   dex
        bpl sc_slot
        bmi sc_new
sc_bad  lda #$55
        sta kbad
sc_new  lda #1
        sta snv
        lda wfn_frame           ; this frame's value, for the next check
        clc
        adc wfn_param
        sta snf
        rts
snv     .byte 0
snf     .byte 0
        .endif

; A = A * 29 + frame + param0
value   sta kt
        asl
        sta kt2                 ; * 2
        asl
        asl
        asl
        asl                     ; * 32
        sec
        sbc kt2
        sec
        sbc kt
        clc
        adc wfn_frame
        clc
        adc wfn_param
        rts

        .if !SLIM
; about (param1 + ku * param2 / 16) * 1,280 cycles
burn    lda #0
        sta kb
        sta kb + 1
        lda wfn_param + 2       ; ku * param2, then / 16
        beq bn_add
        sta kt
        ldx #8
-       asl kb
        rol kb + 1
        asl kt
        bcc +
        clc
        lda kb
        adc ku
        sta kb
        bcc +
        inc kb + 1
+       dex
        bne -
        ldx #4
-       lsr kb + 1
        ror kb
        dex
        bne -
bn_add  clc
        lda kb
        adc wfn_param + 1
        sta kb
        bcc +
        inc kb + 1
+       ldy #0
bn_loop lda kb
        ora kb + 1
        beq bn_out
-       dey                     ; 256 * 5 cycles
        bne -
        lda kb
        bne +
        dec kb + 1
+       dec kb
        jmp bn_loop
bn_out  rts
        .endif
        .cerror * > WFK_END, format("the test kernel runs into the core: $%04x", *)
