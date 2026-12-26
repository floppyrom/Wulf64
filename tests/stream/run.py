"""The streaming frame loop (docs/streaming.md) in x64sc on one to four 1581s: lockstep or stream
frames of one unit per node (tests/api/testk.s), into two buffers by turns, with the main program's
own work and a 50 Hz interrupt load.

    . .tools/env.sh
    python3 tests/stream/run.py [--types 1581,1581,1581,1581] [SETTING=value ...]

Checks every received byte and the last two buffers. Prints the rate, the misses at the pace, and
the C64 cycles spent inside the framework's calls per frame. The settings (host.s has them all):

  MODE           0 lockstep, 2 stream
  FRAMES, BYTES  how many frames (50), bytes per node (32); JOBUNITS: units a frame
  DELAY          the nodes' work: about DELAY * 1,280 drive cycles
  MAINW, IRQW    the C64's work per frame and per PAL frame, in 1,280-cycle slices
  PACE           PAL frames per frame, 0: as fast as it goes
  TRACE=0        without the check of every store and the nodes' idle times
  VARLEN=1       WF_JF_VARLEN; TEOR=1: the WF_T_EOR gather; STATS=1: wf_stats too
  EXPECTJOB=1    wf_job must refuse the job

contracts.py runs the refusals and the lifecycle, matrix.py loads and paces.
"""

import argparse
import json
import sys
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
from analyze import analyze
from build import build, label, tass
from harness import finished, in_dos, pcs, placed, start_trace, verdict, word, word24
from mon import Mon, vice_version

OUT = ROOT / 'build' / 'stream'
RESIDENT, SETUP = 0x7000, 0x6000
RESULT = 0xC000
BUFFERS = {1: 0x4000, 0: 0x4400}  # by the frame's parity
FEATURE = {'TEOR': 'eor', 'STATS': 'stats', 'BOUNDED': 'timeout'}  # settings that need one


def settings(pairs, nodes):
    """SETTING=value on top of the defaults"""
    knobs = {
        'NODES': nodes, 'EXPECTJOB': 0, 'MODE': 0, 'TRACE': 1, 'FRAMES': 50, 'BYTES': 32,
        'DELAY': 0, 'MAINW': 0, 'IRQW': 0, 'PACE': 0, 'SLICE': 1,
    }  # fmt: skip
    knobs.update({k: int(v) for k, v in (pair.split('=') for pair in pairs)})
    if knobs.get('VARLEN'):
        knobs.setdefault('JOBFLAGS', 8)  # WF_JF_VARLEN
    return knobs


def expected(knobs, f):
    """{offset: byte} of frame f (testk.s): byte r of unit u is u * 29 + r * 7 + f + the parameter.
    With VARLEN byte 0 of a unit is its length n, and only bytes 0 to n arrive."""
    nbytes = knobs['BYTES']
    param = 0x5A + (f - 1) * knobs.get('PARAMSTEP', 0)
    out = {}
    for u in range(knobs.get('JOBUNITS', knobs['NODES'])):
        n = nbytes - 1
        if knobs.get('VARLEN'):
            n = ((f & 255) * 11 + u * 37) % nbytes
        for r in range(n + 1):
            out[u * nbytes + r] = (u * 29 + r * 7 + f + param) & 255
        if knobs.get('VARLEN'):
            out[u * nbytes] = n
    return out


def program(knobs):
    features = ('stream', *(f for k, f in FEATURE.items() if knobs.get(k)))
    parts = build(OUT, RESIDENT, SETUP, features=features)
    varlen = knobs.get('VARLEN', 0)
    kernel = tass(
        ROOT / 'tests' / 'api' / 'testk.s',
        OUT / 'testk81.bin',
        [('WF_TYPE', 4), ('VARLEN', varlen), ('STREAMK', varlen), ('BKEY', knobs.get('BKEY', 0))],
        labels=OUT / 'kernel.lbl',
    )
    defines = {
        **placed(parts, RESIDENT, SETUP),
        'KERN1581BIN': f'"{kernel}"',
        'STREAMBIN': f'"{parts["stream"]}"',
        **knobs,
    }
    return tass(
        HERE / 'host.s', OUT / 'host.prg', defines.items(), prg=True, labels=OUT / 'host.lbl'
    )


def trace_points(nodes):
    """the receive loops' stores, the end of each frame, and k_frame on every node"""
    points = [
        ('c', 'byte', label(OUT / 'resident.lbl', store))
        for store in ('xb_store', 'xq_store', 'xz_store')
    ]
    points.append(('c', 'frame_done', label(OUT / 'host.lbl', 'frame_done')))
    for dev in nodes:
        points.append((dev, 'enter', label(OUT / 'kernel.lbl', 'k_frame')))
        points.append((dev, 'leave', label(OUT / 'kernel.lbl', 'k_leave')))
    return points


def check_stats(res, frames, mode):
    """wf_stats: the last frame's record"""
    cycles, inside, ready = word24(res, 32), word24(res, 35), word24(res, 42)
    calls, waits, timed = word(res, 38), word(res, 40), word(res, 45)
    print(
        f'wf_stats: frame {cycles} cycles, inside the framework {inside}, {calls} calls, {waits} '
        f'waits, ready {ready}, {timed} frames timed (the host ran {frames})'
    )
    ready_ok = ready == 0 if mode == 2 else 0 < ready <= cycles
    return timed == frames and 0 < inside <= cycles and calls >= 1 and ready_ok


def main():
    ap = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    ap.add_argument('--types', default='1581,1581,1581,1581')
    ap.add_argument('settings', nargs='*', metavar='SETTING=value')
    a = ap.parse_args()
    drives = dict(enumerate(a.types.split(','), 8))
    knobs = settings(a.settings, len(drives))
    traced = knobs['TRACE'] and not knobs['EXPECTJOB']
    OUT.mkdir(parents=True, exist_ok=True)
    prg = program(knobs)
    trace = OUT / f'{uuid.uuid4().hex[:12]}.trace'  # short: VICE's monitor takes no long paths
    report = {}
    m = Mon(drives=drives, autostart=str(prg), inject=True)
    try:
        if traced:
            assert m.wait_byte(RESULT, 0x80, timeout=180), 'the program does not wait for the trace'
            names = start_trace(m, trace_points(drives), trace)
            m.c('> c000 00', 0.03)
        res = m.wait_for(RESULT, 48, finished, timeout=600)
        if res[0] != 0xAA:
            print(
                f'STOPPED: phase {res[1]}, error {res[13]}, C64 pc ${m.pc():04x}, {pcs(m, drives)}'
            )
            sys.exit(1)
        if knobs['EXPECTJOB']:
            print('PASS refused stream job:', a.types, *a.settings)
            return
        if traced:
            m.c('log off', 0.05)
            report = analyze(trace, names, knobs, lambda f: expected(knobs, f))
        if knobs.get('UNINSTALL') or knobs.get('AUTODRAIN'):
            assert in_dos(m, drives), 'the nodes did not return to DOS'
        bad = 0
        for f in (knobs['FRAMES'] - 1, knobs['FRAMES']):
            want = expected(knobs, f)
            got = m.mem(BUFFERS[f & 1], max(want) + 1)
            bad += sum(got[at] != v for at, v in want.items())
    finally:
        m.close()
    pal_frames, frames, misses = word(res, 2), word(res, 4), word(res, 6)
    calls = {
        name: int.from_bytes(res[16 + 4 * i :][:4], 'little') / frames
        for i, name in enumerate(('dest', 'frame', 'service'))
    }
    fps = 50 * frames / pal_frames
    print(
        f'{" ".join(f"{k}={v}" for k, v in knobs.items())}: {bad} wrong bytes, {frames} frames in '
        f'{pal_frames} PAL frames ({fps:.1f} a second), {misses} misses; C64 cycles a frame inside '
        f'the calls: {", ".join(f"wf_{k} {v:.0f}" for k, v in calls.items())}'
    )
    if traced:
        idle = report['idle_microseconds_per_node']
        print(f'{report["exact_stores"]} stores, all exact; the nodes idle {idle} us a frame')
    report.update(
        validation='x64sc-validated',
        emulator=vice_version(),
        knobs=knobs,
        fps=fps,
        misses=misses,
        frames=frames,
        last_buffer_mismatches=bad,
        call_cycles=calls,
    )
    name = '-'.join(f'{k}{v}' for k, v in knobs.items())
    (OUT / f'{name}.json').write_text(json.dumps(report, indent=2) + '\n')
    stats = check_stats(res, frames, knobs['MODE']) if knobs.get('STATS') else True
    verdict(bad == 0 and stats)


if __name__ == '__main__':
    main()
