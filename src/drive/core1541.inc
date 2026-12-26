; core1541.inc - the memory of the 1541 family's core (the 1541 and 1571 builds of core1541.s).
; The variables the job code fills are in corejob.inc, the kernel's part in include/wfkernel.inc.

; zero page, around the P0 dispatch handlers ($04-$06, $10-$1c with SLOWF, $84-$8b, $90-$92)
devno     = wfn_devno           ; $00
cnt       = $01                 ; follow: counts left in the block (1541: n + 1, 1571: n bytes)
pidx      = $02                 ; plan: next block
sendpg    = $03                 ; (unused: a pass takes one block of a node's, from its one page)
qptr      = $07                 ; 2 bytes: queue page being filled (low byte 0); upload pointer
qoff      = $09                 ; offset in it
qlen      = $0a                 ; bytes in the block being filled
qkleft    = $0b                 ; blocks to fill before the queue is full
mybl      = $0c                 ; blocks of this frame not filled yet
ey        = $0d                 ; wfn_emit: the caller's X and Y
ex        = $0e
et        = $0f
cnthi     = $1d                 ; upload: pages left
cvec      = $1e                 ; 2 bytes: call vector
        .include "corejob.inc"         ; myslot .. tsum ($37-$3f), myfirst .. mflags, the plan

; page 2 around the P1 handlers: $0200-$0203 and $021f (variables), $0207-$020f and
; $0260-$0283 (code), $0204-$0206, $0210-$021e and $0284-$0295 (handlers)

        .cerror pflg + WFP_PLANMAX > $0284, "plan runs into a P1 handler"

QPAGE     = >WFP_SCRATCH        ; the queue: one page
getbyte   = WFP_GETBYTE41       ; Krill's DRIVEGETBYTE (the C64 patches the job code with it)
