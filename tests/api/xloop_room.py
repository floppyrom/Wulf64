"""Where xl_make (include/wfxloop.inc) writes its receive loops, checked in py65: regions that end
anywhere, up to $FFFF, and regions of any size, also too small for a byte.

    python3 tests/api/xloop_room.py

Python works out the place of every byte's code. xl_make must agree, write nowhere but in the
regions and its own memory, and return C = 1 when the regions are too small. Then every routine
runs: it must store all of its bytes and return. Negative control: with a check of the room that
always says yes, regions that end at $FFFA must go wrong."""

import sys
import tempfile
from pathlib import Path

from py65.devices.mpu6502 import MPU

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
from build import label, tass

RESIDENT, CODE, DEST, TAB, ZP = 0x2000, 0x1000, [0x4000, 0x4120], 0x3000, 0xFB
BYTES = 3  # a block
SOURCE = f"""
WF_RESIDENT = ${RESIDENT:x}
WF_SETUP = $6000
        .include "wulf64.inc"
XL_N    = {len(DEST)}
XL_DEST = {DEST}
XL_MAX  = [{BYTES}] x XL_N
XL_VARLEN = 0
XL_REG  = [$c000, $c000, $c000] ; (each case sets its own)
XL_REGE = [$cfff, $cfff, $cfff]
XL_TAB  = ${TAB:x}
XL_ZP   = ${ZP:x}
        * = ${CODE:x}
        .include "wfxloop.inc"
own_end
"""


class Memory(list):
    """64 KB that notes the addresses written"""

    def __init__(self):
        super().__init__([0] * 0x10000)
        self.written = []

    def __setitem__(self, addr, value):
        if isinstance(addr, int):
            self.written.append(addr)
        super().__setitem__(addr, value)


class CPU(MPU):
    """a 6502 with the fast kind's lax and sax"""

    def step(self):
        op = self.memory[self.pc]
        if op not in (0xAF, 0x8F):
            return super().step()
        addr = self.memory[self.pc + 1] | self.memory[self.pc + 2] << 8
        if op == 0xAF:
            self.a = self.x = self.memory[addr]
            self.FlagsNZ(self.a)
        else:
            self.memory[addr] = self.a & self.x
        self.pc += 3


class Loops:
    """wfxloop.inc assembled with XL_NOP = nop, for the eor kind with or without its eor, or the
    fast kind"""

    def __init__(self, work, kind, nop):
        src, prg, labels = (Path(work) / f'room{nop}.{e}' for e in ('s', 'prg', 'lbl'))
        src.write_text(f'XL_NOP = {nop}\n' + SOURCE)
        tass(str(src), str(prg), labels=str(labels), prg=True)
        self.code = prg.read_bytes()[2:]
        self.sym = lambda name: label(labels, name)
        self.kind = kind
        self.size = {
            'eor': self.sym('XLL_ST'),
            'eor, bus key': self.sym('XLL_ST') - 2,
            'fast': self.sym('XLF_LEN'),
        }[kind]
        # what xl_make asks for
        self.need = 3 + (self.sym('XLF_LEN') if kind == 'fast' else self.sym('XLL_ST'))
        self.last = 1 + (self.sym('XLF_E1') if kind == 'fast' else nop + 6)  # a block's end

    def places(self, regions):
        """the place of every byte's code by block, None when the regions are too small"""
        left = [r for r in regions if r[1] - r[0] >= self.need]  # the others stay unused
        if not left:
            return None
        at, end = left.pop(0)
        out = []
        for _ in DEST:
            out.append([])
            for i in range(BYTES + 1):
                if at + self.need > end:
                    if not left:
                        return None
                    at, end = left.pop(0)
                out[-1].append(at)
                at += self.size if i < BYTES else self.last
        return out

    def call(self, cpu, entry):
        cpu.memory[0x200:0x203] = [0x20, entry & 255, entry >> 8]
        cpu.pc = 0x200
        for _ in range(200000):
            if cpu.pc == 0x203:
                return True
            cpu.step()
        return False

    def errors(self, regions, control=False):
        sym = self.sym
        mem = Memory()
        cpu = CPU(memory=mem)
        mem[CODE : CODE + len(self.code)] = self.code
        mem[sym('wf_xtype')] = sym('WF_T_FAST' if self.kind == 'fast' else 'WF_T_EOR')
        mem[0xDD00] = 3
        mem[sym('wf_bkeyv')] = 3 ^ 8 if self.kind == 'eor, bus key' else 0
        for i, (start, end) in enumerate(regions):
            for name, value in (
                ('xll_rl', start & 255),
                ('xll_rh', start >> 8),
                ('xll_el2', end & 255),
                ('xll_eh2', end >> 8),
            ):
                mem[sym(name) + 1 + i] = value
        if control:
            mem[sym('xll_fit') : sym('xll_fit') + 3] = [
                0x4C,
                sym('xll_fd') & 255,
                sym('xll_fd') >> 8,
            ]
        mem.written.clear()
        if not self.call(cpu, sym('xl_make')):
            return ['xl_make does not return']
        inside = {
            ZP,
            ZP + 1,
            sym('wf_xkind'),
            *range(0x100, 0x200),
            *range(CODE, sym('own_end')),
            *range(TAB, TAB + 512 * len(DEST)),
        }.union(*(range(*r) for r in regions))
        outside = sorted(set(mem.written) - inside)
        want = self.places(regions)
        found = []
        if outside:
            found.append(f'writes ${outside[0]:04x}-${outside[-1]:04x}')
        if cpu.p & 1 != (want is None):
            found.append(f'C = {cpu.p & 1}')
        if found or want is None:
            return found
        for u, row in enumerate(want):
            got = [
                mem[TAB + 512 * u + i] | mem[TAB + 512 * u + 256 + i] << 8 for i in range(BYTES + 1)
            ]
            if got != row:
                found.append(f'block {u} at {[hex(a) for a in got]}, not {[hex(a) for a in row]}')
        for u, dest in enumerate(DEST):
            mem[sym('wf_xdest')] = dest - 0x37 & 255
            mem.written.clear()
            done = self.call(cpu, sym('xl_ent'))
            stored = [a for a in mem.written if dest <= a < dest + 256]
            if not done or stored != list(range(dest, dest + BYTES)):
                found.append(
                    f'block {u}: '
                    + (f'stores {[hex(a) for a in stored]}' if done else 'does not return')
                )
        return found

    def cases(self):
        """three regions. One that ends at `end`, so long that its last byte's code comes at every
        distance from the end, then one far away, or too small for the rest; that region as the
        second one; and one that is almost empty, or just too small, or just not: as the first, the
        second and the last one"""
        far, none = (0xC000, 0xC800), (0xC900, 0xC900)
        for end in (0xFFFF, 0xFFFA, 0xD000):
            for length in range(2 * self.size, 3 * self.size + 3):
                yield (end - length, end), far, none
                yield (end - length, end), (0xC000, 0xC000 + 2 * self.size), none
                yield (0xC000, 0xC000 + 2 * self.size), (end - length, end), none
        for length in (-1, 0, 1, 2, 3, 4, self.need - 2, self.need - 1, self.need, self.need + 1):
            for start in (0x8000, 0xFFFF - max(length, 0)):
                small, some = (start, start + length), (0xB000, 0xB000 + 2 * self.size + 3)
                yield small, some, far
                yield some, small, far
                yield some, far, small
                yield small, (0x9000, 0x9000 + length), far
                yield some, small, none


def check():
    failed = False
    with tempfile.TemporaryDirectory() as work:
        for kind, nop in (('eor', 1), ('eor', 0), ('eor, bus key', 1), ('fast', 1)):
            loops = Loops(work, kind, nop)
            cases = list(loops.cases())
            bad = [(c, e) for c in cases if (e := loops.errors(c))]
            seen = [c for c in cases if c[0][1] == 0xFFFA and loops.errors(c, True)]
            failed |= bool(bad) or not seen
            print(
                'PASS' if seen and not bad else 'FAIL',
                f'{kind}, XL_NOP = {nop}: {len(cases)} sets of regions, '
                f'{len(bad)} wrong; without the check {len(seen)} of {sum(c[0][1] == 0xFFFA for c in cases)} go wrong',
            )
            for case, error in bad[:4]:
                print('     ', ', '.join(f'${a:04x}-${b:04x}' for a, b in case), '; '.join(error))
    sys.exit(failed)


if __name__ == '__main__':
    check()
