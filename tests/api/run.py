"""The API end to end: wf_install, wf_kernel, wf_job, frames with wf_frame and wf_wait, every byte
checked, wf_uninstall.

    . .tools/env.sh
    [SETTING=value ...] python3 tests/api/run.py [units] [bytes]

The cluster:
  FIRST, NINST   the first device (8) and how many drives (4)
  TYPES          their types: one for all, or a comma separated list of 1541, 1541-II, 1570, 1571,
                 1581; default 1541
  SLOWF          1541 followers store ATNA so many cycles late: 0, 2 or 4
  SLOWF71        the same for 1571 followers after edge 1: 0 to 8
  ROLES=1        the last node is the coordinator and gets its own kernel through a role mask; a
                 first run stops after wf_kernel and checks which kernel each node runs

The job:
  LAYOUT         0 linear, 1 columns, 2 table; STRIDE (40)
  ASSIGN, CHUNK  0 ranges, 1 interleaved; units per chunk
  MODE=1         a WF_FREE job: runs handed out as nodes finish
  ROUNDS         frames (3)
  SWITCH=1       the other mode from frame ROUNDS / 2 on (a new wf_kernel and wf_job: after free
                 mode the 1541 family gets its core's code back)
  Q1             1: WF_JF_Q1, the 1581 kernel checks that $0380-$06ff stays its own; 2: the check
                 without the flag, a negative control; 3: WF_JF_Q1 | WF_JF_Q1L, blocks up to 255
                 bytes, the kernel checks $0400-$06ff
  EXPECT=joberr  wf_job must refuse the job
  BUSY_JOB=1     with ROUNDS=2: a wf_job during a frame is refused, both frames are intact

The kernel's time:
  DELAY, SLOPE   computing per unit (about 1,280 cycles each), and more per unit number:
                 unit * SLOPE / 16
  MEASURED=1     the nodes report times and the C64 resplits; TIMES=1: times only
  BALANCE=n      with times: the slowest node must end within n% of the average
  TMIN=us        with times: every node with units reports at least that

The C64:
  IRQ=1          a raster IRQ with a music player's load that also switches the VIC bank
  RX_LIMIT       wf_rxlimit; SERVICE_PAUSE: raster ticks between calls; SERVICE_CHANGE: limits 7 and
                 0 by turns; SERVICE_TRACE: the monitor handshake of service.py
  BOUNDED=1      budget exhaustion and resumption (with RX_LIMIT=1 or free mode)
  STATS          1: wf_stats against the program's own timing; 2: refused without the feature

The other names in HOST_DEFINES go straight to host.s, which explains them.
"""

import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from build import FEATURES, build, label, tass
from harness import cluster, elapsed, finished, in_dos, pcs, placed, word, word24

OUT = os.environ.get('API_OUT') or str(ROOT / 'build' / 'api')
RESIDENT, SETUP = 0x6000, 0x5000  # every feature: the resident needs more than $8000-$9fff
RESULT = 0xC000
WF_NDEV = RESIDENT + 40  # the nodes' devices, in unit order
# Options passed straight through to host.s. Keep the environment and assembler in sync.
HOST_DEFINES = (
    'RX_LIMIT', 'SERVICE_PAUSE', 'SERVICE_TRACE', 'SERVICE_CHANGE', 'ROLES', 'TIMING', 'GATE',
    'WAITF', 'BLKMAX', 'WAITC', 'GWAIT', 'VARLEN', 'STATS', 'BKEY', 'MTIMER', 'XLOOP', 'XLZP',
    'XRIGHT', 'XTW', 'XMAP', 'XSEC', 'BUSY_JOB', 'BOUNDED', 'DIAG',
)  # fmt: skip
ENV = {
    k: os.environ[k]
    for k in HOST_DEFINES
    + (
        'FIRST', 'NINST', 'TYPES', 'LAYOUT', 'STRIDE', 'ROUNDS', 'DELAY', 'SLOPE', 'ASSIGN',
        'CHUNK', 'MEASURED', 'TIMES', 'BALANCE', 'IRQ', 'SLOWF', 'SLOWF71', 'EXPECT', 'HALT',
        'MODE', 'FPROF', 'SWITCH', 'PUT', 'Q1', 'IDLE', 'ATOMIC', 'IPOLL', 'TMIN', 'SNOOP', 'SNDLY',
        'SNBAD', 'WAITS',
    )
    if k in os.environ
}  # fmt: skip
PHASES = {
    0: 'start', 1: 'installed', 2: 'kernel uploaded', 3: 'job set', 4: 'frames', 5: 'uninstalled',
}  # fmt: skip
KTYPE = {'1541': 1, '1581': 4}  # WF_1541, WF_1581
# Only completed runs can supply evidence for sweep.py's negative controls.
BAD_BYTES, BAD_TIMING = 10, 11


def drives(env):
    """{device: type} from FIRST, NINST and TYPES"""
    first, count = int(env.get('FIRST', 8)), int(env.get('NINST', 4))
    types = env.get('TYPES', '1541')
    if 1 < len(types.split(',')) < count:
        sys.exit(f'TYPES={types} names fewer than NINST={count} drives')
    return {first - 8 + device: t for device, t in cluster(types, count).items()}


def prepare(units, nbytes, env, halt=0, name='host.prg', *, resident=RESIDENT, setup=SETUP):
    """build Wulf64, the test kernel for each type and the host program; returns its path"""
    os.makedirs(OUT, exist_ok=True)
    parts = build(
        OUT,
        resident,
        setup,
        slowf=env.get('SLOWF'),
        slowf71=env.get('SLOWF71'),
        fprof=int(env.get('FPROF', 0)),
        features=FEATURES
        + (('stats',) if env.get('STATS') == '1' else ())
        + (('timeout',) if env.get('BOUNDED') == '1' or env.get('DIAG') == '1' else ()),
    )
    defines = {
        **placed(parts, resident, setup),
        'FREEPKG': f'"{parts["free"]}"',
        **{f'KERN{k}BIN': f'"{path}"' for k, path in test_kernels(env).items()},
        'UNITS': units,
        'BYTES': nbytes,
        'FLAGS': job_flags(env),
        'HALT': halt,
        'ROUNDS': env.get('ROUNDS', 3),
        'STRIDE': env.get('STRIDE', 40),
    }
    for k in ('LAYOUT', 'DELAY', 'SLOPE', 'ASSIGN', 'MODE', 'SWITCH', 'CHUNK', 'IRQ', 'SHOW'):
        defines[k] = env.get(k, 0)
    for k in HOST_DEFINES:
        defines[k] = env.get(k, 0)
    prg = os.path.join(OUT, name)
    labels = os.path.splitext(prg)[0] + '.lbl'
    return tass(HERE / 'host.s', prg, defines.items(), labels=labels, prg=True)


def test_kernels(env):
    """testk.s for both families, and once more each in the coordinator's role ('1541C')"""

    def on(name, default=0):
        return int(env.get(name, default))

    paths = {}
    for t, wf_type in KTYPE.items():
        only81 = {
            'Q1': {0: 0, 1: 1, 2: 1, 3: 2}[on('Q1')],
            'BKEY': on('BKEY'),
            'SNOOP': on('SNOOP'),
        }
        for role, suffix in enumerate(('', 'c')):
            defines = {
                'WF_TYPE': wf_type,
                'ROLE': role,
                'PUT': on('PUT'),
                'IDLE': on('IDLE'),
                'IPOLL': on('IPOLL', 1),
                'VARLEN': on('VARLEN'),
                'SNDLY': on('SNDLY', 10),
                'SNBAD': on('SNBAD'),
                **(only81 if t == '1581' else dict.fromkeys(only81, 0)),
            }
            out = os.path.join(OUT, f'testk{t}{suffix}')
            paths[t + suffix.upper()] = tass(
                HERE / 'testk.s', out + '.bin', defines.items(), labels=out + '.lbl'
            )
    return paths


def job_flags(env):
    """the job's flags, WF_JF_*"""
    q1 = env.get('Q1')
    return sum(
        1 << bit
        for bit, wanted in (
            (0, env.get('MEASURED') == '1'),
            (1, env.get('TIMES') == '1'),
            (3, env.get('VARLEN') == '1'),
            (4, q1 in ('1', '3')),
            (5, env.get('IDLE') == '1'),
            (6, env.get('ATOMIC') == '1'),
            (7, q1 == '3'),
        )
        if wanted
    )


KMARK = 0x47  # testk.s kmark (WFK_ZP + 7): $a0 + its role


def roles(units, nbytes, env):
    """stop after wf_kernel and check that the last node runs the coordinator kernel, the others
    the renderer"""
    from mon import Mon

    m = Mon(
        drives=drives(env), autostart=prepare(units, nbytes, env, 2, 'hostroles.prg'), inject=True
    )
    try:
        res = m.wait_for(RESULT, 16, lambda r: r[7] == 2 or r[0] == 0xEE, timeout=120)
        if res[7] != 2:
            print('roles: wf_kernel did not return')
            return False
        m.run(0.2)
        order = list(m.mem(WF_NDEV, res[8]))
        marks = [m.mem(KMARK, 1, dev=d)[0] for d in order]
        ok = marks == [0xA0] * (len(order) - 1) + [0xA1]
        names = {0xA0: 'renderer', 0xA1: 'coordinator'}
        print(
            'roles: '
            + ', '.join(f'node {d}: {names.get(v, hex(v))}' for d, v in zip(order, marks))
            + ('' if ok else ' (WRONG)')
        )
        return ok
    finally:
        m.close()


def idle_counters(m, present, res):
    """IDLE=1: what testk.s counted of its background work, before wf_uninstall"""
    for dev in m.mem(WF_NDEV, res[8]):
        labels = os.path.join(OUT, f'testk{"1581" if present[dev] == "1581" else "1541"}.lbl')
        by_frame, cut, extra, bad = (
            word24(m.mem(label(labels, n), 3, dev=dev))
            for n in ('imiss', 'icut', 'iextra', 'iwrong')
        )
        print(
            f'node {dev}: background tasks finished by k_frame {by_frame & 0xFFFF}, cut off and '
            f'finished by idle_sync {cut & 0xFFFF}, wrong {bad & 255}, optional work {extra} loops'
        )


def expected(units, nbytes, env, k):
    """the last frame, its number and first parameter from its round k: {offset: byte} of all that
    must arrive, and what else is checked (the bytes that VARLEN leaves alone)"""
    layout, stride = int(env.get('LAYOUT', 0)), int(env.get('STRIDE', 40))
    frame, param = 3 * k + 1, (0x5A + 17 * k) & 255

    def value(u, r):
        return (u * 29 + r * 7 + frame + param) & 255

    def place(u, r):
        if layout == 1:
            return u + r * stride
        return (u if layout == 0 else units - 1 - u) * nbytes + r

    want, alone = {}, {}
    for u in range(units):
        if env.get('VARLEN') != '1':
            want.update({place(u, r): value(u, r) for r in range(nbytes)})
            continue
        # a length, then that many bytes: after it, or with XL_RIGHT up to the place's end; the
        # rest keeps the $ee put there before the frame
        n = ((frame & 255) * 11 + u * 37) % nbytes
        skip = nbytes - 1 - n if env.get('XRIGHT') == '1' else 0
        alone.update({place(u, r): 0xEE for r in range(1, nbytes)})
        want[place(u, 0)] = n
        for r in range(1, n + 1):
            want[place(u, skip + r)] = value(u, r)
            del alone[place(u, skip + r)]
    return want, alone


def first_frame_intact(m, units, nbytes):
    """BUSY_JOB=1: the frame that the refused wf_job interrupted"""
    want = bytes((u * 29 + r * 7 + 1 + 0x5A) & 255 for u in range(units) for r in range(nbytes))
    if m.mem(0x4800, len(want)) != want:
        sys.exit('busy wf_job: bytes changed in the interrupted frame')
    return '; wf_job refused with WF_ERR_STATE, first frame intact'


def check_times(m, env, present, times, shares, resplits):
    """MEASURED=1 or TIMES=1: (whether TMIN and BALANCE hold, the text for the summary)"""
    clock = [1 if present[d].startswith('1541') else 2 for d in m.mem(WF_NDEV, len(times))]
    us = [t * 256 // c for t, c in zip(times, clock)]
    busy = [u for u, n in zip(us, shares) if n]
    spread = max(busy) / (sum(busy) / len(busy)) - 1 if sum(busy) else 0
    ok = min(busy) >= int(env.get('TMIN', 0))
    if 'BALANCE' in env:
        ok = ok and 100 * spread <= float(env['BALANCE'])
    return ok, (
        f'; units {shares}, kernel us {us}, slowest {100 * spread:.0f}% over the average, '
        f'{resplits} resplits'
    )


def print_free_mode(m, env):
    """MODE=1: the counters of the resident part; with FPROF=1 its cycles too"""
    labels = os.path.join(OUT, 'resident.lbl')
    census, reads, starts, silent = m.mem(label(labels, 'fstat'), 4)
    print(
        f'free mode, all frames: {census} censuses, {reads} reads, {starts} starts, {silent} '
        'polls without an ack'
    )
    if env.get('FPROF') == '1':
        sums = m.mem(label(labels, 'fpsum'), 15)
        names = ('read', 'of it receiving', 'start', 'census', 'run sizes')
        print(
            'free mode cycles, all frames:',
            ', '.join(f'{name} {word24(sums, 3 * i)}' for i, name in enumerate(names)),
        )


def check_stats(env, res, frame_cycles, rounds):
    """STATS=1: wf_stats against the program's own timing (CIA 1, tstart to tstop)"""
    if env['STATS'] == '2':
        carry, error = res[32:34]
        print(f'wf_stats without the feature: C = {int(carry == 0xEE)}, A = {error}')
        return carry == 0xEE and error == 4
    cycles, inside, ready = word24(res, 32), word24(res, 35), word24(res, 42)
    calls, waits, frames = word(res, 38), word(res, 40), word(res, 45)
    print(
        f'wf_stats: frame {cycles} cycles (the host: {frame_cycles}), inside the framework '
        f'{inside}, {calls} calls, {waits} waits, first pass ready at {ready}, {frames} frames'
    )
    return (
        0 < frame_cycles - cycles < 1000
        and inside <= cycles
        and calls >= 1
        and frames == rounds
        and (ready == 0 if env.get('MODE') == '1' else 0 < ready <= cycles)
        and ('WAITS' not in env or (waits > 0) == (env['WAITS'] == '1'))
    )


def check_start(m, env, res, what, present):
    """ends the program for a run that stopped, or one that has shown all it can"""
    phase = PHASES.get(res[7], res[7])
    if env.get('BUSY_JOB') == '1' and (res[0] != 0xAA or res[11] != 4):
        sys.exit(f'busy wf_job: phase {phase}, A={res[11]}, expected C=1, A=4 and two frames')
    if res[0] != 0xAA:
        why = 'install error' if res[0] == 0xEE else 'timeout'
        print(f'{what}: STOPPED in phase "{phase}", {why}, C64 pc ${m.pc():04x}, {pcs(m, present)}')
        sys.exit(1)
    if env.get('EXPECT') == 'joberr':
        print(f'{what}: wf_job error {res[9]}, expected 7')
        sys.exit(0 if res[9] == 7 else 1)
    if res[9]:
        sys.exit(f'{what}: wf_job error {res[9]}')


def run_case(units, nbytes, env, *, report=False):
    """Run one checked job. The profiler requests the record only after all checks pass."""
    from mon import Mon

    if env.get('ROLES') == '1' and not roles(units, nbytes, env):
        sys.exit(1)
    rounds = int(env.get('ROUNDS', 3))
    prg = prepare(units, nbytes, env, int(env.get('HALT', 0)))
    present, what = drives(env), f'{units} units x {nbytes} bytes'
    m = Mon(drives=present, autostart=prg, inject=True)
    try:
        # IDLE=1: the program waits at $c03f before wf_uninstall
        res = m.wait_for(
            RESULT, 64, lambda r: finished(r) or env.get('IDLE') == '1' and r[63] == 0x77
        )
        if not finished(res) and res[63] == 0x77:
            idle_counters(m, present, res)
            m.c('> c03f 78', 0.2)
            res = m.wait_for(RESULT, 64, finished)
        check_start(m, env, res, what, present)

        want, alone = expected(units, nbytes, env, res[10] - 1)
        got = m.mem(0x4000, max({**want, **alone}) + 1)
        bad = sum(got[at] != v for at, v in {**want, **alone}.items())
        frame_cycles, missed = elapsed(res, 3), word(res, 1)
        nodes, frames = res[8], res[10]
        times = [word(res, 16 + 2 * i) for i in range(nodes)]
        shares = list(res[24 : 24 + nodes])
        back = in_dos(m, present)
        extra, balanced, stats = '', True, True
        if env.get('BUSY_JOB') == '1':
            extra = first_frame_intact(m, units, nbytes)
        if env.get('MEASURED') == '1' or env.get('TIMES') == '1':
            balanced, extra = check_times(m, env, present, times, shares, res[28])
        if env.get('MODE') == '1':
            print_free_mode(m, env)
        print(
            f'{what}, {nodes} nodes, {frames} frames: mismatches host {missed} (all frames), '
            f'harness {bad} (last frame); frame {frame_cycles} cycles, '
            f'{frame_cycles / len(want):.1f} per byte; nodes back in DOS: {back}{extra}'
        )
        if 'STATS' in env:
            stats = check_stats(env, res, frame_cycles, rounds)
        if not back or frames != rounds or not stats:
            sys.exit(1)
        if missed or bad:
            sys.exit(BAD_BYTES)
        if not balanced:
            sys.exit(BAD_TIMING)
        if report:
            order = list(m.mem(WF_NDEV, nodes))
            if sorted(order) != sorted(present) or sum(shares) != units:
                raise RuntimeError(f'unexpected node list or unit distribution: {order} {shares}')
            return res[32:47], res[47], order, shares, times
    finally:
        m.close()


if __name__ == '__main__':
    run_case(
        int(sys.argv[1]) if len(sys.argv) > 1 else 4,
        int(sys.argv[2]) if len(sys.argv) > 2 else 64,
        ENV,
    )
