"""The resident part's free mode log (built with FLOG = 2) as a timeline: one line per header
(START, cached START, READ, CENSUS, EXIT) with its time in C64 cycles from the first, the time since
the one before, the nodes' acks (Y or .) and, after a READ, the next run's count and job. Runs of
CENSUS headers no node answered are folded into one line.

    python3 tools/flog.py flog.bin [--all]

The input is the 4 KB ring from FLOGBUF ($c000) followed by the ring's write pointer (flw + 1,
2 bytes), dumped from the emulator after a run of a resident part built with defines=[('FLOG', 2)].
The times are the CIA 2 cascade (timer B low, timer A), so the part must run it.
"""

import argparse

NAMES = {0x40: 'START', 0x44: 'STARTc', 0x80: 'READ'}


def events(data, base=0xC000):
    buf, ptr = data[:4096], (data[4096] | data[4097] << 8) - base
    seq = buf[ptr:] + buf[:ptr]  # oldest first
    i, out = 0, []
    while i < len(seq):
        b = seq[i]
        if b in (0xF0, 0xF1):
            out.append(('poll', b & 1))
            i += 1
        elif b == 0xEE and i + 2 < len(seq):
            out.append(('next', seq[i + 1], seq[i + 2]))
            i += 3
        elif (b & 0xF8) == 0x40 or (b & 0xFC) == 0x80 or b in (0xC0, 0xC4):
            if i + 3 >= len(seq):
                break
            tb, ah, al = seq[i + 1 : i + 4]
            out.append(('hdr', b, ((0xFF - tb) << 16) | (0xFFFF - (ah << 8 | al))))
            i += 4
        else:  # the ring's oldest bytes may be from before the log
            out.append(('?', b))
            i += 1
    return out


def lines(ev, fold=True):
    rows, t0, prev = [], None, None
    for e in ev:
        if e[0] == 'hdr':
            b, t = e[1], e[2]
            t0 = t if t0 is None else t0
            name = {0xC0: 'CENSUS', 0xC4: 'EXIT'}.get(b) or NAMES[b & 0xFC] + str(b & 3)
            rows.append(
                [(t - t0) & 0xFFFFFF, (t - prev) & 0xFFFFFF if prev is not None else 0, name, '']
            )
            prev = t
        elif e[0] == 'poll' and rows:
            rows[-1][3] += ' Y' if e[1] else ' .'
        elif e[0] == 'next' and rows:
            rows[-1][3] += f' next={e[1]} job={e[2]}'
    out, empty = [], []
    for r in rows:
        if fold and r[2] == 'CENSUS' and 'Y' not in r[3]:
            empty.append(r)
            continue
        if empty:
            out.append(
                f'          ({len(empty)} censuses without an answer, {empty[0][0]} to {empty[-1][0]})'
            )
            empty = []
        out.append(f'{r[0]:9d} +{r[1]:7d} {r[2]}{r[3]}')
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('log')
    ap.add_argument('--all', action='store_true', help='every CENSUS line')
    a = ap.parse_args()
    print('\n'.join(lines(events(open(a.log, 'rb').read()), fold=not a.all)))


if __name__ == '__main__':
    main()
