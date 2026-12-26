; corejob.inc - the core variables that the job code (job.s) fills, at the same addresses on every
; core, so that one job code serves them all. Each core's own map (core1541.inc, core1581.inc)
; includes this file; the kernel's part is in include/wfkernel.inc.

myslot    = $37                 ; device - 8: the sender field of this node's plan entries
mynb      = $38                 ; blocks per frame
myfull    = $39                 ; bytes in a full block
mylast    = $3a                 ; bytes in the last block
myk       = $3b                 ; queue pages
nparam    = $3c                 ; parameter bytes per frame
nplan     = $3d                 ; plan entries
tsum      = $3e                 ; 2 bytes: the kernel's time this frame, units of 256 cycles
        .cerror wfn_layout >= myslot, "core variables overlap wfn_*"

myfirst   = $0200               ; first unit of this node's first run
myrun     = $0201               ; units per run
units     = $0202               ; units of the job
mystride  = $0203               ; the round: from one run of this node to its next
mflags    = $021f               ; WFP_JF_*

plen      = $0220               ; WFP_PLANMAX bytes: block lengths
pflg      = plen + WFP_PLANMAX  ; WFP_PLANMAX bytes: sender slot, WFP_PEND

