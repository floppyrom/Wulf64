"""Trace actual received bytes per wf_service call in x64sc (VICE 3.11).

Checks pauses inside units, layout segments, block ends, time bytes and
queue passes. A changing limit exercises resumption with zero (ready pass).
The byte count comes from executed receiver stores, not its budget variable.
Run one emulator at a time. Optional argument filters the case names.
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
import run as api
from build import label
from harness import elapsed, in_dos, start_trace, trace_events
from mon import Mon, vice_version

RECEIVE_LOOPS = ('xb_store', 'xq_store', 'xz_store')  # their stores, in the resident part


def wait(m, target, timeout=180):
    res = m.wait_for(0xC000, 32, lambda r: r[0] in (target, 0xEE), timeout=timeout)
    assert res[0] == target, (target, res.hex(), m.pc())
    return res


CASES = [
    ('one-byte-1541', '1541', 4, 64, 0, 1, 1, 0, 0),
    ('seven-mixed-columns', '1541,1571,1581,1570', 40, 25, 1, 7, 1, 0, 1),
    ('32-four-1581-table', '1581,1581,1581,1581', 10, 25, 2, 32, 2, 0, 1),
    ('31-mixed-passes', '1541,1571,1581,1570', 12, 100, 0, 31, 1, 0, 1),
    ('255-1581-passes', '1581', 8, 255, 0, 255, 1, 0, 0),
    ('one-byte-times', '1541', 254, 1, 0, 1, 1, 0, 0),
    ('changing-mixed', '1541,1571,1581,1570', 8, 50, 0, 7, 1, 1, 0),
    ('zero-legacy-columns', '1541,1571,1581,1570', 40, 25, 1, 0, 1, 0, 1),
    ('cached-changing-1581', '1581,1581,1581,1581', 4, 32, 0, 7, 1, 1, 0, 0),
]


def service_calls(path, names):
    """the wf_service calls in a trace: limit, bytes received, cycles"""
    calls, call = [], None
    for e in trace_events(path, names):
        if e['name'] == 'call':
            assert call is None
            call, start = {'limit': e['a'], 'bytes': 0}, e['tick']
        elif e['name'] == 'byte':
            call['bytes'] += 1
        else:
            call['cycles'] = e['tick'] - start
            # A pass has at most four queue pages on each of four nodes.
            assert call['bytes'] <= (call['limit'] or 4 * 4 * 255), call
            calls.append(call)
            call = None
    assert call is None and calls
    return calls


def run(case):
    name, types, units, nbytes, layout, limit, pause, change, assign, *options = case
    times = options[0] if options else 1
    env = {
        'TYPES': types, 'NINST': str(len(types.split(','))), 'LAYOUT': str(layout),
        'RX_LIMIT': str(limit), 'SERVICE_PAUSE': str(pause), 'SERVICE_CHANGE': str(change),
        'SERVICE_TRACE': '1', 'ROUNDS': '2', 'TIMES': str(times), 'IRQ': '1', 'ASSIGN': str(assign),
        'DELAY': '1',
    }  # fmt: skip
    prg = Path(api.prepare(units, nbytes, env))
    host, resident = prg.with_suffix('.lbl'), Path(api.OUT) / 'resident.lbl'
    points = [
        ('c', 'call', label(host, 'service_call')),
        ('c', 'return', label(host, 'service_return')),
        *(('c', 'byte', label(resident, store)) for store in RECEIVE_LOOPS),
    ]
    out = ROOT / 'build' / 'service'
    out.mkdir(parents=True, exist_ok=True)
    trace = out / (name + '.trace')
    present = api.drives(env)
    m = Mon(drives=present, autostart=str(prg), inject=True)
    try:
        wait(m, 0x80)
        names = start_trace(m, points, trace)
        m.c('> c000 00', 0.02)
        res = wait(m, 0xAA)
        m.c('log off', 0.1)
        assert res[1:3] == b'\0\0' and res[10] == 2, res.hex()
        assert in_dos(m, present)
    finally:
        m.close()
    calls = service_calls(trace, names)
    expected = 2 * (units * nbytes + 2 * len(present) * times)
    assert sum(c['bytes'] for c in calls) == expected
    if limit == 0:
        assert max(c['bytes'] for c in calls) > 255, 'whole-pass service was not exercised'
    item = {
        'case': name, 'types': types.split(','), 'units': units, 'bytes_per_unit': nbytes,
        'layout': layout, 'initial_limit': limit, 'pause_pal_frames': pause,
        'changing_limit': bool(change), 'assignment': assign, 'frames': 2,
        'received_bytes': expected, 'calls': len(calls),
        'max_bytes_per_call': max(c['bytes'] for c in calls),
        'max_call_cycles': max(c['cycles'] for c in calls),
        'max_receiving_call_cycles': max(c['cycles'] for c in calls if c['bytes']),
        'frame_cycles_last': elapsed(res, 3),
    }  # fmt: skip
    print(
        f'PASS {name}: {expected} received bytes; {len(calls)} calls; '
        f'max {item["max_bytes_per_call"]} bytes, {item["max_call_cycles"]} C64 cycles; '
        'all frames exact, nodes back in DOS',
        flush=True,
    )
    return item


def main():
    filt = sys.argv[1] if len(sys.argv) > 1 else ''
    version = vice_version()
    assert 'VICE 3.11' in version
    report = {
        'validation': 'x64sc-validated',
        'emulator': version,
        'timing': 'C64 trace stopwatch from JSR wf_service to its return; includes IRQs',
        'byte_count': 'executed receive-loop stores (xb_store, xq_store or xz_store); independent of budget bookkeeping',
        'cases': [run(c) for c in CASES if filt in c[0]],
    }
    assert report['cases']
    (ROOT / 'build/service' / ('service' + ('-' + filt if filt else '') + '.json')).write_text(
        json.dumps(report, indent=2) + '\n'
    )
    print('PASS all selected service bounds and resumption checks', flush=True)


if __name__ == '__main__':
    main()
