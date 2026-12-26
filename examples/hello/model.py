"""The hello kernel's result in Python (kernel.s): the screen codes of frame f, row by row."""

import math

SIN = [round(31.5 + 31.5 * math.sin(2 * math.pi * i / 64)) for i in range(64)]
# the shades of hello.s's character set ($40 + 0 .. 15: black through purple and pink to yellow),
# the middle stretched for contrast
RAMP = [0x40 + s for s in (0, 0, 1, 3, 5, 7, 8, 10, 12, 14, 15, 15)]


def screen(f):
    """1000 bytes: screen RAM after frame f"""
    out = bytearray(1000)
    for u in range(40):
        for r in range(25):
            v = SIN[(u * 4 + f) & 63] + SIN[(r * 6 + f * 2) & 63] + SIN[(u + r + f * 3) & 63]
            out[r * 40 + u] = RAMP[v >> 4]
    return bytes(out)
