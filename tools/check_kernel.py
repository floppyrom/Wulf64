"""Check a single, contiguous Wulf64 kernel binary (including its two-byte load address).

python3 tools/check_kernel.py 1541 build/hello/kernel1541.bin --reserve 0x600:0x680
"""

import argparse
from pathlib import Path

from gen_api import kernel_abi

DRIVES = ('1541', '1541-II', '1570', '1571', '1581')


def check_kernel(path, drive, reserved=(), *, idle=False):
    """Check a standard kernel image. Reserved ranges are [start, end) in drive memory."""
    if drive not in DRIVES:
        raise ValueError(f'unknown drive {drive}')
    family = '1581' if drive == '1581' else '1541 family'
    abi = {v['name']: v['value'] for v in kernel_abi()[family]}
    start, limit = abi['WFK_START'], abi['WFK_END']
    data = Path(path).read_bytes()
    entries = ('k_init', 'k_frame', 'k_begin') + (('k_wait',) if idle else ())
    if len(data) < 2 + 3 * len(entries):
        raise ValueError('truncated load address or kernel header')
    load = int.from_bytes(data[:2], 'little')
    if load != start:
        raise ValueError(f'{drive} needs a kernel at ${start:04x}, got ${load:04x}')
    image = data[2:]
    end = start + len(image)
    if end > limit:
        raise ValueError(f'{drive} kernel exceeds ${limit - 1:04x} by {end - limit} bytes')
    for i, entry in enumerate(entries):
        offset = 3 * i
        dest = int.from_bytes(image[offset + 1 : offset + 3], 'little')
        if image[offset] != 0x4C or not start <= dest < end:
            raise ValueError(f'{entry} needs an absolute JMP into the image')
    for lo, hi in reserved:
        if not 0 <= lo < hi <= 0x10000:
            raise ValueError('reserved range must have 0 <= start < end <= 65536')
        if max(lo, start) < min(hi, end):
            raise ValueError(f'kernel overlaps reserved ${lo:04x}-${hi - 1:04x}')
    return dict(start=start, end=end, size=len(image), remaining=limit - end)


def interval(spec):
    try:
        lo, hi = spec.split(':')
        return int(lo, 0), int(hi, 0)
    except ValueError:
        raise argparse.ArgumentTypeError('use START:END, e.g. 0x600:0x680') from None


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('drive', choices=DRIVES)
    parser.add_argument('file', type=Path)
    parser.add_argument(
        '--reserve', type=interval, action='append', default=[], metavar='START:END'
    )
    parser.add_argument('--idle', action='store_true', help='also require the k_wait entry')
    args = parser.parse_args()
    try:
        result = check_kernel(args.file, args.drive, args.reserve, idle=args.idle)
    except (OSError, ValueError) as error:
        parser.error(str(error))
    print(
        args.drive,
        '${start:04x}-${last:04x}, {size} bytes, {remaining} bytes to WFK_END'.format(
            last=result['end'] - 1, **result
        ),
    )
