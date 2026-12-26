"""Parse receiver stores and kernel intervals from x64sc monitor traces."""

from harness import trace_events


def analyze(path, names, knobs, expected):
    """names: start_trace's; expected(frame): {offset: byte}. Every store must be right and in its
    place; returns the counts and the nodes' idle and computing times."""
    frame = 1
    seen = set()
    nbytes = knobs['BYTES'] * knobs.get('JOBUNITS', knobs['NODES'])
    want = expected(frame)
    starts = {d: [] for d in range(8, 8 + knobs['NODES'])}
    ends = {d: [] for d in range(8, 8 + knobs['NODES'])}
    boundaries = []
    stores = 0
    for e in trace_events(path, names):
        name = e['name']
        if name == 'byte':
            address = e['address']
            base = 0x4000 if frame & 1 else 0x4400
            offset = address - base
            assert 0 <= offset < nbytes, (frame, hex(address), 'destination')
            assert offset not in seen, (frame, offset, 'duplicate store')
            assert offset in want and e['a'] == want[offset], (frame, offset, e['a'])
            seen.add(offset)
            stores += 1
        elif name == 'frame_done':
            assert len(seen) == len(want), (frame, len(seen), len(want))
            seen.clear()
            boundaries.append(e['tick'])
            frame += 1
            want = expected(frame)
        elif name == 'enter':
            starts[e['dev']].append(e['tick'])
        elif name == 'leave':
            ends[e['dev']].append(e['tick'])
    assert frame == knobs['FRAMES'] + 1 and not seen, (frame, seen)
    idle, compute = {}, {}
    for d in starts:
        assert len(starts[d]) == len(ends[d]) == knobs['FRAMES'], (d, len(starts[d]), len(ends[d]))
        assert all(a <= b for a, b in zip(starts[d], ends[d]))
        gaps = [a - b for a, b in zip(starts[d][1:], ends[d][:-1])]
        assert all(g >= 0 for g in gaps)
        idle[d] = sum(gaps) / len(gaps)
        compute[d] = sum(b - a for a, b in zip(starts[d], ends[d])) / len(starts[d])
    return {
        'exact_stores': stores,
        'idle_drive_cycles_per_node': idle,
        'idle_microseconds_per_node': {d: v / 2 for d, v in idle.items()},
        'compute_drive_cycles_per_node': compute,
        'steady_c64_cycles_per_frame': (boundaries[-1] - boundaries[0]) / (len(boundaries) - 1),
        'timing_method': 'x64sc per-device trace clocks. 1581 clocks count drive cycles at 2 MHz; C64 boundaries count C64 cycles. Idle is k_frame exit to the following k_frame entry; excludes priming and final drain.',
    }
