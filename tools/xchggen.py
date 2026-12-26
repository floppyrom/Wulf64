"""The timed code of the in-frame exchange (src/drive/xchg81.inc, docs/drive-to-drive.md): drive to
drive during a lockstep frame, invisible to the C64.

    write(outdir, B=32, family='81') -> (talker include, listener include)
    write2(outdir, B=32) -> the same for the 2-bit variant (clusters of 1581s)

Every node keeps DATA low (busy) throughout, so the C64 still sees the frame computing; everything
goes on CLK. Per block of B bytes: a handshake (CLK released by every node: all ready) and a sync
edge (the talker pulls CLK low), then per byte eight windows of one bit (CLK low: 1), MSB first: 14
drive cycles each, the eighth longer for the loop. The talker keeps a nibble in A's bits 0-3 and
shifts it left: the data bit is always in bit 3 (CLK out). Bit 1 (DATA out) may vary, as every
listener holds DATA low anyway.

Constant time, without branches that depend on the data. The cycle counts are the same on every
type: the 1570 and 1571 (2 MHz) exchange with 1581s; a 1541 (1 MHz) exchanges with 1541s, and with
2 MHz drives that run the slow code.

talker: the code from just after the sync write (T0) to the hold write after the block (CLK low,
after every listener's last read) and the pad until every listener's busy write is past. listener:
from just after the read that saw the sync to the busy write after the block. The loops, xt5 to xte5
and xl5 to xle5, must each stay in one page. tools/peergen.py schedules (place).
"""

import itertools
import os

import peergen
from peergen import Timing, place, write_include

HOLD = 10  # the port after a block on a 1581: DATA and CLK low

SHORT = 14  # the short windows
READ = 4  # a listener reads this far into a window; it sees the sync up to 7 late
SYNC = 20  # the first window at T0 + SYNC


class OneBit:
    """The code for one drive: windows, offsets and the listeners' jitter are in units of the
    protocol's time, instructions in the drive's cycles.

    family: '81', or '41' for the 1541 family. pack: code that may sit anywhere (no taken branch in
    the timed loops, 2 cycles a byte more), for small kernels. slow: 2 MHz code at a 1541's timing, 2
    cycles a unit, for a 1581 on a cluster with a 1541: every access at the same microsecond."""

    def __init__(self, family, pack, slow, long_window):
        self.family, self.pack = family, pack
        self.unit, self.suffix = (2, 's') if slow else (1, '')
        self.start = [SHORT * k for k in range(8)]
        self.byte = SHORT * 7 + long_window
        # the port's other output bits: a 1541's ATNA (bit 4) stays set while the C64 holds ATN
        self.mask = 'and #$0f' if family == '81' else 'ora #$10'
        self.hold = HOLD if family == '81' else HOLD | 0x10
        self.delays = 0

    def filler(self, n):
        """n cycles without side effects on A, Y, the flags' use or the port; X may change"""
        out = []
        if self.pack:  # jsr to an rts (12 cycles, 3 bytes), pha pla (7 cycles; the carry kept)
            while n >= 12 and n - 12 != 1:
                out.append('jsr xgr5')
                n -= 12
            while n >= 7 and n - 7 != 1:
                out += ['pha', 'pla']
                n -= 7
        elif n >= 12:  # a delay loop: ldx #k takes 5 k + 1 cycles
            k = max(k for k in range(1, (n - 1) // 5 + 1) if n - 5 * k - 1 != 1)
            self.delays += 1
            label = f'xd{self.suffix}{self.delays}5'
            out = [f'ldx #{k}', label, 'dex', f'bne {label}']
            n -= 5 * k + 1
        return out + peergen.filler(n)

    def loop(self, name, items, first):
        """the loop over a block's bytes; first: the cycles of its first instructions up to their
        access"""
        lines, end = place(items, self.filler)
        label, out = f'{name}{self.suffix}5', f'{name}e{self.suffix}5'
        # cpy wend, then beq (not taken) and jmp, or bne (taken)
        tail = 3 + (2 + 3 if self.pack else 3) + first
        lines = [label, *lines, *self.filler(self.unit * self.byte - end - tail), 'cpy wend']
        if self.pack:
            return [*lines, f'beq {out}', f'jmp {label}', out]
        return [*lines, f'bne {label}', out]

    def talker(self, B):
        unit = self.unit
        atna = [(self.mask, 2, None)] if self.family == '41' else []
        items = []
        for k in range(8):  # the bit in A's bit 3: 1 pulls CLK low
            if k == 0:  # A holds the byte
                items += [('lsr a', 2, None)] * 4 + atna
            else:
                items += [('lda t', 3, None) if k == 4 else ('asl a', 2, None)]
                items += [(self.mask, 2, None)]
            items.append(('sta PORT', 4, (3, unit * self.start[k])))
        items += [('iny', 2, None), ('lda (ptr),y', 5, None), ('sta t', 3, None)]  # the next byte
        first = 4 * 2 + 2 * len(atna) + 3
        lead = self.filler(unit * SYNC - 1 - first - 3) + ['lda t']  # the sync write ends at T0 + 1
        loop = self.loop('xt', items, first)
        # the way out ends where the next byte's first write would be, without the first
        # instructions, and 1 cycle (bne) or 2 (beq; 3 across a page: later is safe) less
        following = unit * (SYNC + B * self.byte)
        hold = following - first - (2 if self.pack else 1) + 2 + 3  # lda #, sta PORT's write
        last_read = unit * (SYNC + (B - 1) * self.byte + self.start[7] + READ + 8)
        if hold <= last_read:
            raise Timing(f'CLK would be held at {hold}, the last read is at {last_read}')
        busy = unit * (8 + SYNC + READ + B * self.byte + 1 + 2)  # the latest listener's busy write
        pad = busy + unit * 8 - (hold + 1)
        return [*lead, *loop, f'lda #{self.hold}', 'sta PORT', *self.filler(max(pad, 2))]

    def listener(self, B):
        items = []
        for k in range(8):  # the carry: CLK low
            items += [
                ('lda PORT', 4, (3, self.unit * self.start[k])),
                ('and #4', 2, None),
                ('cmp #4', 2, None),
                # 14 cycles a bit, so that no gap of 1 is left
                ('rol t', 5, None) if k == 7 else ('rol @w t', 6, None),
            ]
        items += [('lda t', 3, None), ('sta (ptr),y', 6, None), ('iny', 2, None)]
        lead = self.filler(self.unit * (SYNC + READ) - 6)  # the fall-through ends at R + 3
        return [*lead, *self.loop('xl', items, 3), f'lda #{self.hold}', 'sta PORT']


def long_window(B):
    """the shortest eighth window that every variant fits: one timing for all, so that any two of
    them exchange with each other"""
    for window in range(SHORT, 48):
        try:
            for family, pack, slow in itertools.product(('81', '41'), (False, True), (False, True)):
                code = OneBit(family, pack, slow, window)
                code.talker(B)
                code.listener(B)
            return window
        except Timing:
            continue
    raise Timing('no long window fits')


def write(outdir, B=32, family='81', slow=False):
    """the talker's and the listener's block code as include files; returns their paths. slow: for a
    1581 on a cluster with a 1541. The 1541 family's code and the slow code need no page alignment"""
    pack = family == '41' or slow
    code = OneBit(family, pack, slow, long_window(B))
    kind = ('' if family == '81' else '41') + code.suffix
    packed = [] if slow else [f'XG_PACKED = {int(pack)}']
    talk = os.path.join(outdir, f'xchg-talk{kind}.inc')
    listen = os.path.join(outdir, f'xchg-list{kind}.inc')
    return write_include(talk, packed + code.talker(B)), write_include(listen, code.listener(B))


# ---- the 2-bit variant ----
# Peer windows' coding (tools/peergen.py: 2 bits a window, DATA and CLK, low for 1; the listener
# decodes as it reads) inside a frame. The listeners release DATA after the sync edge, so the talker
# drives both lines. As soon as every listener has read a byte's fourth window the talker pulls DATA
# low again, the guard, and keeps it low for at least LOW drive cycles before the next byte: DATA is
# released for at most about 64 drive cycles (32 microseconds) at a time. The C64's check (wf_xdeb,
# src/c64/resident.s) reads DATA 9 times 6 cycles apart and times the reads, so it cannot step over
# a guard nor find 9 released reads inside one byte. Block, handshake and busy writes as above.
START2 = (0, 17, 34, 51)
READ2 = 5
GUARD = 2  # DATA low, CLK released
LOW = 40  # the guard's least length: 20 microseconds
# the guard comes this much after the latest listener's read (with 0 the last read lost a window
# now and then, x64sc)
MARGIN = 5
RELEASED = 80  # DATA released at most this long; wf_xdeb's 9 reads span 97 drive cycles


def filler2(n):
    """n cycles in few bytes, A, X, Y and the flags kept: jsr to xd12 .. xd48 (xchg81blk.inc: a
    chain of rts, 12 cycles each, 3 bytes a call), then nops"""
    out = []
    while n >= 12:
        k = min(n // 12, 4)
        if n - 12 * k == 1:
            k -= 1
            if k == 0:
                break
        out.append(f'jsr xd{12 * k}')
        n -= 12 * k
    return out + peergen.filler(n)


def loop2(name, items, byte, first):
    lines, end = place(items, filler2)
    return [
        f'{name}5', *lines, *filler2(byte - end - (3 + 3 + first)), 'cpy wend', f'bne {name}5',
        f'{name}e5',
    ]  # fmt: skip


def talker2(B, byte):
    head = [
        ('lda X2E0,x', 4, None), ('sta PORT', 4, (3, START2[0])), ('iny', 2, None),
        ('lda X2E1,x', 4, None), ('sta PORT', 4, (3, START2[1])), ('ldx hidx', 4, None),
        ('lda X2E0,x', 4, None), ('sta PORT', 4, (3, START2[2])), ('lda X2E1,x', 4, None),
        ('sta PORT', 4, (3, START2[3])),
        ('.byte $b3, ptr', 5, None),  # lax (ptr),y as bytes: kernels may be built as 6502
    ]  # fmt: skip
    tail = [
        ('txa', 2, None), ('lsr a', 2, None), ('lsr a', 2, None), ('lsr a', 2, None),
        ('lsr a', 2, None), ('sta hidx', 4, None), ('lda #$0f', 2, None),
        ('.byte $cb, 0', 2, None),  # sbx #0: X = the low nibble
    ]  # fmt: skip
    # after every listener's read of the fourth window, the latest 7 cycles late
    earliest = START2[3] + READ2 + 8 + MARGIN
    for guard in range(earliest, earliest + 40):
        items = [*head, (f'lda #{GUARD}', 2, None), ('sta PORT', 4, (3, guard)), *tail]
        try:
            place(items, filler2)
            break
        except Timing:
            continue
    if byte - guard < LOW or guard + 1 > RELEASED:
        raise Timing(f'the guard: {byte - guard} cycles, after {guard + 1}')
    lead = filler2(SYNC - 1 - 7)  # the sync write ends at T0 + 1; lda X2E0,x and the write's offset
    loop = loop2('xu', items, byte, 4 + 3)
    last = SYNC + (B - 1) * byte  # the last byte's first write
    hold = last + byte - 4 - 3 + 2 + 3  # bne not taken; lda #, sta PORT's write
    if hold <= last + START2[3] + READ2 + 8:
        raise Timing('CLK would be held before the last read')
    busy = 8 + SYNC + READ2 + B * byte + 1 + 2  # the latest listener's busy write
    pad = busy + 8 - (hold + 1)
    return [*lead, *loop, f'lda #{HOLD}', 'sta PORT', *filler2(max(pad, 2))]


def listener2(B, byte):
    items = [
        ('lda PORT', 4, (3, START2[0])), ('and #5', 2, None), ('sta t', 3, None),
        ('lda PORT', 4, (3, START2[1])), ('and #5', 2, None), ('asl a', 2, None),
        ('ora t', 3, None), ('sta t', 3, None),
        ('lda PORT', 4, (3, START2[2])), ('and #5', 2, None), ('sta hidx', 4, None),
        ('lda PORT', 4, (3, START2[3])), ('and #5', 2, None), ('asl a', 2, None),
        ('ora hidx', 4, None), ('asl a', 2, None), ('asl a', 2, None), ('asl a', 2, None),
        ('asl a', 2, None), ('ora t', 3, None), ('sta (ptr),y', 6, None), ('iny', 2, None),
    ]  # fmt: skip
    # the fall-through ends at R + 3; the lines released (6 cycles), then the first read
    lead = ['lda #0', 'sta PORT', *filler2(SYNC + READ2 - 6 - 6)]
    return [*lead, *loop2('xv', items, byte, 3), f'lda #{HOLD}', 'sta PORT']


def write2(outdir, B=32):
    """the 2-bit variant's talker and listener as include files; returns their paths"""
    for window in range(30, 64):  # the shortest fourth window that fits
        byte = START2[3] + window
        try:
            talk, listen = talker2(B, byte), listener2(B, byte)
            break
        except Timing:
            continue
    else:
        raise Timing('no long window fits')
    return (
        write_include(os.path.join(outdir, 'xchg2-talk.inc'), talk),
        write_include(os.path.join(outdir, 'xchg2-list.inc'), listen),
    )
