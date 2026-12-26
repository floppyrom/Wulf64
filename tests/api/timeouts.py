"""Exercise stalled senders in py65, then optionally check complete frames in PAL x64sc.

python3 tests/api/timeouts.py [--x64sc]
"""

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

from py65.devices.mpu6502 import MPU

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
from build import FEATURES, build, label


def stalled(out, features):
    fw = build(out, 0x6000, 0x5000, features=features + ('timeout',))
    image = Path(fw['resident']).read_bytes()
    base = int.from_bytes(image[:2], 'little')

    def sym(name):
        return label(out / 'resident.lbl', name)

    def call(state, budget, pending=False):
        cpu = MPU()
        m = cpu.memory
        m[base : base + len(image) - 2] = image[2:]
        m[sym('fstate')] = state
        m[0xDD00] = 0  # DATA held low indefinitely
        if pending:
            m[sym('w_pending')] = 1
            if 'free' in features:
                m[sym('fx')] = 2
            m[sym('fidx')] = 2
            m[sym('scursor')] = 2
        entry = base + 155
        m[0x200:0x203] = [0x20, entry & 255, entry >> 8]
        cpu.x, cpu.y, cpu.pc = budget & 255, budget >> 8, 0x200
        service = sym('wf_service_')
        calls = 0
        for _ in range(50000):
            if cpu.pc == 0x203:
                break
            calls += cpu.pc == service
            cpu.step()
        else:
            raise AssertionError('stuck inside wf_wait_for')
        if calls != (budget if state else 0) or m[sym('fbusy')] or m[sym('fstate')] != state:
            raise AssertionError(f'wrong call count or frame state for {state}, {budget}, {calls}')
        if bool(cpu.p & 1) != bool(state) or (state and cpu.a != sym('WF_ERR_TIMEOUT')):
            raise AssertionError(f'wrong status for {state}, {budget}')
        kept = ('w_pending', 'fidx', 'scursor') + (('fx',) if 'free' in features else ())
        if pending and [m[sym(k)] for k in kept] != [1, 2, 2, 2][: len(kept)]:
            raise AssertionError('lost the acknowledged sender')

    call(0, 0)
    call(0, 65535)
    for budget in (0, 1, 255, 256, 257):
        call(sym('FS_WAIT'), budget)
    if 'free' in features:
        call(sym('FS_FREE'), 2, True)
    if 'stream' in features:
        call(sym('FS_STREAM'), 2, True)
    if 'free' in features or 'stream' in features:
        # A sender left waiting in an abandoned frame (a timeout, then wf_uninstall and a new
        # cluster): the next wf_frame must not resume that read. It forgets it before any bus
        # access.
        cpu = MPU()
        m = cpu.memory
        m[base : base + len(image) - 2] = image[2:]
        m[sym('fstate')] = sym('FS_IDLE')
        m[sym('w_pending')] = 1
        m[sym('jok')] = 1  # a job that wf_job accepted
        cpu.pc = sym('wf_frame_')
        for _ in range(40):
            if cpu.pc == sym('x_ready'):
                break
            cpu.step()
        if m[sym('w_pending')]:
            raise AssertionError('wf_frame kept the pending sender of an earlier frame')
    print('PASS stalled DATA, budget and idle checks', features)


def frames():
    from run import run_case

    mixed = '1541,1570,1571,1581'
    for options in (
        dict(TYPES='1541', RX_LIMIT='1'),
        dict(TYPES=mixed, IRQ='1', RX_LIMIT='1'),
        dict(TYPES='1581', TIMING='4', VARLEN='1', RX_LIMIT='1'),
        dict(TYPES='1581', MODE='1'),
        dict(TYPES=mixed, MODE='1'),
    ):
        run_case(4, 64, dict(BOUNDED='1', **options))
    subprocess.run(
        [
            sys.executable, ROOT / 'tests/stream/run.py', 'MODE=2', 'FRAMES=6', 'BOUNDED=1',
            'VARLEN=1', 'PARAMSTEP=17',
        ],
        check=True,
    )  # fmt: skip
    print('PASS bounded frame waits in x64sc')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--x64sc', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        for features in ((), ('stream', 'eor'), FEATURES, FEATURES + ('hook',)):
            stalled(Path(work), features)
    if args.x64sc:
        frames()
