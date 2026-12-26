"""Profile a byte-checked lockstep job in PAL x64sc or decode an application's wf_stats record.

python3 tools/wfprofile.py --types 1541,1581 --units 8 --bytes 32 --rounds 4 --json
python3 tools/wfprofile.py --record frame.bin
python3 tools/wfprofile.py --stream-report build/stream/matrix/results.json
"""

import argparse
import io
import json
import sys
from contextlib import redirect_stdout
from pathlib import Path

from check_kernel import DRIVES

TIMINGS = ('auto', 'fast', 'normal', 'safe', 'eor')


def decode(record):
    """Decode a 15-byte wf_stats record. Times are C64 cycles."""
    if len(record) != 15:
        raise ValueError('wf_stats requires exactly 15 bytes')

    def part(i, n=2):
        return int.from_bytes(record[i : i + n], 'little')

    frame, inside, ready = part(0, 3), part(3, 3), part(10, 3)
    if max(inside, ready) > frame:
        raise ValueError('timing beyond the frame, check for counter wrap')
    return dict(
        frame=frame,
        inside=inside,
        outside=frame - inside,
        calls=part(6),
        waits=part(8),
        ready=ready or None,
        after_ready=frame - ready if ready else None,
        frames=part(13),
    )


def drive_list(value):
    kinds = value.split(',')
    if not 1 <= len(kinds) <= 4 or any(t not in DRIVES for t in kinds):
        raise argparse.ArgumentTypeError(
            'choose one to four comma-separated drives from ' + ', '.join(DRIVES)
        )
    return kinds


def benchmark(types, units, size, rounds, *, delay=0):
    """Run the model-checked API probe with per-node kernel timers."""
    if not (1 <= units <= 255 and 1 <= size <= 255 and units * size <= 4096):
        raise ValueError('use 1–255 units and bytes per unit, at most 4096 bytes in total')
    if not (1 <= rounds <= 85 and 0 <= delay <= 255):
        raise ValueError('use 1–85 rounds and a delay of 0–255')
    sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tests' / 'api'))
    try:
        from run import run_case
    finally:
        sys.path.pop(0)
    env = dict(
        TYPES=','.join(types), NINST=str(len(types)), ROUNDS=str(rounds), STATS='1', TIMES='1',
        DELAY=str(delay),
    )  # fmt: skip
    log = io.StringIO()
    try:
        with redirect_stdout(log):
            record, chosen, order, shares, ticks = run_case(units, size, env, report=True)
    except SystemExit as error:
        raise RuntimeError(f'API probe failed ({error.code})\n{log.getvalue().strip()}') from error
    result = decode(record)
    if not 0 < chosen < len(TIMINGS) or not result['ready']:
        raise RuntimeError('missing lockstep timing')
    nodes = []
    for dev, count, elapsed in zip(order, shares, ticks):
        kind = types[dev - 8]
        node = dict(device=dev, drive=kind, units=count)
        node['kernel_us'] = elapsed * (256 if kind.startswith('1541') else 128) if count else 0
        nodes.append(node)
    result.update(
        nodes=nodes,
        checked_bytes=units * size * rounds,
        requested='auto',
        cached_timing=TIMINGS[chosen],
        cycles_per_byte=result['frame'] / (units * size),
    )
    return result


def stream_profile(data):
    """Read one checked 1581 trace from tests/stream/run.py, preserving its averaging window."""
    if (
        not isinstance(data, dict)
        or data.get('validation') != 'x64sc-validated'
        or data.get('last_buffer_mismatches') != 0
    ):
        raise ValueError('expected a successful x64sc streaming report')
    try:
        idle = data['idle_microseconds_per_node']
        compute = data['compute_drive_cycles_per_node']
        nodes = [
            dict(device=int(d), kernel_us=compute[d] / 2, idle_us=idle[d])
            for d in sorted(idle, key=int)
        ]
        if len(nodes) != data['knobs']['NODES'] or set(idle) != set(compute):
            raise ValueError('incomplete node timings')
        return dict(
            nodes=nodes, frame=data['steady_c64_cycles_per_frame'], frames=data['frames'],
            service=data['call_cycles']['service'], checked_bytes=data['exact_stores'],
            mode=data['knobs']['MODE'], bytes_per_unit=data['knobs']['BYTES'],
        )  # fmt: skip
    except (KeyError, TypeError) as error:
        raise ValueError('need a streaming report with TRACE=1') from error


def display(result):
    if 'service' in result:
        print(
            'Mode {mode}, {bytes_per_unit} bytes/unit, {frame:.1f} C64 cycles/frame, '
            '{service:.1f} in service, {checked_bytes} bytes checked'.format(**result)
        )
        for node in result['nodes']:
            print(
                'Device {device}  {kernel_us:.1f} us in kernel  {idle_us:.1f} us idle'.format(
                    **node
                )
            )
        return
    print(
        f'Last frame {result["frame"]} C64 cycles, {result["inside"]} inside Wulf64, '
        f'{result["outside"]} outside, {result["calls"]} calls, {result["waits"]} waits'
    )
    if result['ready'] is not None:
        print(
            f'First pass ready by cycle {result["ready"]}, {result["after_ready"]} cycles left in frame'
        )
    if 'nodes' in result:
        print(
            f'PAL x64sc, {result["checked_bytes"]} bytes checked, {result["cycles_per_byte"]:.1f} cycles/byte'
        )
        for node in result['nodes']:
            print(
                'Device {device} ({drive})  {units} units  {kernel_us} us of kernel work'.format(
                    **node
                )
            )


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--types', type=drive_list, default='1541,1581')
    p.add_argument('--units', type=int, default=8)
    p.add_argument('--bytes', type=int, default=32)
    p.add_argument('--rounds', type=int, default=3)
    p.add_argument(
        '--delay', type=int, default=0, help='extra drive work per unit in the test kernel'
    )
    source = p.add_mutually_exclusive_group()
    source.add_argument(
        '--record', type=Path, help='read a raw wf_stats record instead of using x64sc'
    )
    source.add_argument('--stream-report', type=Path, help='read a TRACE=1 JSON report or matrix')
    p.add_argument('--json', action='store_true')
    a = p.parse_args()
    try:
        if a.stream_report:
            data = json.loads(a.stream_report.read_text())
            report = (
                [stream_profile(row) for row in data]
                if isinstance(data, list)
                else stream_profile(data)
            )
        elif a.record:
            report = decode(a.record.read_bytes())
        else:
            report = benchmark(a.types, a.units, a.bytes, a.rounds, delay=a.delay)
    except (OSError, ValueError, RuntimeError) as error:
        p.error(str(error))
    if a.json:
        print(json.dumps(report, indent=2))
    else:
        for item in report if isinstance(report, list) else [report]:
            display(item)
