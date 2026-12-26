"""The fractal kernel against model.py without an emulator (CI runs it): both builds, the 1541
family's and the 1581's, every row of several frames, every byte (tools/kernelsim.py); then a kernel
with one wrong table entry, which must fail. --costs: the drive cycles of each row, the uneven work
that free mode balances.

    python3 examples/fractal/test_kernel.py [--costs]
"""

import functools
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'tools'), HERE]
import model
from bypath import load
from kernelsim import Kernel, KernelError, check  # tools/kernelsim.py: kernels in Python

wulf64 = load('tools/build.py')  # the framework's builder


OUT = os.path.join(ROOT, 'build', 'fractal')
screen = functools.lru_cache(4)(model.screen)


def row(frame, unit):
    return bytes(screen(frame)[unit * 40 : unit * 40 + 40])


def params(frame):
    return [model.limit(frame)]  # the iteration limit


os.makedirs(OUT, exist_ok=True)
kernels, labels = wulf64.kernels(os.path.join(HERE, 'kernel.s'), OUT, 'test')
if '--costs' in sys.argv:
    k = Kernel(kernels['1541'], '1541')
    costs = [k.frame(31, r, 1, 40, params(31)) and k.cycles for r in range(25)]
    print('drive cycles per row, frame 31:', costs, 'sum', sum(costs))
    sys.exit()
try:
    check(
        {'1541': kernels['1541']},
        row,
        units=25,
        nbytes=40,
        frames=(0, 1, 7, 15, 31, 32, 255, 65535),
        params=params,
        labels=labels,
    )
    check(
        {'1581': kernels['1581']},
        row,
        units=25,
        nbytes=40,
        frames=(0, 31),
        params=params,
        labels=labels,
    )
except KernelError as e:
    sys.exit(f'FAIL {e}')
for drive, path in kernels.items():  # the negative control: one entry of the squares wrong
    broken = bytearray(open(path, 'rb').read())
    # 16 * 16 >> 5: 8 becomes 0
    broken[broken.rindex(bytes(model.SQ[k] & 255 for k in range(129))) + 16] ^= 8
    open(path, 'wb').write(broken)
    try:
        check({drive: path}, row, units=25, nbytes=40, frames=(31,), params=params, quiet=True)
        sys.exit(f'FAIL {drive}: a wrong table entry was not found')
    except KernelError:
        pass
