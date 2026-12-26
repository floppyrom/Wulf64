"""Calls made at the wrong time, in py65 (no emulator): before wf_install, before a job, after a
refused job, during a frame, on the wrong drives. Each must return C = 1 with its documented error
code (docs/c64-api.md) without touching the serial bus, the program's memory or the state of the
cluster.

    python3 tests/api/misuse.py [build/wulf64]

Without a directory it builds the framework itself with several sets of features into build/misuse.
"""

import sys
from pathlib import Path

from py65.devices.mpu6502 import MPU

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from build import build, label

ARG = 0x3000  # the call's argument block
CALLS = {
    'wf_kernel': 12, 'wf_job': 15, 'wf_frame': 18, 'wf_peer': 70, 'wf_bcast': 76, 'wf_state': 79,
    'wf_data': 82, 'wf_plan': 91, 'wf_dest': 105, 'wf_job2': 108, 'wf_dest2': 112,
    'wf_stream_next': 119,
}  # fmt: skip
GOOD = [40, 25, 0, 0, 0, 0, 4, 40] + [0] * 9  # a lockstep job, 40 x 25 linear at $0400


class Memory(list):
    """64 KB that notes every access to the serial bus (CIA 2's port A) and every write"""

    def __init__(self, data):
        super().__init__(data)
        self.bus, self.writes = [], set()

    def __getitem__(self, a):
        if not isinstance(a, slice) and a in (0xDD00, 0xDD02):
            self.bus.append(a)
        return super().__getitem__(a)

    def __setitem__(self, a, v):
        if isinstance(a, int):
            self.writes.add(a)
            if a in (0xDD00, 0xDD02):
                self.bus.append(a)
        super().__setitem__(a, v)


class Resident:
    def __init__(self, out):
        self.prg = (out / 'wulf64-c64.prg').read_bytes()
        self.lab = out / 'resident.lbl'
        self.base = int.from_bytes(self.prg[:2], 'little')
        self.end = self.sym('wf_resident_end') or 0x10000
        self.zp = self.sym('WF_ZP')

    def sym(self, name):
        return label(self.lab, name)

    def fresh(self, types=()):
        """the resident part as loaded, with these nodes from device 8 up"""
        m = [0] * 0x10000
        m[self.base : self.base + len(self.prg) - 2] = self.prg[2:]
        m[self.sym('wf_nnodes')] = len(types)
        for i, t in enumerate(types):
            for name, value in (('wf_ntype', t), ('wf_ndev', 8 + i), ('wf_nspeed', 16)):
                m[self.sym(name) + i] = value
        return m

    def call(self, m, name, arg, a=0, limit=60000):
        """jsr name with X/Y = the argument block; (returned, C, A, bus accesses, writes outside)"""
        m[ARG : ARG + len(arg)] = arg
        cpu = MPU()
        cpu.memory = mem = Memory(m)
        entry = self.base + CALLS[name]
        mem[0x0200:0x0203] = [0x20, entry & 255, entry >> 8]
        cpu.a, cpu.x, cpu.y, cpu.pc = a, ARG & 255, ARG >> 8, 0x0200
        for _ in range(limit):
            if cpu.pc == 0x0203 or mem.bus:
                break
            cpu.step()
        outside = sorted(
            w
            for w in mem.writes
            if not (
                self.base <= w < self.end
                or self.zp <= w < self.zp + 8
                or 0x0100 <= w < 0x0200
                or 0xDD00 <= w <= 0xDD0F
            )
        )
        m[:] = list(mem)
        return cpu.pc == 0x0203, cpu.p & 1, cpu.a, mem.bus, outside


def check(out, name):
    r = Resident(out)
    on = {f for f in ('FREE', 'FREEJOBS', 'STREAM', 'DISK', 'COLS', 'PLAN') if r.sym('WFF_' + f)}
    held = ('fstate', 'wf_nnodes', 'nplan') + (('fjobs',) if 'FREEJOBS' in on else ())
    err = {e: r.sym('WF_ERR_' + e) for e in ('NODRIVE', 'STATE', 'JOB', 'DATA')}
    bad, n = [], 0

    def expect(what, m, call, arg, codes):
        nonlocal n
        n += 1
        state = [m[r.sym(v)] for v in held]
        back, c, a, bus, outside = r.call(m, call, arg)
        if not back or not c or a not in {err[k] for k in codes} or bus or outside:
            bad.append(
                f'{call} {what}: '
                + (f'C={c} A={a}' if back else 'did not return')
                + (', used the bus' if bus else '')
                + (f', wrote {len(outside)} bytes from ${outside[0]:04x}' if outside else '')
            )
        elif [m[r.sym(v)] for v in held] != state:
            bad.append(f"{call} {what}: changed the cluster's state")

    t41, t81 = r.sym('WF_1541'), r.sym('WF_1581')
    kset = [1, 1 << t41 | 1 << t81, 0, 0x31, 9, 0]  # a variant for every node, at $3100
    bcast = [0, 0x18, 0, 0x32, 16, 0, 0xFF]
    data = [0, 0, 0, 0, 0x32, 4, 0, 0xFF]
    peer = [0, 0x1E, 0, 0, 0x18, 32]
    frame = [1, 0] + [0] * 16

    # before wf_install: no nodes
    for call, arg in (
        ('wf_kernel', kset),
        ('wf_job', GOOD),
        ('wf_peer', peer),
        ('wf_bcast', bcast),
        ('wf_dest', []),
    ):
        expect('without nodes', r.fresh(), call, arg, ('NODRIVE',))
    m = r.fresh()
    m[r.sym('stsz')] = 48
    expect('without nodes', m, 'wf_data', data, ('NODRIVE',))
    expect('without nodes', r.fresh(), 'wf_frame', frame, ('NODRIVE', 'STATE'))

    # nodes, no job yet
    for call in ('wf_frame', 'wf_dest', 'wf_job2', 'wf_dest2'):
        expect(
            'before a job',
            r.fresh([t81] * 4),
            call,
            frame if call == 'wf_frame' else GOOD,
            ('STATE',),
        )

    # a job refused after its descriptor was taken in (more bytes than a column holds; a mode that
    # is not there)
    for what, desc in (
        ('a refused column job', [40, 200, 0, 0, 1] + GOOD[5:]),
        ('a refused mode', [40, 25, 0, 9, 0] + GOOD[5:]),
    ):
        m = r.fresh([t81] * 4)
        back, c, a, bus, outside = r.call(m, 'wf_job', desc)
        if not back or not c or a != err['JOB'] or bus or outside:
            bad.append(f'wf_job, {what}: C={c} A={a} bus={len(bus)} outside={outside[:3]}')
        for call in ('wf_frame', 'wf_dest', 'wf_job2', 'wf_dest2'):
            expect(
                'after ' + what, list(m), call, frame if call == 'wf_frame' else GOOD, ('STATE',)
            )

    # during a frame: every call that would talk to the nodes or change the job
    busy = (
        ['FS_WAIT', 'FS_GATHER']
        + (['FS_FREE'] if 'FREE' in on else [])
        + (['FS_STREAM'] if 'STREAM' in on else [])
        + (['FS_DISK'] if 'DISK' in on else [])
    )
    for state in busy:
        for call, arg in (
            ('wf_kernel', kset), ('wf_job', GOOD), ('wf_job2', GOOD), ('wf_frame', frame),
            ('wf_peer', peer), ('wf_bcast', bcast), ('wf_data', data), ('wf_dest', []),
            ('wf_dest2', []), ('wf_stream_next', frame),
        ):  # fmt: skip
            m = r.fresh([t81] * 4)
            m[r.sym('fstate')], m[r.sym('stsz')] = r.sym(state), 48
            expect('during a frame (' + state + ')', m, call, arg, ('STATE',))

    # the 1581's receivers on other drives
    for types in ([t41], [t81, t41], [t81, t81, t41, t81]):
        for call, arg in (('wf_bcast', bcast), ('wf_peer', peer)):
            expect(f'on types {types}', r.fresh(types), call, arg, ('STATE',))
    if bad:
        sys.exit(f'FAIL {name}:\n  ' + '\n  '.join(bad))
    print(
        f'PASS {name}: {n} misplaced calls refused, no bus access, no write outside the resident part'
    )


def main():
    if len(sys.argv) > 1:
        return check(Path(sys.argv[1]).resolve(), sys.argv[1])
    for features in (
        (), ('cols',), ('plan', 'free', 'stream', 'eor', 'cols'),
        ('free', 'cols', 'timeout', 'stats', 'hook'), ('free', 'disk', 'eor'),
        ('stream', 'eor', 'cols'), ('stream', 'disk', 'park81'), ('disk',), ('park81', 'cols'),
    ):  # fmt: skip
        name = '+'.join(features) or 'minimal'
        out = ROOT / 'build' / 'misuse' / name
        build(str(out), 0x6000, 0x5000, features=features)
        check(out, name)


if __name__ == '__main__':
    main()
