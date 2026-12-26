; wfdefs.inc - Wulf64 constants shared by the C64 runtime, the node cores and kernels.

; drive types (wf_devices +1; kernel variant masks: bit n = type n)
WF_NONE      = 0
WF_1541      = 1
WF_1570      = 2
WF_1571      = 3
WF_1581      = 4
WF_FOREIGN   = $80

; wf_devices flags (+2)
WF_F_ON       = $01             ; takes part (the setup screen switches it)
WF_F_LOADER   = $02             ; device 8, Krill's loader drive
WF_F_PARKED   = $08             ; a 1581 the part before left in the boot receiver (wf_park): the
                                ; part sets it (with WF_F_ON and the type) after wf_detect, which
                                ; cannot see it
WF_F_NOFOLLOW = $04             ; a 1541 whose VIA1 port A does not read back: it cannot follow
                                ; the lockstep gather (old 1541 Ultimate firmware, parallel
                                ; cables); usable in free mode

; transfer modes
WF_LOCKSTEP  = 0
WF_FREE      = 1
WF_STREAM    = 2                ; 1581 fixed runs, read and restart per node
WF_DISK      = 3                ; disk streams: 1581 nodes read their disks into rings (feature
                                ; disk)

; disk streams (docs/disk-streams.md): job +5 points to a count (1-4), then a record per stream
WF_DK_DEV    = 0                ; the node's device (8-11)
WF_DK_TRACK  = 1                ; the first logical track (1-80) and sector (0-39)
WF_DK_SECTOR = 2
WF_DK_PAGES  = 3                ; pages to read (word; 0: none)
WF_DK_RING   = 5                ; the ring: its first page (high byte) and its length in pages
                                ; (2-255)
WF_DK_RLEN   = 6
WF_DK_STAT   = 7                ; the framework's: 0 running, WF_DK_DONE, WF_DK_ERROR
WF_DK_WRITE  = 8                ; the framework's: the ring page it writes next (0 to length - 1)
WF_DK_READ   = 9                ; the program's: the ring page it reads next; advance it to free the
                                ; page
WF_DK_LEFT   = 10               ; the framework's: pages still to come (word)
WF_DK_LEN    = 12               ; a record's length
WF_DK_RXLEN  = 9225             ; disk streams: job +15 = where wf_job writes an unrolled page
                                ; receiver of this many bytes (57 cycles a byte against 64; 0: none)
WF_DK_RXLENX = 8713             ; the same with feature diskxor (data xored with the bus constant on
                                ; the disks: tools/diskimg.py bus_constant; 55 cycles a byte)
WF_DK_DONE   = $80              ; every page is in the ring
WF_DK_ERROR  = $40              ; the drive could not read a side: no more pages from it
WF_DK_MAP    = $80              ; WF_DK_TRACK | WF_DK_MAP (feature diskmap): the node puts each byte
                                ; of this stream through the package's map (tools/build.py
                                ; --disk-map) as it reads it

; layouts: where unit u's bytes go in C64 memory
WF_LINEAR    = 0                ; dest + u * bytes
WF_COLUMNS   = 1                ; byte r: dest + u + r * stride (at most WF_COLMAX bytes per unit)
WF_TABLE     = 2                ; the address in entry u of a table
WF_CHARCOL   = 3                ; adapter, variable-length runs: unit u = screen column u, $80 + n
                                ; for n top rows from the fill codes (job +15), then the other rows'
                                ; codes
WF_RUNS      = 4                ; adapter, variable-length runs, changed only: n, offset (word), n
                                ; bytes
WF_CHARMAX   = 29               ; most rows for WF_CHARCOL
WF_COLMAX    = 64

; assignment of the units to the nodes (job descriptor +9)
WF_RANGES      = 0              ; one range per node, sized by its weight
WF_INTERLEAVED = 1              ; rounds of units dealt by weight: a run per node in each round
WF_DYNAMIC     = 2              ; WF_FREE jobs: runs handed out as nodes finish (the only assignment
                                ; there)

; job flags (job descriptor +11)
WF_JF_MEASURED = $01            ; nodes time their kernels; the C64 resplits by the times
WF_JF_TIMES    = $02            ; nodes time their kernels (wf_ntime), no resplit
WF_JF_ROLES    = $04            ; job descriptor +12: role mask; nodes of other roles get no units
WF_JF_VARLEN   = $08            ; variable-length blocks: WF_FREE runs (at most 253 bytes;
                                ; WF_CHARCOL, WF_RUNS), lockstep (one block a node) and WF_STREAM
                                ; (the first byte n, then n bytes)
WF_JF_IDLE     = $20            ; lockstep, 1581 only: background work while the nodes wait (k_wait,
                                ; src/drive/idle81.inc); WF_DISK: the disk package computes in its
                                ; waits (tools/build.py --disk-idle)
WF_JF_Q1       = $10            ; lockstep: one queue page on 1581 nodes; their kernel owns
                                ; $0400-$06ff (WFK_Q1)
WF_JF_ATOMIC   = $40            ; the C64 receives each block with interrupts off (they come between
                                ; blocks)
WF_JF_Q1L      = $80            ; with WF_JF_Q1: blocks up to 255 bytes; a node with units then
                                ; leaves WFK_Q1R ($0380-$03ff) to its queue
WF_KS_BIG81    = $40            ; wf_kernel set header: the 1581 free mode core, a big kernel window
                                ; (docs/free-mode.md)

; drive 8 switch for wf_wake
WF_D8_NEVER  = 0
WF_D8_ALONE  = 1
WF_D8_ALWAYS = 2

; gather timing (wf_timing, read by wf_wake; docs/gather.md)
WF_T_AUTO    = 0                ; fast on a 2 MHz bus (1570, 1571, 1581), else normal
WF_T_FAST    = 1                ; 69 C64 cycles per byte on a 2 MHz cluster, else normal
WF_T_NORMAL  = 2                ; 72, Krill's timing
WF_T_SAFE    = 3                ; 88: 4 more cycles before every read, for setups that fail at 72
WF_T_EOR     = 4                ; about 59 for cached plans (fast for the rest); only on 1581-only
                                ; buses

; errors (A when a call returns with C = 1)
WF_ERR_NODRIVE = 1
WF_ERR_UPLOAD  = 2
WF_ERR_TIMEOUT = 3              ; wf_wait_for used its budget, the frame is still active
WF_ERR_STATE   = 4
WF_ERR_NOREU   = 5
WF_ERR_DRIVE8  = 6
WF_ERR_JOB     = 7              ; the job does not fit the nodes: queue, plan or parameter limits
WF_ERR_DATA    = 8              ; invalid slot count, empty transfer or data past a slot

; ---- roles (wf_nrole) and kernel sets with role masks (wf_kernel) ----
WF_ROLE_RENDER = 0              ; map and render units (every node until the part sets roles)
WF_ROLE_COORD  = 1              ; setup and reduce, broadcasts to the renderers
WF_KSET_ROLES  = $80            ; kernel set +0: the records carry a role mask
WF_KV_X2       = $80            ; kernel set record, its type mask: the kernel uses the 2-bit
                                ; in-frame exchange (XCHG_2BIT): wf_kernel then sets wf_xdeb

; ---- the planner (wf_budget, wf_plan) ----
WF_BUDGET_MEASURE = 0           ; wf_budget: count the main program's cycles over 16 frames
WF_BUDGET_SET  = 1              ; wf_budget: X/Y = the cycles per frame
WF_MAXPLACE    = 4              ; placements in a plan

; ---- protocol between the C64 runtime and the node cores ----
WFP_UPLOAD   = 1                ; node mask (bit n: device 8 + n), address (word), length (low
                                ; byte, then the pages counting a partial one: high byte + 1 if
                                ; the low byte is not 0), then the bytes
WFP_CALL     = 2                ; address (word): the node calls it, it may take more bytes
WFP_INIT     = 3                ; compute signal, then every node runs k_init
WFP_FRAME    = 4                ; SAFE pairs: frame number (word), parameters, compute signal
WFP_EXIT     = 5                ; reset to DOS once the C64 releases ATN
WFP_FRAMEF   = 6                ; 1581 clusters: WFP_FRAME with the frame block at 2 bits per ATN
                                ; edge, consecutive low-to-high pairs, decoded inline, then compute

WFP_SCRATCH  = $0300            ; every core: a page the C64 may fill and call between frames
WFP_JOBENTRY = WFP_SCRATCH + 3  ; the job code: jmp getbyte (patched per type), then the entry
WFP_BKEY81   = $021e            ; the 1581 lockstep core's free byte in page 2: the bus key
                                ; (wf_bkey)
WFP_GETBYTE41 = $07ed           ; each core's getbyte (Krill's DRIVEGETBYTE): 1541 family
WFP_GETBYTE81 = $0be0           ; 1581
WFP_BCAST81  = $0b76            ; the 1581 core's broadcast receiver (src/drive/bcast81.inc), for
                                ; WFP_CALL
WFP_TSTART41 = $0207            ; the 1541 family's lockstep core: the kernel timer's start and stop
WFP_TSTOP41  = $0273            ; (idle41.inc leaves the background out of the kernel's time)
WFP_TSTART81 = $0a51            ; the 1581 lockstep core: the kernel timer's start and stop
                                ; (idle81.inc)
WFP_TSTOP81  = $0a6c
WFP_SEND81   = $0b73            ; the 1581 lockstep core: jmp to its send loop (block wfn_pidx;
                                ; idle81.inc)
WFP_FREE81   = $090c            ; the 1581 free mode core's free mode entry
                                ; (src/drive/freecore81.s), for WFP_CALL

; JOB, sent to the job code that the C64 uploads to WFP_SCRATCH: bytes per unit, layout,
; parameter bytes, plan entries, units, round, flags, a record per device 8-11, then the plan:
; per block its length and its sender's slot (device - 8), WFP_PEND on the last block of a pass.
; A node computes its units in runs: WFP_R_RUN units from WFP_R_FIRST, the same from FIRST +
; round, FIRST + 2 * round and so on, up to the job's last unit. Its blocks hold whole units, in
; that order, and the time after the last unit if the job asks for it.
WFP_R_INDEX  = 0                ; place in the job, unit order ($ff: not in it)
WFP_R_FIRST  = 1                ; first unit of its first run
WFP_R_RUN    = 2                ; units per run
WFP_R_NB     = 3                ; blocks per frame (0: sits the job out)
WFP_R_FULL   = 4                ; bytes in a full block
WFP_R_LAST   = 5                ; bytes in the last block, the time included
WFP_R_K      = 6                ; queue pages
WFP_NREC     = 7
WFP_PEND     = $80
WFP_JF_TIME  = $40              ; job flag: every node sends the time its kernel took (two bytes,
                                ; units of 256 drive cycles) after its last unit
WFP_JF_IDLE  = $80              ; job flag: WF_JF_IDLE (1581: the core calls k_wait at its two
                                ; waits; the 1541 family: idle41.inc waits after the last run)
WFP_JF_SLOW  = $08              ; job flag: a 1541 on the cluster (the exchange keeps a 1541's
                                ; timing)
WFP_JF_MIXED = $10              ; job flag: WF_JF_IDLE on a cluster with 1541-family nodes beside
                                ; 1581s (idle81.inc: the port stays released after the pass)
WFP_JF_MARK  = $04              ; job flag: WFP_JF_ONEPASS with a node that sends no block: the C64
                                ; ends the gather with a marker (ATN released with CLK held low,
                                ; then CLK released: src/c64/xfer.s x_mark0, idle81.inc ig_skip),
                                ; which such a node waits for instead of counting
WFP_JF_VARLEN = $01             ; job flag: WF_JF_VARLEN (stream81.s: a node sends 1 + its block's
                                ; first byte)
WFP_JF_ONEPASS = $20            ; job flag: the plan is one pass (idle81.inc's gather under
                                ; interrupt)

WFP_PLANMAX  = 32               ; blocks per frame
WFP_MAXNODES = 4
WFP_MAXPARAM = 16

; WF_STREAM READ modifiers (stream.inc picks them by itself). Drain (bit 2) takes precedence.
WFP_S_REPEAT = $08              ; increment frame, retain parameters
WFP_S_PARAMS = $10              ; increment frame, receive parameters only
