"""The hello kernel against model.py without an emulator (CI runs it): both builds, the 1541
family's and the 1581's, many frames, every byte, by the rules of docs/kernels.md
(tools/kernelsim.py).

    python3 examples/hello/test_kernel.py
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


OUT = os.path.join(ROOT, 'build', 'hello')
screen = functools.lru_cache(4)(model.screen)


def column(frame, unit):
    """what the kernel must emit for a unit: screen column `unit`, top to bottom"""
    return bytes(screen(frame)[row * 40 + unit] for row in range(25))


os.makedirs(OUT, exist_ok=True)
kernels, labels = wulf64.kernels(os.path.join(HERE, 'kernel.s'), OUT, 'test')
try:
    check(
        kernels,
        column,
        units=40,
        nbytes=25,
        frames=[*range(70), 255, 256, 1000, 65535],
        labels=labels,
    )
except KernelError as e:
    sys.exit(f'FAIL {e}')
