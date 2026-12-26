"""The timed code of peer windows (src/drive/peer81.s, docs/drive-to-drive.md), for blocks of B
bytes: a handshake and a sync edge, then four windows of 17, 17, 17 and 34 drive cycles a byte, two
bits each. Both sides run one loop iteration per byte with a fixed cycle count. The talker prepares
the next byte in the long window; the listener decodes as it reads.

    write(outdir, B=32) -> (talker include, listener include)

talker(): the code from just after the sync write (T0) to the release of the lines after the block.
listener(): from just after the read that saw the sync to the busy write after the block. peer81.s
checks the rules: the source is page aligned, the tables and the two loop branches do not cross a
page.
"""

import os


class Timing(Exception):
    """the code does not fit its windows"""


def filler(n):
    """n cycles of code without side effects on A, X, Y and the port (n != 1)"""
    if n < 0 or n == 1:
        raise Timing(f'cannot pad {n} cycles')
    return ['bit $00'] * (n % 2) + ['nop'] * ((n - 3 * (n % 2)) // 2)


def place(items, pad=filler):
    """items: (text, cycles, access), access None or (offset, target): the instruction touches the
    port `offset` cycles after its start, which must be at cycle `target`. Returns the code with
    padding, and the cycle after the last item. The clock starts so that the first access lands on
    its target without padding."""
    t = 0
    for _, cycles, access in items:
        if access:
            t = access[1] - access[0] - t
            break
        t += cycles
    out = []
    for text, cycles, access in items:
        if access:
            gap = access[1] - (t + access[0])
            out += pad(gap)
            t += gap
        out.append(text)
        t += cycles
    return out, t


def write_include(path, code):
    """code: labels end in 5, instructions do not"""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        for line in code:
            first_column = ' = ' in line or line.endswith('5') and ' ' not in line
            f.write(f'{line}\n' if first_column else f'        {line}\n')
    return path


WINDOWS = (17, 17, 17, 34)
START = (0, 17, 34, 51)  # of each window in a byte
BYTE = sum(WINDOWS)
READ = 5  # a listener reads this many cycles into a window
# the first window is at T0 + SYNC: the sync pulse. 8 cycles were too short for a 7-cycle sync loop:
# listeners missed it
SYNC = 16


def loop(label, items, tail_cycles):
    """the loop over a block's bytes. tail_cycles: from the end of the items to the next first
    access: cpy wend, bne (taken), and the first instruction up to its access"""
    lines, end = place(items)
    return [label, *lines, *filler(BYTE - end - tail_cycles), 'cpy wend', f'bne {label}']


def talker(B):
    items = [
        ('lda PE0,x', 4, None), ('sta PORT', 4, (3, START[0])), ('iny', 2, None),
        ('lda PE1,x', 4, None), ('sta PORT', 4, (3, START[1])), ('ldx hidx', 3, None),
        ('lda PE0,x', 4, None), ('sta PORT', 4, (3, START[2])), ('lda PE1,x', 4, None),
        ('sta PORT', 4, (3, START[3])),
        # the next byte: its low nibble in X, its high nibble in hidx
        ('lax (bptr),y', 5, None), ('lsr a', 2, None), ('lsr a', 2, None), ('lsr a', 2, None),
        ('lsr a', 2, None), ('sta hidx', 3, None), ('lda #$0f', 2, None), ('sbx #0', 2, None),
    ]  # fmt: skip
    lead = filler(SYNC - 1 - 7)  # the sync write ends at T0 + 1; lda PE0,x and sta's write at +3
    # the way out: the branch not taken ends 8 cycles before the next byte would start; the lines
    # are released after every listener's busy write
    last = SYNC + (B - 1) * BYTE  # the last byte's first window
    way_out = last + BYTE - 8
    busy = 6 + last + READ + BYTE + 1  # the latest listener's busy write
    return [
        *lead, *loop('tl5', items, 3 + 3 + 7), *filler(busy + 8 - way_out - 5), 'lda #0', 'sta PORT',
    ]  # fmt: skip


def listener(B):
    items = [
        ('lda PORT', 4, (3, START[0])), ('and #5', 2, None), ('sta t', 3, None),
        ('lda PORT', 4, (3, START[1])), ('and #5', 2, None), ('asl a', 2, None),
        ('ora t', 3, None), ('sta t', 3, None),
        ('lda PORT', 4, (3, START[2])), ('and #5', 2, None), ('sta u', 3, None),
        ('lda PORT', 4, (3, START[3])), ('and #5', 2, None), ('asl a', 2, None),
        ('ora u', 3, None), ('tax', 2, None), ('lda PHI,x', 4, None), ('ora t', 3, None),
        ('sta (ptr),y', 6, None), ('iny', 2, None),
    ]  # fmt: skip
    lead = filler(SYNC + READ - 6)  # the beq that fell through ends at R + 3
    return [*lead, *loop('ll5', items, 3 + 3 + 3), 'lda #2', 'sta PORT']


def write(outdir, B=32):
    """the talker's and the listener's block code as include files; returns their paths"""
    return (
        write_include(os.path.join(outdir, 'peer-talk.inc'), talker(B)),
        write_include(os.path.join(outdir, 'peer-list.inc'), listener(B)),
    )
