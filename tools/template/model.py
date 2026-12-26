"""What the kernel must compute, in Python: the reference for test.py and run.py. Change it first,
then kernel.s."""

RAMP = [
    0x20, 0x2E, 0x3A, 0x2D, 0x3D, 0x2B, 0x2A, 0x23, 0xA0, 0x23, 0x2A, 0x2B, 0x3D, 0x2D, 0x3A, 0x2E,
]  # fmt: skip
UNITS, BYTES = 40, 25


def unit(frame, u):
    """the bytes of unit u (a screen column, top to bottom) in this frame"""
    return bytes(RAMP[(u * 5 + frame * 3 + row * 9 & 255) >> 4] for row in range(BYTES))


def screen(frame):
    """the 1000 screen codes of a frame"""
    columns = [unit(frame, u) for u in range(UNITS)]
    return bytes(columns[u][row] for row in range(BYTES) for u in range(UNITS))
