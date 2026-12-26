# Streaming

In lockstep a node computes, waits for the gather, sends, and waits for the next frame's command.
In **streaming** (`WF_STREAM`, feature `stream`, 1581 clusters) each node starts its next frame
the moment its result is read: computing and transfer overlap and frames follow back to back.

## Requirements

- Build with the feature `stream` (about 1.1 KB; free mode itself is another feature).
  `tools/build.py` writes the overlay `wfstream.bin` (see [memory maps](memory-maps.md)). Put its
  address at offset 13 in the job descriptor.
- A cluster of 1581s, the normal kernel window, `WF_LINEAR`, `WF_RANGES`, flags 0 or
  `WF_JF_VARLEN`, and one non-empty run per node that fits one block of at most 255 bytes. The split
  uses the installed speeds and stays fixed. Anything else returns `WF_ERR_JOB`.

The overlay sits at `$0220`-`$04FF` on the nodes with a page-aligned result queue at `$0500`; the
kernel window and the send tables stay whole. The node calls `k_begin` once per frame and
`k_frame` once for its fixed run; the kernel ABI does not change.

## The pipeline

There is a **pending frame** (computing on the nodes) and, separately, an **active gather**.

1. **Prime**: `wf_frame` with the first frame block starts every node and returns C = 0.
   (`WF_ERR_STATE` when a frame is pending already.)
2. **Next**: set the destination for the pending frame with `wf_dest`, then call
   `wf_stream_next` (resident + 119) with X/Y = the *following* frame block. It copies the block
   (you may reuse your buffer at once) and starts the pending frame's gather.
3. **Serve**: `wf_service` polls the nodes in a fixed round-robin order. A ready node sends its
   block and receives the next frame block in the same exchange, and starts computing at once. A
   busy node is skipped until a later call. Each call reads at most one whole block (`wf_rxlimit`
   does not split it). `wf_wait` serves until the gather ends.
4. **Complete**: every byte of the gathered frame is in place; the next frame is pending on the
   nodes. Choose the next destination and go to step 2.
5. **Drain**: `wf_stream_next` with X = Y = 0. Nodes send their last blocks without receiving new
   parameters; once all have sent, they return to their command loop. A new job or prime may follow.

`wf_service` returns C = 1 when no gather is active; that alone does not mean the pipeline is
drained.

## An example loop

```asm
        ldx #<first_frame       ; prime
        ldy #>first_frame
        jsr wf_frame
        ldx #<screen0           ; where the first frame goes
        ldy #>screen0
        jsr wf_dest
loop    ldx #<next_frame        ; the frame after the pending one
        ldy #>next_frame
        jsr wf_stream_next      ; starts the gather of the pending frame
-       ...                     ; your work
        jsr wf_service
        bcc -                   ; C = 1: the gathered frame is complete
        ...                     ; show it, flip screens, wf_dest to the other one
        inc next_frame          ; the frame number after that (a word)
        bne loop
        inc next_frame + 1
        jmp loop

stop    ldx #0                  ; drain: no more frames
        ldy #0
        jsr wf_stream_next
        jsr wf_wait
```

## Repeated parameters

When the frame number is one more than the last and the parameters are the same, `wf_stream_next` sends
nothing but a header; when only the parameters changed, only those. This is automatic.

## Variable-length blocks

With `WF_JF_VARLEN` a node's block is its first byte *n*, then *n* bytes; only those 1 + *n* bytes
cross the bus (*n* at most the run's length minus 1). The kernel only puts *n* first. Unlike
lockstep, **`wfn_plen` belongs to the overlay in a stream job and must not be written.** The C64
receives the block as in lockstep: the length byte at the block's place, the *n* bytes after it,
the rest untouched; with `wf_xloop` your loop gets the *n* bytes.

The bus key works in a stream job, the length byte included: the node reads its length through
`wfn_bkey`, so `wf_job` uploads a key of 0 to a varlen stream job's nodes when you set none.

## Rules

- `wf_stream_next` returns `WF_ERR_STATE` outside a primed stream or during an active gather.
- `wf_dest` is allowed between gathers, also while the pending frame computes; it is refused during
  a gather.
- Kernel, job, state, broadcast and peer calls need a drained pipeline.
- No second job, no measured weights.
- `wf_uninstall` drains first and writes the last frame to the current destination: choose a
  destination before uninstalling if that frame must be kept apart.

