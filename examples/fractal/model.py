"""The fractal kernel's result in Python (kernel.s): the Mandelbrot set, 40 x 25 characters, in
integers with 5 fraction bits, exactly as the drives compute it.

Unit r is screen row r: its 40 characters. Frame f's one parameter byte is the iteration limit.
A character is a shade (fractal.s's character set: SHADE + 0 .. 15, dithered from black through
two blues to white): a point that escapes after n iterations gets shade min(2 (n - 1), 15) (dark
far out, bright near the set), a point inside the set INSIDE (black)."""

SQ = [n * n >> 5 for n in range(129)]  # squares, 5 fraction bits, for |v| <= 4.0
SHADE = 0x40  # the character set's 16 shades
INSIDE = 0x50  # black


def limit(f):
    """the parameter byte of frame f: the iteration limit, 4 to 35 and round again"""
    return 4 + (f & 31)


def iterations(cx, cy, top):
    """the escape count of c = (cx + i cy) / 32, or top when it stays inside"""
    x = y = n = 0
    while n < top:
        if abs(x) > 64 or abs(y) > 64:  # |x| or |y| above 2.0
            break
        x2, y2 = SQ[abs(x)], SQ[abs(y)]
        if x2 + y2 > 128:  # |z|^2 above 4.0
            break
        s = SQ[abs(x + y)]  # (x + y)^2 - x^2 - y^2 = 2xy
        x, y = x2 - y2 + cx, s - x2 - y2 + cy
        n += 1
    return n


def char(n, top):
    return INSIDE if n >= top else SHADE + min(2 * (n - 1), 15)


def row(r, f):
    top = limit(f)
    cy = r * 3 - 36
    return bytes(char(iterations(u * 3 - 84, cy, top), top) for u in range(40))


def screen(f):
    """1000 bytes: the whole screen of frame f"""
    return b''.join(row(r, f) for r in range(25))


def cost(r, f):
    """the iterations row r takes in frame f (its cost, about)"""
    top = limit(f)
    return sum(iterations(u * 3 - 84, r * 3 - 36, top) for u in range(40))


if __name__ == '__main__':
    s = screen(31)
    for r in range(25):
        print(
            ''.join(
                ' .:-=+*#%@ABCDEF'[c - SHADE] if c != INSIDE else 'O'
                for c in s[r * 40 : r * 40 + 40]
            ),
            cost(r, 31),
        )
