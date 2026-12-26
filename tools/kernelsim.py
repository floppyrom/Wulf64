"""A test bench for kernels: runs a kernel binary in Python (py65, no emulator), as the node core
would call it, and checks it against the rules in docs/kernels.md.

    from kernelsim import Kernel, check
    k = Kernel('build/k81.bin', '1581', labels='build/k81.lbl')   # loads it, runs k_init
    data = k.frame(7, first=0, count=10, nbytes=25)   # k_begin, k_frame: the bytes of units 0-9
    print(k.cycles)                                   # the drive cycles k_frame took

    kernels = {'1541': 'build/k41.bin', '1581': 'build/k81.bin'}
    check(kernels, model, units=40, nbytes=25, frames=range(70))

model(frame, unit) returns a unit's bytes. check() compares every unit of every frame for several
ways to share the units out, on RAM filled with different garbage, and prints the cycles. A mistake
raises KernelError, which says what, where (the nearest label) and in which frame:

  - a write outside the kernel's memory or to a wfn_* variable, an access to the bus port, the
    timers or the interrupts;
  - more stack than the 32 bytes a kernel has, code running outside the kernel, a call that never
    returns;
  - too few or too many bytes for the run, bytes that differ from the model;
  - bytes that depend on memory the kernel never set, on the node, or on the units computed before.

From the shell, without a model (everything but the bytes themselves), and where the time goes:

    python3 tools/kernelsim.py build/k81.bin --drive 1581 --units 40 --bytes 25 [--params 3]
                               [--labels build/k81.lbl --profile]

Kernels that use the in-frame exchange or the background libraries need the real cores: test those
in x64sc.
"""

import argparse
import bisect
import random
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gen_api import kernel_abi
from mpu6502x import MPU

DRIVES = ('1541', '1541-II', '1570', '1571', '1581')
STACK = 32  # a kernel's part of the stack page
EMIT_CYCLES = {'1541 family': 45, '1581': 31}  # wfn_emit after the jsr (docs/kernels.md)
FULL_CYCLES = 60  # wfn_full: the next block (the pass itself is not in it)
CLOCK = {'1541': 1.0, '1541-II': 1.0, '1570': 2.0, '1571': 2.0, '1581': 2.0}  # MHz
VARIABLES = (
    'wfn_devno', 'wfn_param', 'wfn_frame', 'wfn_first', 'wfn_count', 'wfn_index', 'wfn_bytes',
    'wfn_layout', 'wfn_slot',
)  # fmt: skip


class KernelError(Exception):
    """a kernel broke a rule"""


def family(drive):
    if drive not in DRIVES:
        raise ValueError(f'unknown drive {drive}: one of {", ".join(DRIVES)}')
    return '1581' if drive == '1581' else '1541 family'


class Memory(list):
    """the drive's 64 KB; a kernel's writes are checked"""

    def __init__(self, data, bench):
        super().__init__(data)
        self.bench = bench

    def __setitem__(self, a, v, store=list.__setitem__):
        if not self.bench.writable[a]:
            self.bench.bad_write(a)
        store(self, a, v)

    def poke(self, a, data):
        for i, b in enumerate(data):
            list.__setitem__(self, a + i, b)

    def peek(self, a):
        return self[a]


class Kernel:
    """a kernel binary (load address first) on a drive type.

    labels: a 64tass label file, for names in messages and the profile. q1: the job has WF_JF_Q1, so
    the kernel owns $0380-$06FF on a 1581. allow: more [start, end) ranges it may write
    (WF_KS_BIG81's window, node state). seed: the garbage in RAM at the start. strict=False: only
    run it."""

    def __init__(
        self,
        path,
        drive='1581',
        *,
        labels=None,
        q1=False,
        allow=(),
        seed=1,
        strict=True,
        limit=40_000_000,
    ):
        self.drive, self.family, self.strict, self.limit = drive, family(drive), strict, limit
        self.abi = {v['name']: v['value'] for v in kernel_abi()[self.family]}
        abi = self.abi
        data = Path(path).read_bytes()
        self.name = Path(path).name
        self.start = int.from_bytes(data[:2], 'little')
        self.end = self.start + len(data) - 2
        if self.start != abi['WFK_START'] or self.end > abi['WFK_END']:
            raise KernelError(
                f"{self.name}: ${self.start:04x}-${self.end - 1:04x} is not in the {drive}'s kernel window "
                f'(${abi["WFK_START"]:04x}-${abi["WFK_END"] - 1:04x})'
            )
        self.labels = self.read_labels(labels) if labels else []
        own = [
            (abi['WFK_START'], abi['WFK_END']),
            (abi['WFK_ZP'], abi['WFK_ZPEND']),
            (abi['WFK_ZP2'], 0x100),
            *allow,
        ]
        self.queue = [0x0300]
        if self.family == '1581':
            own += [(abi['WFK_TAB'], abi['WFK_TAB_END']), (abi['WFK_P2'], abi['WFK_P2_END'])]
            if q1:
                own += [(abi['WFK_Q1R'], abi['WFK_Q1_END'])]
            else:
                self.queue = [0x0300, 0x0400, 0x0500, 0x0600]
            self.ports = frozenset(range(0x4001, 0x4010))
        else:
            self.ports = frozenset(
                [*range(0x1800, 0x1810), *range(0x1C04, 0x1C10), *range(0x4000, 0x4010)]
            )
        self.writable = [not strict] * 0x10000
        for lo, hi in own + [(0x0100, 0x0200)]:
            for a in range(lo, hi):
                self.writable[a] = True
        self.runs = [r for r in own if r[0] >= 0x0100]
        rng = random.Random(seed)
        top = 0x2000 if self.family == '1581' else 0x0800
        self.m = MPU()
        self.m.memory = self.mem = Memory(
            [rng.randrange(256) for _ in range(top)] + [0xFF] * (0x10000 - top), self
        )
        self.mem.poke(self.start, data[2:])
        self.emit, self.full = abi['wfn_emit'], abi.get('wfn_full')
        self.stack, self.seen = 0, set()
        self.profile(False)
        self.out, self.where = [], 'k_init'
        self.block(255)
        self.init_cycles = self.call(self.start)
        if self.out:
            raise KernelError(f'{self.name}: k_init emits bytes')

    # ---- the core's side ----
    def block(self, size):
        """a fresh send queue with blocks of `size` bytes"""
        self.size, self.page, self.at = size, 0, 0
        self.point()

    def point(self):
        """wfk_put's pointer, offset and length (1581)"""
        if 'wfn_qptr' in self.abi:
            self.mem.poke(self.abi['wfn_qptr'], [0, self.queue[self.page] >> 8])
            self.mem.poke(self.abi['wfn_qoff'], [self.at])
            self.mem.poke(self.abi['wfn_qlen'], [self.size])
            if self.strict:
                for a in getattr(self, 'open', ()):
                    self.writable[a] = False
                q = self.queue[self.page]
                self.open = [
                    a
                    for a in (*range(q, q + self.size), self.abi['wfn_qoff'])
                    if not self.writable[a]
                ]
                for a in self.open:
                    self.writable[a] = True

    def flush(self):
        """the bytes of the block so far"""
        n = self.mem.peek(self.abi['wfn_qoff']) if 'wfn_qptr' in self.abi else self.at
        q = self.queue[self.page]
        return [self.mem.peek(q + i) for i in range(n)]

    def do_emit(self):
        q = self.queue[self.page]
        n = self.mem.peek(self.abi['wfn_qoff']) if 'wfn_qptr' in self.abi else self.at
        self.mem.poke(q + n, [self.m.a])
        self.at = n + 1
        if 'wfn_qptr' in self.abi:
            self.mem.poke(self.abi['wfn_qoff'], [self.at])
        if self.at == self.size:
            self.do_full()
        self.m.processorCycles += EMIT_CYCLES[self.family]

    def do_full(self):
        q = self.queue[self.page]
        self.out += [self.mem.peek(q + i) for i in range(self.size)]
        self.page, self.at = (self.page + 1) % len(self.queue), 0
        self.point()
        self.m.processorCycles += FULL_CYCLES

    # ---- running ----
    def call(self, entry):
        """jsr entry; the drive cycles it took"""
        m, mem = self.m, self.mem
        m.sp = 0xFF
        list.__setitem__(mem, 0x01FF, 0xFF)  # the return address: $ffff + 1
        list.__setitem__(mem, 0x01FE, 0xFF)
        m.sp, m.pc = 0xFD, entry
        begin, low, steps = m.processorCycles, m.sp - self.stack, 0
        hooks, seen, step = (self.emit, self.full), self.seen, m.step
        while m.pc:
            pc = self.pc = m.pc
            if pc in hooks:
                self.core(pc)
                continue
            if pc not in seen:
                self.visit(pc)
            if self.names is None:
                step()
            else:
                before = m.processorCycles
                step()
                n = self.label(pc)
                self.times[n] = self.times.get(n, 0) + m.processorCycles - before
            if m.sp < low:
                low = m.sp
                self.stack = 0xFD - low
                if self.strict and self.stack > STACK:
                    raise KernelError(f'{self.position()}: more than {STACK} bytes of stack')
            steps += 1
            if not steps & 0xFFF and m.processorCycles - begin > self.limit:
                raise KernelError(f'{self.position()}: no return after {self.limit:,} cycles')
        return m.processorCycles - begin

    def core(self, pc):
        """wfn_emit or wfn_full, and its rts"""
        m, mem, before = self.m, self.mem, self.m.processorCycles
        if pc == self.emit:
            self.do_emit()
        else:
            self.do_full()
            m.y = 0
        m.pc = (mem[0x100 + (m.sp + 1 & 255)] | mem[0x100 + (m.sp + 2 & 255)] << 8) + 1 & 0xFFFF
        m.sp = m.sp + 2 & 255
        if self.names is not None:
            self.times['(wfn_emit)'] = self.times.get('(wfn_emit)', 0) + m.processorCycles - before

    def visit(self, pc):
        """the first time an instruction runs: is it in the kernel's memory, does it name a port?"""
        if self.strict:
            if not any(lo <= pc < hi for lo, hi in self.runs):
                raise KernelError(
                    f'{self.position()}: the kernel runs into ${pc:04x}, outside its memory'
                )
            if self.m.disassemble[self.mem[pc]][1] in ('abs', 'abx', 'aby', 'ind'):
                a = self.mem[pc + 1] | self.mem[pc + 2] << 8
                if a in self.ports:
                    self.port(a, 'uses')
        self.seen.add(pc)

    def label(self, pc):
        i = bisect.bisect_right(self.starts, pc) - 1
        return (
            self.names[i]
            if i >= 0
            else '(the header)'
            if self.starts
            else '(the kernel: give labels for more)'
        )

    def profile(self, on=True):
        """count the cycles per label from now on (on=False: stop); self.report() lists them"""
        self.times = {}
        self.names, self.starts = (
            ([n for _, n in self.labels], [a for a, _ in self.labels]) if on else (None, None)
        )

    def report(self):
        """[(label, cycles)], the most expensive first"""
        return sorted(self.times.items(), key=lambda t: -t[1])

    def frame(
        self,
        number,
        first=0,
        count=1,
        nbytes=1,
        params=(),
        *,
        runs=None,
        index=0,
        device=8,
        layout=0,
        begin=True,
    ):
        """k_begin (unless begin=False), then k_frame for the run of `count` units from `first`, or
        for each (first, count) of `runs`; the bytes they emit. self.begin_cycles and self.cycles:
        the drive cycles of each"""
        runs = [(first, count)] if runs is None else list(runs)
        abi, mem = self.abi, self.mem
        self.context = f'frame {number}'
        mem.poke(abi['wfn_devno'], [device])
        mem.poke(abi['wfn_slot'], [device - 8])
        mem.poke(abi['wfn_frame'], [number & 255, number >> 8 & 255])
        mem.poke(abi['wfn_param'], list(params))
        for name, v in (('wfn_index', index), ('wfn_bytes', nbytes), ('wfn_layout', layout)):
            mem.poke(abi[name], [v])
        self.out = []
        self.block(max(1, 255 // nbytes) * nbytes)
        self.begin_cycles = self.cycles = 0
        if begin:
            self.where = 'k_begin'
            self.begin_cycles = self.call(self.start + 6)
            if self.out or self.flush():
                raise KernelError(f'{self.name}, frame {number}: k_begin emits bytes')
        data, done = [], 0
        for first, count in runs:
            self.where = f'k_frame, units {first}-{first + count - 1}'
            mem.poke(abi['wfn_first'], [first])
            mem.poke(abi['wfn_count'], [count])
            self.cycles += self.call(self.start + 3)
            data = self.out + self.flush()
            done += count
            missing = nbytes * done - len(data)
            if missing:
                need = count * nbytes
                raise KernelError(
                    f'{self.name} on a {self.drive}, frame {number}, {self.where}: '
                    f'{need - missing} bytes emitted, {count} units of {nbytes} need {need}'
                )
        return bytes(data)

    # ---- messages ----
    def read_labels(self, path):
        found = {}
        for line in Path(path).read_text().splitlines():
            m = re.match(r'\s*(\w+)\s*=\s*(\$[0-9a-fA-F]+|\d+)\s*$', line)
            if m:
                a = int(m[2][1:], 16) if m[2][0] == '$' else int(m[2])
                if self.start <= a < self.end and not re.match(r'(WFK?_|WFP_|wfn_)', m[1], re.I):
                    found.setdefault(a, m[1])
        return sorted(found.items())

    def position(self):
        """the kernel, the frame, the run and the instruction, for a message"""
        i = bisect.bisect_right([a for a, _ in self.labels], self.pc) - 1
        near = f' ({self.labels[i][1]} + {self.pc - self.labels[i][0]})' if i >= 0 else ''
        context = getattr(self, 'context', 'k_init')
        return f'{self.name} on a {self.drive}, {context}, {self.where}, at ${self.pc:04x}{near}'

    def bad_write(self, a):
        names = [
            n
            for n in VARIABLES
            if self.abi[n]
            <= a
            < self.abi[n] + (16 if n == 'wfn_param' else 2 if n == 'wfn_frame' else 1)
        ]
        if a in self.ports:
            self.port(a, 'writes')
        raise KernelError(
            f'{self.position()}: writes ${a:04x}, '
            + (f"the core's {names[0]} (read-only)" if names else "outside the kernel's memory")
        )

    def port(self, a, what):
        if self.strict:
            raise KernelError(
                f'{self.position()}: {what} ${a:04x}, a port or timer that belongs to the core'
            )


def splits(units, rng):
    """ways to share the units out: all at once, even parts, single units in a random order,
    interleaved"""
    yield [[(0, units)]]
    for n in (2, 4):
        cut = [units * i // n for i in range(n + 1)]
        yield [[(a, b - a)] for a, b in zip(cut, cut[1:]) if b > a]
    order = list(range(units))
    rng.shuffle(order)
    yield [[(u, 1)] for u in order]
    if units > 3:
        yield [[(u, 1) for u in range(k, units, 3)] for k in range(3)]


class Check:
    """check() for one drive type: every unit of every frame against the model"""

    def __init__(self, benches, model, units, nbytes, memo):
        self.benches, self.model, self.units, self.nbytes = benches, model, units, nbytes
        self.memo = memo  # {(frame, unit): bytes}: the model's, or the first kernel's
        self.worst = self.total = self.done = self.begin = 0

    def expected(self, frame, unit, got):
        key = frame, unit
        if key not in self.memo:
            self.memo[key] = got if self.model is None else bytes(self.model(frame, unit))
            if len(self.memo[key]) != self.nbytes:
                n = len(self.memo[key])
                raise ValueError(f'model({frame}, {unit}) returns {n} bytes, not {self.nbytes}')
        return self.memo[key]

    def run(self, bench, frame, params, node, runs):
        """one node's runs of units in a frame"""
        n = self.nbytes
        data = bench.frame(
            frame, nbytes=n, params=params, runs=runs, index=node & 3, device=8 + (node & 3)
        )
        units = [(u, r) for r in runs for u in range(r[0], sum(r))]
        for i, (u, (first, count)) in enumerate(units):
            got = data[i * n : i * n + n]
            want = self.expected(frame, u, got)
            if got != want:
                at = next(k for k in range(n) if got[k] != want[k])
                other = 'and in another run, on other garbage in RAM or on another drive'
                raise KernelError(
                    f'{bench.name} on a {bench.drive}, frame {frame}, unit {u}: byte {at} is '
                    f'${got[at]:02x}, {"expected" if self.model else other} ${want[at]:02x} '
                    f'(run {first}-{first + count - 1})'
                )
        self.worst = max(self.worst, bench.cycles / len(units))
        self.begin = max(self.begin, bench.begin_cycles)
        self.total += bench.cycles
        self.done += len(units)

    def result(self):
        return dict(
            unit=round(self.worst),
            mean=round(self.total / self.done),
            begin=self.begin,
            init=self.benches[0].init_cycles,
            stack=max(b.stack for b in self.benches),
        )

    def summary(self):
        k, r = self.benches[0], self.result()

        def ms(nodes):
            cycles = self.begin + self.total / self.done * self.units / nodes
            return f'{cycles / CLOCK[k.drive] / 1000:.1f}'

        return (
            f'{k.drive}: {k.end - k.start} bytes of code; k_init {r["init"]:,}, k_begin '
            f'{r["begin"]:,}, a unit {r["mean"]:,} drive cycles ({r["unit"]:,} at most); '
            f'{r["stack"]} bytes of stack; {self.units} units: {ms(1)} ms on one drive, {ms(4)} '
            'on four'
        )


def check(
    kernels, model, units, nbytes, frames, params=None, *, labels=None, quiet=False, **options
):
    """Compare kernels with model(frame, unit) -> the unit's bytes.

    kernels   {drive type: binary}
    model     None: the kernels against themselves only (the bytes of a unit must not depend on the
              garbage in RAM, on the drive type or on how the units are shared out)
    params    params(frame): the frame's parameter bytes
    labels    {drive type: label file}
    options   Kernel's

    Returns {drive: {'unit': the most cycles a unit took, 'mean', 'begin', 'init', 'stack'}}."""
    rng, frames = random.Random(1), list(frames)
    result, memo = {}, {}
    for drive, path in kernels.items():
        names = (labels or {}).get(drive)
        benches = [Kernel(path, drive, labels=names, seed=seed, **options) for seed in (1, 2)]
        test = Check(benches, model, units, nbytes, memo)
        for n, f in enumerate(frames):
            p = params(f) if params else ()
            for bench in benches:
                ways = list(splits(units, rng))  # the first frames in every way, then any
                for way in ways if n < 3 else [rng.choice(ways)]:
                    for node, runs in enumerate(way):
                        test.run(bench, f, p, node, runs)
        result[drive] = test.result()
        if not quiet:
            print(test.summary())
    if not quiet:
        only = ' (no model: only that the bytes never depend on anything they should not)'
        print(f'PASS {len(frames)} frames of {units} units{"" if model else only}')
    return result


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('file', help='the kernel, its load address first')
    ap.add_argument('--drive', choices=DRIVES, default='1581')
    ap.add_argument('--units', type=int, required=True)
    ap.add_argument('--bytes', type=int, required=True)
    ap.add_argument('--params', type=int, default=0, help='parameter bytes a frame (random ones)')
    ap.add_argument('--frames', type=int, default=16)
    ap.add_argument('--labels', help='a 64tass label file (tass(labels=...))')
    ap.add_argument('--q1', action='store_true', help='the job has WF_JF_Q1')
    ap.add_argument('--profile', action='store_true', help='cycles per label')
    a = ap.parse_args()

    def params(f):
        rng = random.Random(f)
        return [rng.randrange(256) for _ in range(a.params)]

    try:
        check(
            {a.drive: a.file},
            None,
            a.units,
            a.bytes,
            range(a.frames),
            params,
            labels={a.drive: a.labels},
            q1=a.q1,
        )
        if a.profile:
            k = Kernel(a.file, a.drive, labels=a.labels, q1=a.q1)
            k.profile()
            for f in range(a.frames):
                k.frame(f, 0, a.units, a.bytes, params(f))
            total = sum(k.times.values())
            print(f'where the {total // a.frames:,} drive cycles of a frame go:')
            for name, c in k.report()[:20]:
                print(f'  {100 * c / total:5.1f} %  {c // a.frames:9,}  {name}')
    except KernelError as e:
        sys.exit(f'FAIL {e}')


if __name__ == '__main__':
    main()
