"""The kernel against model.py, without an emulator: every byte of both builds, for many frames and
ways to share the units out, with the cycles a unit takes. Run it after every change of kernel.s.

    python3 test.py [--profile]     # --profile: where the 1581's cycles go
"""

import sys

import build  # first: it finds the framework
import model
from kernelsim import Kernel, KernelError, check  # Wulf64's tools/kernelsim.py

paths, labels = build.kernels()
try:
    check(
        paths,
        model.unit,
        model.UNITS,
        model.BYTES,
        frames=[*range(40), 255, 256, 65535],
        labels=labels,
    )
except KernelError as e:
    sys.exit(f'FAIL {e}')
if '--profile' in sys.argv:
    k = Kernel(paths['1581'], '1581', labels=labels['1581'])
    k.profile()
    k.frame(0, 0, model.UNITS, model.BYTES)
    for name, cycles in k.report():
        print(f'{100 * cycles / k.cycles:5.1f} %  {cycles:8,}  {name}')
