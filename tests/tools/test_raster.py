"""tools/raster.py in py65: random chains for one C64 and for both, each followed event by event
through its own interrupt handlers on a PAL and on an NTSC C64. The events must come on the lines,
in the order and with the player's calls that events() plans for that machine. Needs 64tass, no
emulator.

    python3 -m unittest discover -s tests/tools -p test_raster.py
"""

import random
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from py65.devices.mpu6502 import MPU
from py65.memory import ObservableMemory

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import raster
from build import label

HOST = """
RC_ZP   = $f0
RC_PLAY = play
RC_POLL = poll
        * = $1000
        .include "chain.inc"
play    inc $f8
        rts
poll    inc $f9
        rts
RC_VALS .fill 2 * RC_BUFLEN, 7
"""


class Machine:
    """rc_init on a PAL or NTSC C64, then one interrupt after the other."""

    def __init__(self, image, sym, ntsc):
        self.vic = [0x1B if ntsc else 0x9B, 0x20]  # line 32 for ever, or line 288
        mem = ObservableMemory()
        mem.write(0x1000, list(image))
        mem.subscribe_to_read([0xD011], lambda a: self.vic[0])
        mem.subscribe_to_read([0xD012], lambda a: self.vic[1])
        self.next = [0, 0]
        mem.subscribe_to_write([0xD011], lambda a, v: self.next.__setitem__(0, v))
        mem.subscribe_to_write([0xD012], lambda a, v: self.next.__setitem__(1, v))
        self.mem, self.cpu = mem, MPU(memory=mem)
        self.cpu.sp = 0xFF
        self.cpu.stPushWord(0x0FFE)
        self.cpu.pc = sym('rc_init')
        self.until(0x0FFF)

    def until(self, pc):
        for _ in range(300000):
            if self.cpu.pc == pc:
                return
            self.cpu.step()
        raise AssertionError('did not return')

    def line(self):
        return self.next[1] | (self.next[0] >> 7) << 8

    def interrupt(self):
        self.cpu.pc = 0x0FF0
        self.cpu.stPushWord(self.cpu.pc)
        self.cpu.stPush(self.cpu.p)
        self.cpu.p |= 4
        self.cpu.pc = self.mem[0xFFFE] | self.mem[0xFFFF] << 8
        self.until(0x0FF0)


class RasterTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)
        (self.out / 'host.s').write_text(HOST)

    def assemble(self, source):
        (self.out / 'chain.inc').write_text(source)
        subprocess.run(
            [
                '64tass', '-q', '-Wno-portable', '-b', '-o', self.out / 'h.bin', '-l',
                self.out / 'h.lbl', self.out / 'host.s',
            ],
            check=True,
        )  # fmt: skip
        return (self.out / 'h.bin').read_bytes(), lambda name: label(self.out / 'h.lbl', name)

    def follow(self, options, system, ntsc):
        image, sym = self.assemble(raster.chain(**options, system=system))
        lines_s = [l for l, _ in options['splits']]
        lines, kinds, rides = raster.events(
            lines_s, options['ticks'], options['flip'], 'ntsc' if ntsc else 'pal'
        )
        m = Machine(image, sym, ntsc)
        if system == 'both':
            self.assertEqual(m.mem[sym('rc_ntsc')], ntsc)
        frames, calls = 12, 0
        for frame in range(frames):
            for line, kind in zip(lines, kinds):
                self.assertEqual(m.line(), line)
                before = m.mem[sym('rc_frames')], m.mem[0xF8], m.mem[0xF9]
                m.interrupt()
                after = m.mem[sym('rc_frames')], m.mem[0xF8], m.mem[0xF9]
                tick = kind[0] == 'tick' or line in rides
                calls += tick
                self.assertEqual(after[0] - before[0], kind[0] == 'flip')
                skip = options['ntsc_skip'] if ntsc else 0
                self.assertEqual(after[1] - before[1], tick and not (skip and calls % skip == 0))
                self.assertEqual((after[2] - before[2]) & 255, tick and options['poll'])
        self.assertEqual(calls, frames * options['ticks'])
        self.assertEqual(m.mem[sym('rc_ticks')], m.mem[0xF8])

    def test_chains(self):
        r = random.Random(194)
        done = 0
        while done < 24:
            rows = done % 4 == 0
            n = 25 if rows else r.randrange(1, 9)
            regs = ('$d021',) if rows else ('$d021', '$d016')[: r.randrange(1, 3)]
            at = [50 + 8 * k for k in range(25)] if rows else sorted(r.sample(range(50, 246, 5), n))
            options = dict(
                splits=[(l, regs) for l in at],
                ticks=r.randrange(1, 9),
                flip=251,
                colram=rows,
                poll=bool(r.randrange(2)),
                ntsc_skip=r.choice((0, 6)),
            )
            try:
                for s in ('pal', 'ntsc'):
                    raster.events(at, options['ticks'], 251, s)
            except ValueError:
                continue  # no room for the ticks
            with self.subTest(options=options):
                for system, ntsc in (
                    ('both', False),
                    ('both', True),
                    ('pal', False),
                    ('ntsc', True),
                ):
                    self.follow(options, system, ntsc)
            done += 1

    def test_lines_an_ntsc_c64_does_not_have(self):
        for flip, splits in ((270, [100]), (251, [100, 265])):
            args = dict(splits=[(l, ('$d021',)) for l in splits], ticks=1, flip=flip)
            raster.chain(**args)
            for system in ('ntsc', 'both'):
                with self.assertRaisesRegex(ValueError, 'the last raster line for an event is 261'):
                    raster.chain(**args, system=system)


if __name__ == '__main__':
    unittest.main()
