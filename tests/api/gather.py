"""What a block costs beside its bytes: the C64 cycles of the wf_service calls of a frame of one byte
from each of four 1581s, measured in x64sc. Writes build/gather/report.json.

    . .tools/env.sh
    python3 tests/api/gather.py
"""

import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path[:0] = [str(ROOT / 'tests'), str(ROOT / 'tools')]
import run as api
from build import label
from harness import start_trace, trace_events
from mon import Mon, vice_version
from service import RECEIVE_LOOPS, wait

OUT = ROOT / 'build' / 'gather'
FRAMES, NODES = 3, 4
BYTE = 72  # C64 cycles of the receive loop for a byte


def calls_and_blocks(path, names):
    """the wf_service calls and the blocks received in them: bytes, blocks, cycles"""
    calls, blocks, call, block = [], [], None, None
    for e in trace_events(path, names):
        if e['name'] == 'call':
            assert call is None
            call = {'start': e['tick'], 'bytes': 0, 'blocks': 0}
        elif e['name'] == 'block':
            assert block is None
            block = {'start': e['tick'], 'bytes': 0}
            call['blocks'] += 1
        elif e['name'] == 'byte':
            call['bytes'] += 1
            block['bytes'] += 1
        elif e['name'] == 'done':
            block['cycles'] = e['tick'] - block.pop('start')
            blocks.append(block)
            block = None
        else:
            assert block is None
            call['cycles'] = e['tick'] - call.pop('start')
            calls.append(call)
            call = None
    assert call is None and block is None
    return calls, blocks


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    api.OUT = str(OUT)
    env = {'TYPES': '1581', 'NINST': str(NODES), 'ROUNDS': str(FRAMES), 'SERVICE_TRACE': '1'}
    prg = Path(api.prepare(NODES, 1, env))
    host, resident, trace = prg.with_suffix('.lbl'), OUT / 'resident.lbl', OUT / 'gather.trace'
    points = [
        ('c', 'call', label(host, 'service_call')),
        ('c', 'return', label(host, 'service_return')),
        ('c', 'block', label(resident, 'rblock')),
        ('c', 'done', label(resident, 'sv_block_done')),
        *(('c', 'byte', label(resident, store)) for store in RECEIVE_LOOPS),
    ]
    m = Mon(drives=api.drives(env), autostart=str(prg), inject=True)
    try:
        wait(m, 0x80)
        names = start_trace(m, points, trace)
        m.c('> c000 00', 0.02)
        res = wait(m, 0xAA)
        m.c('log off', 0.1)
        assert res[1:3] == b'\0\0' and res[10] == FRAMES, res.hex()
    finally:
        m.close()
    calls, blocks = calls_and_blocks(trace, names)
    count = FRAMES * NODES
    assert len(blocks) == count and sum(c['bytes'] for c in calls) == count
    receiving = [c for c in calls if c['bytes']]
    fixed = sum(c['cycles'] - BYTE * c['bytes'] for c in receiving) / count
    report = {
        'validation': 'x64sc-validated',
        'emulator': vice_version(),
        'fixed_cycles_per_block': fixed,
        'method': f'the cycles of the calls that receive, without {BYTE} a byte, by the blocks: '
        'includes the calls and the VIC, not the calls that find no node ready',
        'calls': calls,
        'blocks': blocks,
    }
    (OUT / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(
        f'PASS {count} bytes exact, {len(receiving)} calls that receive, {fixed:.2f} C64 cycles a '
        'block beside its bytes'
    )


if __name__ == '__main__':
    main()
