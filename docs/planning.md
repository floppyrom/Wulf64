# State, roles and planning

Three features for effects that are more than one kernel computing independent units:

- [Versioned state](#versioned-state): data on the nodes in versions, so frame *n* can use version
  *n* while version *n* + 1 arrives.
- [Roles](#roles): nodes running different kernels, a coordinator beside renderers.
- [The planner](#the-planner): Wulf64 measures your program's free time and chooses where each stage
  of the effect runs.

## Versioned state

A program whose frames overlap (frame *n* renders picture *n* while it maps picture *n* + 1) needs
two versions of its input on every node at once. Declare a **state area** of slots: version *v*
lives in slot *v* mod *slots*, so a version sent once stays until the version two (or four) ahead
replaces it.

```asm
        ldx #<state
        ldy #>state
        jsr wf_state            ; declare the area (once, between frames)
        ...
        ldx #<data
        ldy #>data
        jsr wf_data             ; send a version's bytes (between frames)
        ...
state   .word $0600             ; +0 the area's address on the 1541 family
        .word $1800             ; +2 on the 1581
        .word 48                ; +4 the slot size
        .byte 2                 ; +6 slots: 1, 2 or 4
data    .byte 5                 ; +0 the version
        .word 0                 ; +1 the offset in the slot
        .word source            ; +3 the source in C64 memory
        .word 48                ; +5 the length
        .byte $ff               ; +7 the nodes (bit n: device 8 + n; $ff all)
```

[The C64 API](c64-api.md#wf_state-wf_data-wf_slot) lists the errors. A byte costs the C64 about 93 cycles on
a cluster of 1581s, else about 370.

In the kernel, the macro `wfk_slot` gives a version's slot (the kernel knows its own layout; the
cores keep none):

```asm
        lda wfn_frame           ; this frame's version (+ 1 for the next picture's stage)
        #wfk_slot kptr, $1800, 48, 2    ; kptr = $1800 + (A mod 2) * 48; uses A and X
```

A coordinator can also pass a version on to the others in a [peer
window](drive-to-drive.md#peer-windows) (the window's address must be page aligned, so such slots
are multiples of 256 bytes).

## Roles

Every node has a **role**, 0-7, in `wf_nrole` (4 bytes in unit order). All are `WF_ROLE_RENDER` (0)
until you set them, after `wf_install` and before `wf_kernel`. `WF_ROLE_COORD` (1) is meant for a
coordinator (setup and reduce work); the other values are yours.

With roles, a kernel set gives each role its own variant per drive type (`WF_KSET_ROLES`), and a job
with `WF_JF_ROLES` gives units only to the roles in its mask (+12). Nodes of other roles get no units
but still run `k_begin` every frame, and the frame's first pass waits until they return: their
work there counts in the frame's time, overlapped with the renderers.

```asm
        ldx wf_nnodes           ; the last node coordinates
        lda #WF_ROLE_COORD
        sta wf_nrole - 1,x
        ldx #<kset
        ldy #>kset
        jsr wf_kernel
        ...
kset    .byte WF_KSET_ROLES | 2
        .byte 1 << WF_1581
        .word render81, render81_end - render81
        .byte 1 << WF_ROLE_RENDER
        .byte 1 << WF_1581
        .word coord81, coord81_end - coord81
        .byte 1 << WF_ROLE_COORD
```

## The planner

(feature `plan`) An effect that can run a stage in more than one place (the reduce on the C64, or on
a coordinator node) describes each placement's costs, and Wulf64 picks the one with the shortest
picture time for this cluster and this program's load.

### `wf_budget`

The C64 cycles per frame your main program gets.

| In | Out |
| --- | --- |
| A = `WF_BUDGET_MEASURE` (0): counted over 16 frames (about 0.33 s) with your interrupts running, so music, raster splits, badlines and sprites are all taken out; `WF_BUDGET_SET` (1): X/Y = the cycles | X/Y = the budget, also in `wf_cbudget` |

Call it with your interrupts in place. An interrupt handler that holds the CPU through all of raster
lines 256-311 hides a frame from the count, and the budget comes out high.

### `wf_plan`

After `wf_install` and `wf_budget` (it measures the budget itself if none is set), before
`wf_kernel` and `wf_job`.

In: X/Y = the plan: +0 placements (1-4, `WF_MAXPLACE`), +1 the placement to take (`$FF`: the
fastest), then 10 bytes per placement:

| Offset | Content |
| --- | --- |
| +0 | C64 work per picture while the nodes compute (word, units of 256 C64 cycles) |
| +2 | C64 transfers per picture, the C64 and the nodes both busy (word, units of 256 C64 cycles) |
| +4 | render work per picture, spread over the renderers by speed (word, units of 256 cycles of a 1541) |
| +6 | each coordinator's work per picture (word, same units) |
| +8 | coordinators (0-3) |
| +9 | the drive types a coordinator may be (bit *n* = type *n*) |

The estimate per picture (19,656: a PAL frame's cycles; 17,095 on an NTSC C64) is max(C64 work x
19,656 / budget, render x 16 / the renderers' speeds, coordinator x 16 / its speed) + transfers x
19,656 / budget. Coordinators are the fastest nodes of their types (the last in unit order on ties).

Out: A = the placement, also in `wf_place`; `wf_pest` (4 words): each placement's estimate in units
of 256 C64 cycles, `$FFFF` if it cannot run on these nodes; `wf_nrole`: `WF_ROLE_COORD` for the
chosen placement's coordinators, `WF_ROLE_RENDER` for the others. C = 1 with `WF_ERR_JOB` if no
placement (or not the one asked for) can run, `WF_ERR_NODRIVE` without nodes.

Then upload a kernel set with role masks and give the job `WF_JF_ROLES`, so that only renderers get
units:

```asm
        lda #WF_BUDGET_MEASURE  ; music already playing
        jsr wf_budget
        ldx #<plan
        ldy #>plan
        jsr wf_plan             ; A = the placement; wf_nrole set
        sta place               ; your C64 code for that placement
        ...                     ; wf_kernel with role masks, wf_job with WF_JF_ROLES
plan    .byte 2, $ff
        .word 390, 120, 3215, 0         ; the reduce on the C64: every node renders
        .byte 0, 0
        .word 39, 120, 3215, 944        ; the reduce on a 1581 coordinator
        .byte 1, 1 << WF_1581
```

In our tests (`tests/plan`) the estimates are within 3 percent of the measured times.
