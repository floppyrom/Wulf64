"""What the tests in x64sc share: the result bytes of their C64 programs (host.s), the framework's
place in those programs, and numbers out of memory."""

import re
import sys
from pathlib import Path

PAL_CLOCK = 985248  # C64 cycles a second
PAL_FRAME = 19656  # C64 cycles a frame
DONE, STOPPED = 0xAA, 0xEE  # a host's first result byte: finished, a call returned an error
DOS = {'1541': 0xC000, '1541-II': 0xC000, '1570': 0x8000, '1571': 0x8000, '1581': 0x8000}


def finished(res):
    return res[0] in (DONE, STOPPED)


def word(b, at=0):
    return b[at] | b[at + 1] << 8


def word24(b, at=0):
    return word(b, at) | b[at + 2] << 16


def elapsed(b, at=0):
    """the cycles that two chained CIA timers counted down from $ffffffff: low word, high word"""
    return (0xFFFF - word(b, at + 2)) * 65536 + 0xFFFF - word(b, at)


def differ(got, want):
    """how many bytes differ"""
    return sum(x != y for x, y in zip(got, want))


def cluster(types, nodes):
    """{device: type} from device 8 on, for '1581' (all of them) or '1541,1571,...'"""
    names = types.split(',')
    return {8 + i: names[i] if len(names) > 1 else names[0] for i in range(nodes)}


def placed(parts, resident, setup):
    """the definitions that every host takes: where the two C64 parts go, and their files"""
    return {
        'WF_RESIDENT': f'${resident:04x}',
        'WF_SETUP': f'${setup:04x}',
        'SETUPPRG': f'"{parts["setup"]}"',
        'RESPRG': f'"{parts["resident"]}"',
    }


def pcs(m, devices):
    """the drives' program counters, for a message"""
    return ' '.join(f'{d}: ${m.pc(dev=d) or 0:04x}' for d in devices)


def in_dos(m, drives):
    """whether every drive of {device: type} runs its ROM"""
    return all((m.pc(dev=d) or 0) >= DOS[t] for d, t in drives.items())


def nearest(labels, address, lo=0, hi=0x10000):
    """'$1234 name+5': the label at or before an address, out of a 64tass label file"""
    best = (0, '?')
    for line in open(labels):
        m = re.match(r'\s*(\S+)\s*=\s*(\$[0-9a-fA-F]+|[0-9]+)\s*$', line)
        if m:
            v = int(m[2][1:], 16) if m[2].startswith('$') else int(m[2])
            if max(lo, best[0]) <= v <= address < hi:
                best = (v, m[1])
    return f'${address:04x} {best[1]}+{address - best[0]}'


def verdict(ok):
    """prints PASS or FAIL and ends the program with its exit status"""
    print('PASS' if ok else 'FAIL')
    sys.exit(0 if ok else 1)


def start_trace(m, points, path):
    """Logs every execution of the points [(device, name, address)], device 'c' for the C64, to
    path. Returns what trace_events needs to name them. The program must be waiting."""
    Path(path).unlink(missing_ok=True)
    names = {}
    for dev, name, address in points:
        reply = m.c(f'trace exec {dev}:{address:04x}', 0.05)
        number = re.search(r'TRACE: (\d+)', reply)
        assert number, reply
        names[int(number[1])] = dev, name
    m.c(f'logname "{path}"', 0.05)
    m.c('log on', 0.05)
    return names


def trace_events(path, names):
    """The events of a log: device, name, the clock, A, and for an sta address,y its address."""
    event = None
    for line in Path(path).read_text().splitlines():
        hit = re.search(r'#(\d+) \(Trace\s+exec', line)
        if hit:
            event = names[int(hit[1])]
        state = re.search(r'A:([\da-f]{2}) X:[\da-f]{2} Y:([\da-f]{2}).*\s(\d+)\s*$', line, re.I)
        if event is None or not state:
            continue
        store = re.search(r'STA \$([\da-f]{4}),Y', line, re.I)
        yield dict(
            dev=event[0],
            name=event[1],
            tick=int(state[3]),
            a=int(state[1], 16),
            address=(int(store[1], 16) + int(state[2], 16)) & 0xFFFF if store else None,
        )
        event = None
