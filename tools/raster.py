"""The raster chain and the flip service (docs/raster.md), for parts that show double-buffered
pictures with raster splits while music plays at several calls per frame.

    import raster
    src = raster.chain(splits=[(50 + 8 * r, ('$d021',)) for r in range(25)], ticks=8, flip=251,
                       colram=True)
    open('chain.inc', 'w').write(src)

The generated 64tass source has one handler per raster event, each chaining to the next through the
hardware IRQ vector ($fffe: run it with $01 = $35 or $34, the CIA interrupts off). A split's handler
sets up the next event, then writes its registers from immediate operands; a flip rewrites those
operands from the requested buffer.

system: 'pal' (312 lines), 'ntsc' (263, and the old boards' 262) or 'both', one program for all:
rc_init looks which C64 it runs on and moves the events to that machine's lines.

ticks: the player's calls per frame, evenly spaced. A tick inside the splits rides on the split at
or before it (played after its writes), one in the border is its own event. The player runs with
interrupts enabled, so splits keep their lines; a tick that comes while it still runs is played
right after it (rc_pend).

The part defines before including:
  RC_PLAY     the player's call, or an rts
  RC_VALS     the value table: two buffers of RC_BUFLEN bytes, below
  RC_ZP       3 bytes of zero page
  RC_POLL     with poll=True: wf_poll, the cluster served from the ticks while the program computes

The include gives:
  rc_init     start the chain (with interrupts disabled; then cli); with system 'both' it takes up
              to four frames to look, and rc_ntsc then is 1 on an NTSC C64
  rc_show     A = the buffer (0, 1) to show from the next flip line; returns at once
  rc_frames   frames since rc_init (word)
  rc_ticks    player calls (word)
  rc_shown    the buffer on screen
  rc_req      $80 while a show waits for the flip line

The value table, buffer b at RC_VALS + b * RC_BUFLEN: +0 $d018, then for split k its registers'
values at RC_SPLITV + k * nregs + j, and with colram the colour RAM value of each of the 25 rows at
RC_CRAM + r (one colour for the whole row).

With colram the splits must be those of the 25 character rows, in order (split r before row r). The
flip writes row 0, and on the frame of a flip split r rewrites row r + 1 ahead of the beam, so a row
never shows the other buffer's colours.
"""

import re
from pathlib import Path

FRAME = {'pal': 312, 'ntsc': 263}  # raster lines
# the last line an event may take (the old NTSC boards have 262 lines)
LAST = {'pal': 311, 'ntsc': 261}


def events(split_lines, ticks, flip, system='pal'):
    """(lines, kinds) of a frame's events: kind = ('split', k), ('flip',), ('tick',); a tick in
    the splits' range rides on the split at or before it (returned in `rides`)"""
    frame = FRAME[system]
    first, last = min(split_lines), max(split_lines)
    if max(last, flip) > LAST[system]:
        raise ValueError(f'{system}: the last raster line for an event is {LAST[system]}')
    occupied = set(split_lines) | {flip}
    for t0 in range(frame // ticks):
        tl = [t0 + frame * k // ticks for k in range(ticks)]
        rides, border = set(), []
        for t in tl:
            if first <= t <= last + 8:
                rides.add(max(l for l in split_lines if l <= t))
            else:
                border.append(t)
        lines = sorted(occupied | set(border))
        ok = not set(border) & occupied and lines[-1] <= LAST[system]
        for t in border:  # a border tick: 10 lines after the event before it, 2 before the next
            i = lines.index(t)
            before = (t - lines[i - 1]) % frame
            after = (lines[(i + 1) % len(lines)] - t) % frame
            ok &= before >= 10 and after >= 2
        if ok and len(rides) + len(border) == ticks:
            break
    else:
        raise ValueError(f'{system}: no tick phase fits the splits')
    kinds = []
    for l in lines:
        if l == flip:
            kinds.append(('flip',))
        elif l in split_lines:
            kinds.append(('split', split_lines.index(l)))
        else:
            kinds.append(('tick',))
    return lines, kinds, rides


def ntsc_moves(splits, ticks, flip, d011):
    """For system 'both': PAL's events (lines, kinds, rides), how many handlers there are, and what
    an NTSC C64 changes: {handler: (next handler, its line, $d011)}, the first event the same way,
    the splits that a tick rides on"""
    lines_s = [l for l, _ in splits]
    pal = events(lines_s, ticks, flip)
    lines, kinds, rides = events(lines_s, ticks, flip, 'ntsc')
    where = {k: i for i, k in enumerate(pal[1]) if k[0] != 'tick'}
    spare = [i for i, k in enumerate(pal[1]) if k[0] == 'tick']
    count, order = len(pal[1]), []
    for k in kinds:  # each NTSC event's handler: a split's and the flip's their own, any tick's
        if k[0] == 'tick' and not spare:
            order.append(count)  # more ticks in the border than on PAL: a handler only NTSC reaches
            count += 1
        else:
            order.append(spare.pop(0) if k[0] == 'tick' else where[k])
    at = [(h, l & 255, d011 & 0x7F | (l >> 8) << 7) for h, l in zip(order, lines)]
    return pal, count, {order[i]: at[(i + 1) % len(at)] for i in range(len(at))}, at[0], rides


def code(text):
    """the lines of a triple-quoted block of 64tass source"""
    return text[1:-1].split('\n')


FLIP = code("""
rc_flipev
        txa
        pha
        tya
        pha
        inc rc_frames
        bne +
        inc rc_frames + 1
+       lda rc_req
        bmi +
        jmp rc_fl_out
+       lda rc_req
        and #1
        sta rc_shown
        tax
        ldy rc_boff,x
        lda RC_VALS,y
        sta $d018
""")
FLIP_COLOUR = code("""
        lda RC_VALS + RC_CRAM,y
        ldx #39
-       sta $d800,x
        dex
        bpl -
        lda #1
        sta rc_chase
""")
FLIP_END = code("""
        lda #0
        sta rc_req
rc_fl_out
        pla
        tay
        pla
        tax
        pla
        rti

""")
TICK = code("""
; a tick: the player with interrupts enabled; one that comes meanwhile is played after it
rc_tick txa
        pha
        tya
        pha
""")
TICK_SKIP = code("""
        lda rc_skip            ; an NTSC C64: every rc_skip-th tick without the player
        beq +
        dec rc_skipn
        bne +
        sta rc_skipn
        jmp {out}
+
""")
TICK_PLAY = code("""
        lda rc_inplay
        beq +
        inc rc_pend
        jmp rc_tk_out
+       inc rc_inplay
        cli
-       jsr RC_PLAY
        inc rc_ticks
        bne +
        inc rc_ticks + 1
+       lda rc_pend
        beq +
        dec rc_pend
        jmp -
+       lda #0
        sta rc_inplay
""")
TICK_POLL = code("""
        lda rc_inpoll
        bne rc_tk_out
        inc rc_inpoll
        jsr RC_POLL
        dec rc_inpoll
""")
TICK_END = code("""
rc_tk_out
        pla
        tay
        pla
        tax
        pla
        rti

""")
POLL_ALONE = code("""
; a tick without the player still polls, unless it cut the player off
rc_noplay lda rc_inplay
        bne rc_tk_out
        lda rc_inpoll
        bne rc_tk_out
        inc rc_inpoll
        cli
        jsr RC_POLL
        dec rc_inpoll
        jmp rc_tk_out

""")
MOVE_EVENTS = code("""
; On an NTSC C64 it first moves the events (rc_ptl, rc_pth, rc_ptv: address, byte)
rc_init jsr rc_isntsc
        lda #0
        rol a
        sta rc_ntsc
        beq rc_go
        ldx #{last}
-       lda rc_ptl,x
        sta rc_pts + 1
        lda rc_pth,x
        sta rc_pts + 2
        lda rc_ptv,x
rc_pts  sta $ffff
        dex
        cpx #$ff
        bne -
rc_go   lda #0
""")
INIT = code("""
        sta rc_chase
        sta rc_inplay
        sta rc_pend
        sta rc_req
        sta rc_frames
        sta rc_frames + 1
        sta rc_ticks
        sta rc_ticks + 1
rc_first lda #<rc_ev0
        sta $fffe
        lda #>rc_ev0
        sta $ffff
        lda #{line}
        sta $d012
        lda #{control}
        sta $d011
        lda #1
        sta $d01a
        sta $d019
        rts

; rc_show: A = the buffer to show from the next flip line
rc_show ora #$80
        sta rc_req
        rts

rc_boff .byte 0, RC_BUFLEN
rc_frames .word 0
rc_ticks .word 0
rc_shown .byte 0
rc_req  .byte 0
rc_inpoll .byte 0
""")


class Chain:
    """The source of one chain, event by event; its arguments are chain()'s."""

    def __init__(self, splits, ticks, flip, colram, pad, d011, poll, system, ntsc_skip):
        lines = [line for line, _ in splits]
        assert lines == sorted(set(lines)), 'the splits must be in line order'
        self.nregs = len(splits[0][1])
        assert all(len(r) == self.nregs for _, r in splits), 'every split writes as many registers'
        assert not colram or len(splits) == 25, 'the colour RAM chase needs a split per row'
        self.splits, self.colram, self.pad, self.d011, self.poll = splits, colram, pad, d011, poll
        self.both = system == 'both'
        self.skip = ntsc_skip if system != 'pal' else 0
        # with system 'both': what an NTSC C64 changes
        self.moves, self.patches = {}, []  # the patches: (address, byte)
        if self.both:
            events_pal, self.count, self.moves, self.begin, self.rides_ntsc = ntsc_moves(
                splits, ticks, flip, d011
            )
            self.lines, self.kinds, self.rides = events_pal
        else:
            self.lines, self.kinds, self.rides = events(lines, ticks, flip, system)
            self.count, self.rides_ntsc = len(self.lines), self.rides

    def control(self, line):
        """$d011 for an event at this line"""
        return self.d011 & 0x7F | (line >> 8) << 7

    def patch(self, address, pal, ntsc):
        if pal != ntsc:
            self.patches.append((address, f'${ntsc:02x}'))

    def patch_jump(self, low, high, label):
        self.patches += [(low, f'<{label}'), (high, f'>{label}')]

    def header(self):
        values = 1 + len(self.splits) * self.nregs
        return code(f"""
; generated by tools/raster.py chain(): the raster chain and the flip service
RC_BUFLEN = {values + (25 if self.colram else 0)}
RC_SPLITV = 1
RC_CRAM = {values}
RC_NREGS = {self.nregs}
RC_EVENTS = {len(self.lines)}
rc_chase = RC_ZP              ; 1: this frame the splits rewrite colour RAM a row ahead
rc_inplay = RC_ZP + 1         ; the player runs
rc_pend = RC_ZP + 2           ; ticks that came meanwhile

""")

    def event(self, i):
        """a handler: it sets up the next event, then does its own work"""
        following = (i + 1) % len(self.lines)
        line = self.lines[following]
        if i in self.moves:  # the operands of the instructions below
            to, ntsc_line, control = self.moves[i]
            if to != following:
                self.patch_jump(f'rc_ev{i} + 2', f'rc_ev{i} + 7', f'rc_ev{to}')
            self.patch(f'rc_ev{i} + 12', line & 255, ntsc_line)
            self.patch(f'rc_ev{i} + 17', self.control(line), control)
        out = code(f"""
rc_ev{i}  pha
        lda #<rc_ev{following}
        sta $fffe
        lda #>rc_ev{following}
        sta $ffff
        lda #{line & 255}
        sta $d012
        lda #${self.control(line):02x}
        sta $d011
        asl $d019
""")
        # the events past PAL's are ticks that only an NTSC C64 reaches
        kind = self.kinds[i] if i < len(self.kinds) else ('tick',)
        if kind[0] == 'split':
            return out + self.split(kind[1], self.lines[i])
        return out + [f'        jmp {"rc_tick" if kind[0] == "tick" else "rc_flipev"}']

    def split(self, k, line):
        """split k's writes, then a tick that rides on it, and the colour RAM chase"""
        out = ['        nop'] * self.pad
        for j, register in enumerate(self.splits[k][1]):
            out += [f'rc_v{k}_{j}  lda #0', f'        sta {register}']
        rides, rides_ntsc = line in self.rides, line in self.rides_ntsc
        tail = ['        jmp rc_tick'] if rides else ['        pla', '        rti']
        if rides != rides_ntsc:
            names = ('rc_noride', 'rc_tick')
            tail = [f'rc_rj{k}  jmp {names[rides]}']
            self.patch_jump(f'rc_rj{k} + 1', f'rc_rj{k} + 2', names[rides_ntsc])
        if not self.colram:
            return out + tail
        if k == 24:
            return out + ['        lda #0', '        sta rc_chase', *tail]
        out += ['        lda rc_chase', f'        bne rc_ch{k}', f'rc_rt{k}', *tail]
        return out + code(f"""
rc_ch{k}  tya
        pha
rc_cr{k + 1}  lda #0
        ldy #39
-       sta $d800 + {40 * (k + 1)},y
        dey
        bpl -
        pla
        tay
        jmp rc_rt{k}
""")

    def flip(self):
        """the flip line: the requested buffer's values into the operands, $d018, row 0"""
        out = ['', *FLIP]
        for k in range(len(self.splits)):
            for j in range(self.nregs):
                out.append(f'        lda RC_VALS + RC_SPLITV + {k * self.nregs + j},y')
                out.append(f'        sta rc_v{k}_{j} + 1')
        if self.colram:
            for r in range(1, 25):
                out += [f'        lda RC_VALS + RC_CRAM + {r},y', f'        sta rc_cr{r} + 1']
            out += FLIP_COLOUR
        return out + FLIP_END

    def tick(self):
        out = list(TICK)
        if self.skip:
            out += [s.format(out='rc_noplay' if self.poll else 'rc_tk_out') for s in TICK_SKIP]
        out += TICK_PLAY + (TICK_POLL if self.poll else []) + TICK_END
        if self.poll and self.skip:
            out += POLL_ALONE
        if self.rides != self.rides_ntsc:
            out += ['rc_noride pla', '        rti', '']
        return out

    def init(self):
        first = self.lines[0]
        out = [
            '; rc_init: the chain from its first event (call with interrupts disabled, then cli)'
        ]
        if self.both:
            to, line, control = self.begin
            if to:
                self.patch_jump('rc_first + 1', 'rc_first + 6', f'rc_ev{to}')
            self.patch('rc_first + 11', first & 255, line)
            self.patch('rc_first + 16', self.control(first), control)
            if self.skip:
                self.patches.append(('rc_skip', f'{self.skip}'))
            if not self.patches:  # one tick, say: the same lines on both
                self.patches.append(('rc_ntsc', '1'))
            assert len(self.patches) < 256
            out += [s.format(last=len(self.patches) - 1) for s in MOVE_EVENTS]
        else:
            out.append('rc_init lda #0')
        out += [s.format(line=first & 255, control=f'${self.control(first):02x}') for s in INIT]
        if self.skip:
            out += [f'rc_skip .byte {0 if self.both else self.skip}', f'rc_skipn .byte {self.skip}']
        return out + (self.ntsc_tables() if self.both else [])

    def ntsc_tables(self):
        """what to patch on an NTSC C64, and the routine that recognises one (a copy: the program
        may have another)"""
        where, bytes_ = zip(*self.patches)
        source = (Path(__file__).resolve().parents[1] / 'src' / 'c64' / 'isntsc.inc').read_text()
        source = re.sub(r'^;.*\n', '', source, flags=re.M).rstrip()
        return [
            'rc_ntsc .byte 0',
            'rc_ptl .byte ' + ', '.join(f'<({a})' for a in where),
            'rc_pth .byte ' + ', '.join(f'>({a})' for a in where),
            'rc_ptv .byte ' + ', '.join(bytes_),
            source.replace('isntsc ', 'rc_isntsc ', 1),
        ]

    def source(self):
        out = self.header()
        for i in range(self.count):
            out += self.event(i)
        return '\n'.join(out + self.flip() + self.tick() + self.init()) + '\n'


def chain(
    splits, ticks=8, flip=251, colram=False, pad=5, d011=0x1B, poll=False, system='pal', ntsc_skip=0
):
    """64tass source of the chain.

    splits     [(line, (register, ...)), ...] in line order
    ticks      player calls per frame
    flip       the flip line
    colram     the colour RAM chase of the 25 rows
    pad        nops before a split's writes
    d011       the $d011 value the chain writes (bit 7 is set for lines past 255)
    poll       after the player each tick calls RC_POLL with interrupts enabled, once at a time;
               ticks that come meanwhile play on time
    system     'pal', 'ntsc' or 'both' (above)
    ntsc_skip  on an NTSC C64 every so many-th tick does not call the player: 6 plays a tune made
               for PAL's 50 frames a second at its own speed
    """
    return Chain(splits, ticks, flip, colram, pad, d011, poll, system, ntsc_skip).source()


if __name__ == '__main__':
    import sys

    sys.stdout.write(chain([(50 + 8 * r, ('$d021',)) for r in range(25)], colram=True))
