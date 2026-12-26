"""The screens kernel against model.py without an emulator (CI runs it): both builds, the 1541
family's and the 1581's, many frames with their parameters, every byte (tools/kernelsim.py); then a
kernel with one wrong table entry, which must fail.

    python3 examples/screens/test_kernel.py
"""

import functools
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'tools'), HERE]
import model
from bypath import load
from kernelsim import KernelError, check  # tools/kernelsim.py: kernels in Python

wulf64 = load('tools/build.py')  # the framework's builder


OUT = os.path.join(ROOT, 'build', 'screens')
ROWS = 24
screen = functools.lru_cache(4)(model.screen)


def column(frame, unit):
    return bytes(screen(frame)[row * 40 + unit] for row in range(ROWS))


os.makedirs(OUT, exist_ok=True)
kernels, labels = wulf64.kernels(os.path.join(HERE, 'kernel.s'), OUT, 'test')
try:
    check(
        kernels,
        column,
        units=40,
        nbytes=ROWS,
        frames=[*range(70), 255, 256, 1000, 65535],
        params=model.params,
        labels=labels,
    )
except KernelError as e:
    sys.exit(f'FAIL {e}')
for drive, path in kernels.items():  # the negative control: one entry of the shades wrong
    broken = bytearray(open(path, 'rb').read())
    broken[broken.rindex(bytes(model.RAMP)) + 5] ^= 1
    open(path, 'wb').write(broken)
    try:
        check(
            {drive: path},
            column,
            units=40,
            nbytes=ROWS,
            frames=range(3, 6),
            params=model.params,
            quiet=True,
        )
        sys.exit(f'FAIL {drive}: a wrong table entry was not found')
    except KernelError:
        pass
