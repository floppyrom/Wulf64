; core1581.inc - the 1581 core's memory. The variables the job code fills are in corejob.inc, the
; kernel's part in include/wfkernel.inc.

devno     = wfn_devno           ; $00
cnt       = $01                 ; follow: bytes left in the block
pidx      = $02                 ; plan: next block
sendpg    = $03                 ; next queue page to send
qptr      = $04                 ; 2 bytes: queue page being filled (low byte 0); upload pointer
qoff      = $06                 ; offset in it
qlen      = $07                 ; bytes in the block being filled
qkleft    = $08                 ; blocks to fill before the queue is full
mybl      = $09                 ; blocks of this frame not filled yet
ey        = $0a                 ; wfn_emit: the caller's X and Y
ex        = $0b
et        = $0c
cnthi     = $0d                 ; upload: pages left
cvec      = $0e                 ; 2 bytes: call vector
        .include "corejob.inc"         ; myslot .. tsum ($37-$3f), myfirst .. mflags, the plan

QPAGE     = >WFP_SCRATCH        ; the queue: four pages from $0300
QPAGES    = 4
getbyte   = WFP_GETBYTE81       ; Krill's DRIVEGETBYTE 1581 (the C64 patches the job code with it)
