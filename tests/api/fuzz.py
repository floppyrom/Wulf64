"""Random jobs in py65 (no emulator): the real wf_job, wf_frame and wf_service, with the bus
replaced by Python nodes that answer as the drive cores do.

    python3 tests/api/fuzz.py [--free] [--cases 400] [--seed 1] [--jobs 4]

For every job that wf_job accepts:

  - every unit is computed exactly once, no block is longer than the queue page allows, and every
    pass fits the nodes' queues;
  - the job record and the plan that the nodes get describe those same blocks;
  - after the frame, C64 memory holds every result byte where the layout puts it (WF_LINEAR,
    WF_COLUMNS, WF_TABLE), the times are in wf_ntime, and nothing else in memory has changed;
  - with wf_rxlimit no call receives more bytes than allowed.

A job that is refused must have a reason (an independent model of the limits), and changes nothing
outside.

--free: free mode jobs instead, one or two in a frame, on every drive mix, for every layout. The
nodes finish after random times and sometimes miss a marker: every unit is handed out once, in runs
the job allows, with the frame's parameters in each node's first run, and memory is exact.
"""

import argparse
import multiprocessing
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from build import build, label
from mpu6502x import MPU

OUT = ROOT / 'build' / 'fuzz'
ARG, FRAME, TABLE = 0x0A00, 0x0A80, 0x0B00
T41, T70, T71, T81 = 1, 2, 3, 4
LINEAR, COLUMNS, TABLED = 0, 1, 2
MEASURED, TIMES, ROLES, Q1, ATOMIC, Q1L = 0x01, 0x02, 0x04, 0x10, 0x40, 0x80
ERR_JOB = 7
ENTRY = {'wf_wake': 0, 'wf_job': 15, 'wf_frame': 18, 'wf_service': 21, 'wf_job2': 108}
PUBLIC = {
    'wf_nnodes': 39, 'wf_ndev': 40, 'wf_ntype': 44, 'wf_nspeed': 48, 'wf_ntime': 52,
    'wf_nunits': 60, 'wf_rxlimit': 65, 'wf_nrole': 66, 'wf_jdone': 111, 'wf_blkmax': 126,
}  # fmt: skip


def value(unit, r):
    return (unit * 37 + r * 11 + (unit * r >> 3) + 5) & 255


class Bad(Exception):
    pass


class C64:
    """the resident part in py65; the bus calls end in this class"""

    def __init__(self):
        prg = (OUT / 'wulf64-c64.prg').read_bytes()
        self.base = int.from_bytes(prg[:2], 'little')
        self.image = prg[2:]
        lab = OUT / 'resident.lbl'
        known = {n: self.base + o for n, o in {**ENTRY, **PUBLIC}.items()}
        self.sym = lambda name: (
            known[name] if name in known else known.setdefault(name, label(lab, name))
        )
        self.end = self.sym('wf_resident_end')
        self.stubs = {
            self.sym(n): n
            for n in (
                'x_ready', 'x_send', 'x_end', 'x_signal', 'x_framebyte', 'delayms', 'x_block',
                'x_cont',
            )
        }  # fmt: skip

    def start(self, nodes):
        self.m = MPU()
        mem = self.m.memory
        for i in range(0x10000):
            mem[i] = 0x55
        mem[self.base : self.base + len(self.image)] = self.image
        mem[self.base + len(self.image) : self.end] = [0] * (self.end - self.base - len(self.image))
        mem[0xDD00] = 0xC4  # DATA released: every node is done
        mem[self.sym('wf_nnodes')] = len(nodes)
        for i, (dev, t, speed, role) in enumerate(nodes):
            for n, v in (
                ('wf_ndev', dev),
                ('wf_ntype', t),
                ('wf_nspeed', speed),
                ('wf_nrole', role),
            ):
                mem[self.sym(n) + i] = v
        self.sent, self.nodes = [], nodes

    def byte(self, name, i=0):
        return self.m.memory[self.sym(name) + i]

    def call(self, name, x=0, y=0, a=0, limit=3000000):
        """(C, A) of a call; the transfers handled in Python"""
        m = self.m
        entry = self.sym(name)
        m.memory[0x0200:0x0203] = [0x20, entry & 255, entry >> 8]
        m.a, m.x, m.y, m.sp, m.pc = a, x, y, 0xFF, 0x0200
        for _ in range(limit):
            pc = m.pc
            if pc == 0x0203:
                return m.p & 1, m.a
            if pc in self.stubs:
                getattr(self, 'do_' + self.stubs[pc])(self.stubs[pc])
                # rts
                lo, hi = m.memory[0x100 + (m.sp + 1 & 255)], m.memory[0x100 + (m.sp + 2 & 255)]
                m.sp = m.sp + 2 & 255
                m.pc = (lo | hi << 8) + 1 & 0xFFFF
                continue
            m.step()
        raise Bad(f'{name} did not return')

    def check_memory(self, before, want=None, what=''):
        """nothing but want {address: byte} may have changed: outside the framework, its zero page,
        the stack with the test's call, and CIA 2"""
        mem, zp, want = self.m.memory, self.sym('WF_ZP'), want or {}
        for i in range(0x10000):
            v = want.get(i, before[i])
            if mem[i] != v and not (
                self.base <= i < self.end
                or zp <= i < zp + 8
                or 0x100 <= i < 0x203
                or 0xDD00 <= i <= 0xDD0F
            ):
                raise Bad(f'{what}${i:04x} holds {mem[i]}, expected {v}')

    def frame_to_end(self, limit):
        """wf_frame, then wf_service until the frame is complete"""
        carry, a = self.call('wf_frame', FRAME & 255, FRAME >> 8)
        if carry:
            raise Bad(f'wf_frame: error {a}')
        for _ in range(limit):
            self.got = 0
            carry, _ = self.call('wf_service')
            most = self.byte('wf_rxlimit')
            if most and self.got > most:
                raise Bad(f'a call received {self.got} bytes, wf_rxlimit {most}')
            if carry:
                return
        raise Bad('the frame does not end')

    def do_nothing(self, _):
        self.m.x = 0

    do_x_ready = do_x_end = do_x_signal = do_nothing

    def do_delayms(self, _):
        self.m.x = self.m.y = 0

    def do_x_framebyte(self, _):
        self.m.x = 0
        self.frame.append(self.m.a)

    def do_x_send(self, _):
        self.sent.append(self.m.a)

    def do_x_block(self, name):
        """x_block, x_cont: the sender's next bytes to xb_store + Y"""
        m = self.m
        y = m.y + 1 if name == 'x_block' else m.y
        n = 256 - y
        if not 1 <= n <= 255:
            raise Bad(f'a transfer of {n} bytes')
        at = self.byte('xb_store', 1) | self.byte('xb_store', 2) << 8
        who = self.byte('pnode', self.byte('fidx'))
        for k in range(n):
            if not self.stream[who]:
                raise Bad(f'node {who} has no byte left')
            m.memory[at + y + k & 0xFFFF] = self.stream[who].pop(0)
        self.got += n
        m.a, m.x, m.y = 0xC4, 0x37, 0

    do_x_cont = do_x_block


def weights(job, nodes):
    fast = max(n[2] for n in nodes)
    w = [max(1, n[2] * 64 // fast) for n in nodes]
    if job['flags'] & ROLES:
        w = [x if job['roles'] >> n[3] & 1 else 0 for x, n in zip(w, nodes)]
    return w


def model(job, nodes):
    """per node its units in the order it computes them, or None when the job does not fit
    (docs/jobs.md)"""
    if (
        not job['units']
        or not job['bytes']
        or job['params'] > 16
        or job['layout'] > 2
        or job['assign'] > 1
    ):
        return None
    if job['layout'] == COLUMNS and job['bytes'] > 64:
        return None
    w = weights(job, nodes)
    if not any(w):
        return None
    U = job['units']
    runs = None
    if job['assign'] == 1:  # interleaved: rounds dealt by weight
        low, at, runs = min(x for x in w if x), 0, []
        for x in w:
            q = max(1, ((job['chunk'] or 1) * x + low // 2) // low) if x else 0
            runs.append((at, q))
            at += q
        if at >= U or at > 255:
            runs = None  # a round longer than the job: ranges
        else:
            size = at
    if runs is None:
        size, total, cum, at, runs = U, sum(w), 0, 0, []
        for x in w:
            cum += x
            end = (U * cum + total // 2) // total
            runs.append((at, end - at))
            at = end
    units = [
        [u for start in range(first, U, size) for u in range(start, min(start + n, U))] if n else []
        for first, n in runs
    ]
    q1 = job['flags'] & (Q1 | Q1L)
    per = max(1, min(128 if q1 == Q1 else 255, job['blkmax']) // job['bytes'])
    timed = 2 if job['flags'] & (MEASURED | TIMES) else 0
    blocks = 0
    for u in units:
        if u:
            blocks += -(-(len(u) * job['bytes'] + timed) // (per * job['bytes']))
    return None if blocks > 32 else (units, per, timed)


def place(job, unit, r):
    if job['layout'] == LINEAR:
        return job['dest'] + unit * job['bytes'] + r
    if job['layout'] == COLUMNS:
        return job['dest'] + unit + r * job['stride']
    return job['table'][unit] + r


def make(rng):
    kinds = rng.choice(([T81], [T41], [T41, T70, T71, T81]))
    nodes = []
    for dev in sorted(rng.sample(range(8, 12), rng.randint(1, 4))):
        t = rng.choice(kinds)
        nodes.append(
            (
                dev,
                t,
                rng.choice((16 if t == T41 else 32, rng.randint(1, 255))),
                rng.choice((0, 0, 0, 1)),
            )
        )
    b = rng.choice((1, 1, 2, 3, 8, 25, 32, 40, 64, 100, 128, 200, 254, 255, rng.randint(1, 255), 0))
    job = dict(
        units=rng.choice((1, 2, 3, 5, 10, 25, 40, 255, rng.randint(1, 255), 0)),
        bytes=b,
        params=rng.choice((0, 0, 1, 3, 16, 17)),
        layout=rng.choice((LINEAR, LINEAR, COLUMNS, TABLED, TABLED, 3)),
        stride=rng.choice((40, 40, 1, 64, 255)),
        assign=rng.choice((0, 0, 1, 1, 2)),
        chunk=rng.choice((0, 1, 1, 2, 5, 200)),
        flags=rng.choice((0, 0, TIMES, MEASURED, ATOMIC, TIMES | ATOMIC))
        | rng.choice((0, 0, 0, Q1, Q1 | Q1L))
        | rng.choice((0, 0, ROLES)),
        roles=rng.choice((1, 2, 3, 4)),
        blkmax=rng.choice((255, 255, 255, 40, 1, rng.randint(1, 255))),
        rx=rng.choice((0, 0, 1, 7, 255, rng.randint(1, 255))),
    )
    if rng.random() < 0.75:  # most cases: something that fits
        while job['units'] * job['bytes'] > 6000:
            job['units'] = max(1, job['units'] // 2)
    if job['layout'] == COLUMNS:
        job['units'] = min(job['units'], job['stride'])
    job['dest'] = rng.randrange(0x1000, 0x1100) if rng.random() < 0.5 else 0x1000
    if job['layout'] == TABLED:
        slots = list(range(255))
        rng.shuffle(slots)
        step = max(job['bytes'], 1)
        slots = [s for s in slots if 0x1000 + (s + 1) * step < 0x5E00]
        job['table'] = [0x1000 + s * step for s in slots]
        job['dest'] = TABLE
        job['units'] = min(job['units'], len(slots))
    return job, nodes


def case(c, seed):
    """one job and a frame of it; returns whether wf_job took it"""
    rng = random.Random(seed)
    job, nodes = make(rng)
    c.start(nodes)
    mem = c.m.memory
    mem[c.sym('wf_blkmax')], mem[c.sym('wf_rxlimit')] = job['blkmax'], job['rx']
    if job['layout'] == TABLED:
        for u, a in enumerate(job['table'][:255]):
            mem[TABLE + 2 * u], mem[TABLE + 2 * u + 1] = a & 255, a >> 8
    mem[ARG : ARG + 17] = [
        job['units'], job['bytes'], job['params'], 0, job['layout'], job['dest'] & 255,
        job['dest'] >> 8, job['stride'], 0, job['assign'], job['chunk'], job['flags'], job['roles'],
        0, 0, 0, 0,
    ]  # fmt: skip
    before = list(mem)
    wake = c.call('wf_wake', a=1)
    if wake != (0, len(nodes)):
        raise Bad(f'wf_wake: {wake}')
    carry, a = c.call('wf_job', ARG & 255, ARG >> 8)
    want = model(job, nodes)
    if (want is None) != bool(carry) or carry and a != ERR_JOB:
        verdict = 'refuses' if want is None else 'takes it'
        raise Bad(f'wf_job: C={carry} A={a}, the model {verdict}')
    if want is None:
        c.check_memory(before)
        return False
    check_plan(c, job, nodes, *want)
    check_frame(c, job, before, *want)
    return True


def check_plan(c, job, nodes, units, per, timed):
    """what the nodes got: the job (7 bytes), 4 records of 7, the plan"""
    if sorted(u for n in units for u in n) != list(range(job['units'])):
        raise Bad('the model does not cover the units')
    counts, want = [c.byte('wf_nunits', i) for i in range(len(nodes))], [len(u) for u in units]
    if counts != want:
        raise Bad(f'wf_nunits {counts}, expected {want}')
    blocks = c.byte('nplan')
    rec = c.sent[-(7 + 28 + 2 * blocks) :]
    if (rec[0], *rec[2:5]) != (job['bytes'], job['params'], blocks, job['units']):
        raise Bad(f'the job sent to the nodes: {rec[:7]}')
    plan = list(zip(rec[35::2], rec[36::2]))
    pages = {d - 8: 1 if job['flags'] & Q1 or t != T81 else 4 for d, t, *_ in nodes}
    share = {slot: [] for slot in pages}  # the blocks of each node
    in_pass = dict.fromkeys(pages, 0)
    for n, flag in plan:
        slot = flag & 3
        share[slot].append(n)
        in_pass[slot] += 1
        if in_pass[slot] > pages[slot]:
            raise Bad(f'a pass with {in_pass[slot]} blocks of device {8 + slot}: {pages[slot]} fit')
        if flag & 0x80:
            in_pass = dict.fromkeys(pages, 0)
    if plan and not plan[-1][1] & 0x80:
        raise Bad('the plan does not end a pass')
    for (d, *_), u in zip(nodes, units):
        total = len(u) * job['bytes'] + (timed if u else 0)
        got = share[d - 8]
        if sum(got) != total or any(not 0 < n <= per * job['bytes'] for n in got):
            raise Bad(f'device {d}: blocks {got} for {total} bytes, {per} units a block')


def check_frame(c, job, before, units, per, timed):
    """a frame: every byte in its place, the nodes' times in wf_ntime"""
    want, times = {}, []
    c.stream, c.frame = [], []
    for i, u in enumerate(units):
        times.append([(i * 50 + 7) & 255, i] if timed and u else [])
        c.stream.append([value(x, r) for x in u for r in range(job['bytes'])] + times[-1])
        want.update({place(job, x, r): value(x, r) for x in u for r in range(job['bytes'])})
    c.m.memory[FRAME : FRAME + 2] = before[FRAME : FRAME + 2] = [0x34, 0x12]
    c.frame_to_end(8000)
    if any(c.stream):
        raise Bad(f'bytes not received: {[len(s) for s in c.stream]}')
    for i, t in enumerate(times):
        if t and [c.byte('wf_ntime', 2 * i), c.byte('wf_ntime', 2 * i + 1)] != t:
            raise Bad(f'wf_ntime of node {i}')
    c.check_memory(before, want)


# ---- free mode ----
CHARCOL, RUNS, VARLEN, FREE = 3, 4, 0x08, 1
FILL = 0x0A40


class Node:
    def __init__(self, dev, t, speed, role):
        self.dev, self.type, self.speed, self.role = dev, t, speed, role
        self.run, self.wait, self.knows = None, 0, [False, False]


class FreeC64(C64):
    """free mode's wire in Python: headers, acknowledges, bytes both ways"""

    def __init__(self):
        super().__init__()
        self.stubs = {
            self.sym(n): n
            for n in (
                'x_ready', 'x_send', 'x_end', 'delayms', 'x_block', 'x_cont', 'fmark', 'fpoll',
                'fbyte', 'fr_get',
            )
        }  # fmt: skip

    def begin(self, jobs, frames, rng):
        self.jobs, self.frames, self.rng = jobs, frames, rng
        self.cluster = [Node(*n) for n in self.nodes]
        self.given = [[] for _ in jobs]  # per job the units handed out
        self.head, self.polls, self.talk, self.inp, self.left, self.out = None, 0, None, [], 0, []
        self.over = False

    def slot(self, k):
        return next((n for n in self.cluster if n.dev - 8 == k), None)

    def results(self, node):
        """what the node sends for its run: with variable length its length first"""
        job, first, count = node.run
        j = self.jobs[job]
        data = [b for u in range(first, first + count) for b in j['sends'][u]]
        return [len(data)] + data if j['flags'] & VARLEN else data

    def do_fmark(self, _):
        if self.left or self.out:
            raise Bad(
                f'a header while {len(self.out)} bytes to the C64 and {self.left} to a node are open'
            )
        self.head, self.polls, self.talk = self.m.a, 0, None
        self.over |= self.head == 0xC4
        self.m.x = 0

    def do_fpoll(self, _):
        h, kind = self.head, self.head & 0xC0
        if h == 0xC0:
            n = self.slot(self.polls)
            self.polls += 1
            if n and n.run and n.wait:
                n.wait -= 1
            ack = bool(n and n.run and not n.wait)
        else:
            n = self.slot(h & 3)
            if not n:
                raise Bad(f'header ${h:02x}: no such node')
            if kind == 0x40:
                ack = n.run is None and self.rng.random() < 0.9
                self.talk, self.left, self.inp = (
                    (n, 2 + (0 if h & 4 else 7), []) if ack else (None, 0, [])
                )
                self.cached = h & 4
            else:
                if not n.run or n.wait:
                    raise Bad('a READ of a node without results')
                ack = self.rng.random() < 0.9
                if ack:
                    self.talk, self.out = n, self.results(n)
                    self.left, self.inp = 1, []  # then its next run: a count, and the first unit
        self.m.p = self.m.p & ~1 | ack
        self.m.a = self.m.x = 0

    def do_fbyte(self, _):
        if not self.talk or not self.left or self.out:
            raise Bad(
                f'a byte nobody waits for (header ${self.head:02x}, {len(self.out)} bytes to the C64 open)'
            )
        self.inp.append(self.m.a)
        self.left -= 1
        self.m.a = self.m.x = 0
        n, h = self.talk, self.head
        if h & 0xC0 == 0x40:
            if not self.cached and len(self.inp) == 5:
                self.left += self.inp[4]  # the parameters
            if self.left:
                return
            first, count = self.inp[:2]
            which = [
                k
                for k, j in enumerate(self.jobs)
                if not self.cached
                and self.inp[2:5] == [j['bytes'], j['layout'], j['params']]
                and self.inp[7:] == self.frames[k]
            ]
            if self.cached:
                which = [self.byte('fcur')]
                if not n.knows[which[0]]:
                    raise Bad(f'device {n.dev} got a run of job {which[0]} without its frame')
            elif self.byte('fcur') not in which:
                raise Bad(f'device {n.dev}: the job and frame it got: {self.inp}')
            k = self.byte('fcur')
            n.knows[k] = True
            self.take(n, k, first, count)
        else:
            if len(self.inp) == 1:
                n.run = None
                if self.inp[0]:
                    self.left = 1
                return
            k = self.byte('fjob', self.nodes.index((n.dev, n.type, n.speed, n.role)))
            self.take(n, k, self.inp[1], self.inp[0])

    def take(self, n, k, first, count):
        j = self.jobs[k]
        if not count or first + count > j['units'] or count > j['most']:
            raise Bad(
                f'device {n.dev} got {count} units from {first} of job {k} (at most {j["most"]})'
            )
        if j['flags'] & ROLES and not j['roles'] >> n.role & 1:
            raise Bad(f'device {n.dev} has role {n.role}, the job asks for {j["roles"]:#x}')
        self.given[k] += range(first, first + count)
        n.run, n.wait = (k, first, count), self.rng.choice((0, 0, 1, 3, 9))

    def do_fr_get(self, _):
        if not self.out:
            raise Bad("a read past the node's results")
        self.m.a, self.m.x = self.out.pop(0), 0

    def do_x_block(self, name):
        m = self.m
        n = 256 - (m.y + 1 if name == 'x_block' else m.y)
        at = (self.byte('xb_store', 1) | self.byte('xb_store', 2) << 8) + 256 - n
        if not 1 <= n <= 255 or n > len(self.out):
            raise Bad(f'a transfer of {n} bytes, the node has {len(self.out)}')
        for k in range(n):
            m.memory[at + k & 0xFFFF] = self.out.pop(0)
        m.a, m.x, m.y = 0xC4, 0x37, 0

    do_x_cont = do_x_block


def free_job(rng, nodes, at, room):
    """a random free mode job whose results go to `room` bytes from `at`, its bytes per unit and
    their places"""
    layout = rng.choice((LINEAR, LINEAR, COLUMNS, TABLED, CHARCOL, RUNS))
    b = rng.choice((1, 2, 8, 25, 40, 64, 100, 253, 255, rng.randint(1, 255)))
    b = min(b, {COLUMNS: 64, CHARCOL: 29}.get(layout, 253 if layout == RUNS else 255))
    units = min(rng.choice((1, 2, 7, 40, 255, rng.randint(1, 255))), max(1, room // (b + 1)))
    j = dict(
        layout=layout,
        bytes=b,
        params=rng.choice((0, 0, 3, 16)),
        chunk=rng.choice((0, 1, 3, 200)),
        stride=40,
        dest=at,
        flags=rng.choice((0, 0, ROLES)) | (VARLEN if layout >= CHARCOL else 0),
        roles=rng.choice((1, 3, 3)),
    )
    if layout in (COLUMNS, CHARCOL):
        j['stride'] = rng.choice((40, 64))
        units = min(units, j['stride'])
        if j['stride'] * b > room:
            j['bytes'] = b = room // j['stride']
    j['units'], j['sends'], j['want'] = units, [], {}
    for u in range(units):
        data = [value(u, r) for r in range(b)]
        if layout == LINEAR:
            j['want'].update({at + u * b + r: v for r, v in enumerate(data)})
        elif layout == COLUMNS:
            j['want'].update({at + u + r * j['stride']: v for r, v in enumerate(data)})
        elif layout == TABLED:
            j['want'].update({at + (units - 1 - u) * b + r: v for r, v in enumerate(data)})
        elif layout == CHARCOL:  # codes below $80; n rows of fill on top
            data = [v & 0x7F for v in data]
            n = rng.randint(0, b)
            j['want'].update(
                {at + u + r * j['stride']: 200 + r if r < n else v for r, v in enumerate(data)}
            )
            data = [0x80 + n] + data[n:] if n else data
        else:  # records: n, offset, n bytes
            data, out, spare = [], {}, b
            while spare > 3 and rng.random() < 0.7:
                n = rng.randint(1, spare - 3)
                off = u * b + rng.randint(0, b - n)
                rec = [rng.randrange(256) for _ in range(n)]
                data += [n, off & 255, off >> 8] + rec
                out.update({at + off + i: v for i, v in enumerate(rec)})
                spare -= n + 3
            j['want'].update(out)
        j['sends'].append(data)
    fast = all(n[1] == T81 for n in nodes)
    j['most'] = min(255, units, (253 if j['flags'] & VARLEN else 255) // b * (1 if not fast else 3))
    if j['flags'] & VARLEN:
        j['most'] = min(j['most'], 253 // b)
    return j


def free_jobs(rng, nodes):
    """one job, or two in a frame"""
    jobs = [free_job(rng, nodes, 0x1000, 0x2000)]
    if rng.random() < 0.5:
        jobs.append(free_job(rng, nodes, 0x3000, 0x2000))
    return jobs


def write_free_job(c, k, job, package):
    """job k's descriptor, and the address table of a WF_TABLE job"""
    mem, dest = c.m.memory, job['dest']
    if job['layout'] == TABLED:
        dest = 0x5000 + k * 0x200
        for u in range(job['units']):
            a = job['dest'] + (job['units'] - 1 - u) * job['bytes']
            mem[dest + 2 * u], mem[dest + 2 * u + 1] = a & 255, a >> 8
    at = ARG + k * 0x20
    mem[at : at + 17] = [
        job['units'], job['bytes'], job['params'], FREE, job['layout'], dest & 255, dest >> 8,
        job['stride'], 0, 0, job['chunk'], job['flags'], job['roles'], package & 255, package >> 8,
        FILL & 255, FILL >> 8,
    ]  # fmt: skip


def free_case(c, seed):
    """one or two free mode jobs and two frames of them; returns whether wf_job took them"""
    rng = random.Random(seed)
    _, nodes = make(rng)
    c.start(nodes)
    mem = c.m.memory
    jobs = free_jobs(rng, nodes)
    package = c.sym('wf_resident_end') + 16
    data = (OUT / 'wffree.bin').read_bytes()
    mem[package : package + len(data)] = data
    mem[FILL : FILL + 32] = [200 + i & 255 for i in range(32)]
    frames = [
        [0x21 + k, 0x43 + k] + [rng.randrange(256) for _ in range(j['params'])]
        for k, j in enumerate(jobs)
    ]
    flat = [b for f in frames for b in f]
    mem[FRAME : FRAME + len(flat)] = flat
    for k, job in enumerate(jobs):
        write_free_job(c, k, job, package)
    before = list(mem)
    c.call('wf_wake', a=1)
    c.begin(jobs, frames, rng)
    usable = [not j['flags'] & ROLES or any(j['roles'] >> n[3] & 1 for n in nodes) for j in jobs]
    carry, a = c.call('wf_job', ARG & 255, ARG >> 8)
    if bool(carry) == usable[0] or carry and a != ERR_JOB:
        raise Bad(f'wf_job: C={carry} A={a}, nodes with its roles: {usable[0]}')
    if carry:
        return False
    if len(jobs) == 2:
        columns = all(j['layout'] in (COLUMNS, CHARCOL) for j in jobs)  # one of them at most
        carry, a = c.call('wf_job2', ARG + 0x20 & 255, ARG >> 8)
        if bool(carry) == (usable[1] and not columns) or carry and a != ERR_JOB:
            raise Bad(f'wf_job2: C={carry} A={a}, usable {usable[1]}, both columns {columns}')
        if carry:  # refused: the first job alone, untouched
            del jobs[1], frames[1]
            c.begin(jobs, frames, rng)
    for number in range(2):
        mem[0x1000:0x5000] = [0x55] * 0x4000
        c.begin(jobs, frames, rng)
        c.frame_to_end(20000)
        if not c.over or c.out or c.left:
            raise Bad('the frame ended without EXIT or in a transfer')
        want = {}
        for k, job in enumerate(jobs):
            if sorted(c.given[k]) != list(range(job['units'])):
                raise Bad(f'job {k}: units handed out {sorted(c.given[k])}')
            want.update(job['want'])
        if c.byte('wf_jdone') != (1 << len(jobs)) - 1:
            raise Bad(f'wf_jdone {c.byte("wf_jdone")}')
        c.check_memory(before, want, f'frame {number}: ')
    return True


def describe(seed, free):
    """the job or jobs of a case and its nodes, for a message"""
    rng = random.Random(seed)
    job, nodes = make(rng)
    jobs = free_jobs(rng, nodes) if free else [job]
    big = ('sends', 'want', 'table')
    lines = [str({k: v for k, v in j.items() if k not in big}) for j in jobs]
    return '\n    '.join([*lines, f'nodes (device, type, speed, role) {nodes}'])


def lane(args):
    seeds, free = args
    c = FreeC64() if free else C64()
    ran, bad = 0, []
    for seed in seeds:
        try:
            ran += (free_case if free else case)(c, seed)
        except Bad as e:
            bad.append(f'seed {seed}: {e}\n    {describe(seed, free)}')
    return ran, bad


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--free', action='store_true')
    ap.add_argument('--cases', type=int, default=400)
    ap.add_argument('--seed', type=int, default=1)
    ap.add_argument('--jobs', type=int, default=min(4, multiprocessing.cpu_count()))
    a = ap.parse_args()
    build(
        str(OUT), 0x6000, 0xA000, features=('plan', 'free', 'stream', 'eor', 'cols'), allow_rom=True
    )
    seeds = range(a.seed, a.seed + a.cases)
    with multiprocessing.Pool(a.jobs) as pool:
        parts = pool.map(lane, [(seeds[i :: a.jobs], a.free) for i in range(a.jobs)])
    bad = [b for _, more in parts for b in more]
    ran = sum(r for r, _ in parts)
    if bad:
        print('\n'.join(bad[:10]))
        sys.exit(f'FAIL {len(bad)} of {a.cases} random {"free mode " if a.free else ""}jobs')
    print(
        f'PASS {a.cases} random {"free mode " if a.free else ""}jobs: {ran} gathered with every byte in place, {a.cases - ran} refused as they should'
    )


if __name__ == '__main__':
    main()
