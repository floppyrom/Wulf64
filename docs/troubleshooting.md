# Troubleshooting and FAQ

## A call returns C = 1

Read A: the error code ([errors](c64-api.md#errors)).

| Code | Look at |
| --- | --- |
| `WF_ERR_NODRIVE` (1) | `wf_devices` after `wf_detect`: is any drive switched on (`WF_F_ON`)? Did `wf_install` succeed before the call? Foreign drives (SD2IEC) and 1541s that fail the follow probe stay off |
| `WF_ERR_UPLOAD` (2) | a drive did not answer during `wf_install`: power-cycle the drives (a fast loader or an earlier run may still be in their RAM). With drives the part before parked: is the setup part built with `WFF_BOOT81 = 1`, and are there only 1581s on the bus? |
| `WF_ERR_TIMEOUT` (3) | [`wf_wait_for`](c64-api.md#wf_wait_for) reached its service-call budget. Keep the buffers, then call again. Check the drive and bus if progress stops. |
| `WF_ERR_STATE` (4) | is a frame still running? Did `wf_job` accept a job (a refused one leaves none)? `wf_bcast` or `wf_peer` with a drive that is not a 1581? Is the feature built in (`cols`, `free`, `stream`, `eor`, `plan`, `park`)? Is a `WF_KS_BIG81` set running on drives other than 1581s? |
| `WF_ERR_JOB` (7) | the job's values ([limits](jobs.md#limits)); more than 32 blocks a frame; `WF_COLUMNS` with more than 64 bytes; `WF_JF_VARLEN` or the eor loop without a cached plan (one block a node, `WF_LINEAR`, no times); a mode or layout not built in; `WF_JF_IDLE` on a bus it cannot run on; a stream job on other than 1581s |
| `WF_ERR_DATA` (8) | `wf_state` slots other than 1, 2 or 4; zero length in `wf_data` or `wf_bcast`, or `wf_data` past the slot |

## Wrong bytes on the screen

- **Is your kernel deterministic?** A unit's bytes must depend only on the unit, the frame number,
  the parameters and data every node holds ([the workload contract](concepts.md#the-workload-contract)).
  If the 1541 and 1581 builds differ, mixed clusters show it. Compare each build against your
  Python model with [`tools/kernelsim.py`](tools.md#kernelsimpy).
- **Does it emit exactly `wfn_bytes` bytes per unit**, unit by unit, in run order?
- **Does it change a `wfn_*` variable?** Copy them first.
- **Does it touch memory outside its window**, or more than 32 bytes of stack? Does it read memory
  that `k_init` never filled? `tools/kernelsim.py` finds all of these and says where.
- **Interrupts and `$DD00`**: a handler that writes `$DD02`, or read-modify-writes `$DD00`, breaks
  the transfer. With the eor loop, a handler must not change `$DD00` during a block: use
  `WF_T_FAST`, or `WF_JF_ATOMIC` ([gather](gather.md#the-eor-loop)).
- **Generated unrolled loops with interrupts**: set `XL_NOP = 1`.
- **The KERNAL's cursor**: it blinks into screen RAM. Switch it off (`lda #1 : sta $cc`).
- **Zero page**: something else writing `$F8`-`$FF` (or your `WF_ZP`) while a frame runs.

## It hangs

- **Is your main loop calling `wf_service`?** Nodes wait for the C64; a lockstep cluster waits for
  every node.
- **A kernel that never returns** (an endless loop for some unit or frame number). Test it with
  `tools/kernelsim.py` over many frames.
- **The in-frame exchange**: every node of the job must call `xchg` every frame.
- **The marker's timer**: something else uses CIA 2 timer A (or the timer `wf_mtimer` names) while a
  job with a marker runs.
- **A drive left in its DOS** on the bus while the cluster runs: a DOS answers ATN and blocks the bus.
- **On real hardware**: try `WF_T_SAFE` (long or poor cables), and power-cycle all drives between
  runs.

## It is slow

- See where the time goes with [`wf_stats`](c64-api.md#wf_stats) (build feature `stats`):
  **computing** (many waits: the nodes are busy when you call `wf_service`) or the **bus**
  (receiving). Compute-bound programs gain from more drives, balance (interleaved runs, free
  mode) and faster kernels; bus-bound programs only from fewer bytes.
- Send fewer bytes: pack results, send only what changed (`WF_JF_VARLEN`, `WF_RUNS`), let the C64
  expand compact data.
- On 1581 clusters: one block per node, `WF_LINEAR`, `WF_T_EOR`, the bus key, unrolled loops
  ([gather](gather.md)); streaming for back-to-back frames.
- Keep each node's share within its queue (one page on the 1541 family): passes cost barriers.
- Gate the blocks into the quiet part of your screen (`wf_gate`, `wf_gwait`), and use background
  work so the nodes do not mind the wait.

## FAQ

**Can I use the KERNAL to load files while the cluster runs?** No: between `wf_install` and
`wf_uninstall` the cluster owns the bus. Load between parts, park the nodes, or use the
[framework's loader](loader.md).

**Does it work with Krill's Loader?** Yes, between parts: run `wf_detect`/`wf_install` (or park the
nodes) before Krill's install, so Krill finds only drive 8. See [loading](loader.md#krills-loader).

**Does it work on NTSC?** Yes, in x64sc. `wf_install` notices the machine and `wf_wake` picks a timing that fits; with a 1541 in
the cluster that is the safe one, 88 cycles a byte. Your program still has to mind what NTSC means for
it: 263 lines of 65 cycles, 60 frames a second, and tunes and digis that run faster unless you allow
for it (`ntsc_skip` in the [raster chain](raster.md)).

**Does it work with an SD2IEC, a 1541 Ultimate, a Pi1541?** Drives without a 6502 (SD2IEC) are
detected and left out. Emulated drives must emulate the 6502, the VIAs or CIA and the bus timing
exactly; old 1541 Ultimate firmware fails the follow probe and is left out of lockstep. Results on
such devices are welcome.

**Does drive 8 take part?** Yes: every installed drive is a node, drive 8 included. Park or uninstall
the cluster before loading.

**How do I double-buffer?** Two destinations and `wf_dest` between frames; show one while the
other fills.

**How much memory does it take on the C64?** About 7–14 KB resident including the buffers,
8 bytes of zero page and about 4 KB for setup that you can reuse afterwards.
Run `python3 tools/build.py --map` for the exact [memory ranges](memory-maps.md).

**Can my kernel use undocumented opcodes?** Yes, the stable ones; `tools/mpu6502x.py` runs them in
py65.

**Can the C64 compute units too?** No. The C64 receives and shows.
