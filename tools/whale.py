# Draws the Migaloo logo: a white humpback whale on a deep-ocean disc.
# Usage: python tools/whale.py preview.png [texture.tga]   (env: SIZE=128, MODE=rim|disc|square)
# Writes a PNG preview and optionally a 32-bit TGA (what WoW loads). Pure Python, no PIL.
import math, os, struct, sys, zlib

N = int(os.environ.get("SIZE", "128"))  # output size
SS = 4           # supersampling per axis
MODE = os.environ.get("MODE", "rim")  # rim | disc | square

def rot(x, y, cx, cy, ang):
    a = math.radians(ang)
    dx, dy = x - cx, y - cy
    return dx * math.cos(a) + dy * math.sin(a), -dx * math.sin(a) + dy * math.cos(a)

def ell(x, y, s, grow=0.0):
    cx, cy, rx, ry, ang = s
    u, v = rot(x, y, cx, cy, ang)
    return (u / (rx + grow)) ** 2 + (v / (ry + grow)) ** 2 < 1.0

# whale parts (canvas coords 0..1, y down). Swimming left, rising slightly.
BODY = [
    (0.45, 0.555, 0.235, 0.118, -8),    # main body
    (0.30, 0.560, 0.120, 0.100, -4),    # blunt head
    (0.62, 0.505, 0.150, 0.070, -22),   # back toward the tail
    (0.74, 0.445, 0.090, 0.040, -32),   # tail stock
]
FLUKES = [
    (0.795, 0.335, 0.078, 0.027, -76),  # upper fluke
    (0.862, 0.425, 0.066, 0.026, 14),   # lower fluke
    (0.815, 0.395, 0.035, 0.030, 0),    # fluke root
]
FIN = [(0.44, 0.705, 0.115, 0.026, 48)]  # long humpback pectoral fin
DORSAL = [(0.585, 0.445, 0.030, 0.012, -40)]
WHALE = BODY + FLUKES + FIN + DORSAL

EYE = (0.250, 0.548, 0.013)
BUBBLES = [(0.13, 0.40, 0.022), (0.17, 0.30, 0.015), (0.12, 0.22, 0.010)]

def in_whale(x, y, grow=0.0):
    return any(ell(x, y, s, grow) for s in WHALE)

def mix(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(len(a)))

def sample(x, y):
    """RGBA 0..1 for one sample point."""
    r = math.hypot(x - 0.5, y - 0.5)
    if MODE == "rim":
        if r > 0.485:
            return (0, 0, 0, 0)
        # bronze rim, then dark ring, then ocean
        if r > 0.455:
            return (0.62, 0.48, 0.24, 1)
        if r > 0.440:
            return (0.06, 0.10, 0.16, 1)
    elif MODE == "disc" and r > 0.5:
        return (0, 0, 0, 0)
    deep, shallow = (0.03, 0.13, 0.27), (0.13, 0.42, 0.66)
    t = max(0.0, min(1.0, (y - 0.08) / 0.85))
    col = mix(shallow, deep, t)
    # light rays from the surface
    ray = 0.5 + 0.5 * math.sin((x * 9 + y * 2.5) * math.pi)
    col = mix(col, (0.30, 0.60, 0.85), 0.10 * ray * (1 - t))
    # bubbles
    for bx, by, br in BUBBLES:
        d = math.hypot(x - bx, y - by)
        if d < br:
            return (*mix(col, (0.85, 0.95, 1.0), 0.55 if d > br * 0.6 else 0.25), 1)
    if in_whale(x, y):
        if math.hypot(x - EYE[0], y - EYE[1]) < EYE[2]:
            return (0.05, 0.08, 0.12, 1)
        # white whale, shaded slightly blue-grey on the underside
        shade = max(0.0, min(1.0, (y - 0.50) / 0.16))
        c = mix((0.98, 0.99, 1.0), (0.70, 0.80, 0.88), shade * 0.8)
        # ventral grooves under the head
        if 0.23 < x < 0.37 and y > 0.600:
            if (math.sin(y * 260) > 0.75):
                c = mix(c, (0.55, 0.65, 0.75), 0.6)
        return (*c, 1)
    if in_whale(x, y, 0.012):   # dark outline for contrast at small sizes
        return (0.02, 0.06, 0.12, 1)
    return (*col, 1)

def render():
    px = []
    for j in range(N):
        row = []
        for i in range(N):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sj in range(SS):
                for si in range(SS):
                    x = (i + (si + 0.5) / SS) / N
                    y = (j + (sj + 0.5) / SS) / N
                    r, g, b, a = sample(x, y)
                    acc[0] += r * a; acc[1] += g * a; acc[2] += b * a; acc[3] += a
            n = SS * SS
            a = acc[3] / n
            if a > 0:
                row.append((acc[0] / acc[3], acc[1] / acc[3], acc[2] / acc[3], a))
            else:
                row.append((0, 0, 0, 0))
        px.append(row)
    return px

def to8(v): return max(0, min(255, int(round(v * 255))))

def write_png(path, px):
    raw = b"".join(b"\x00" + bytes(to8(c) for p in row for c in p) for row in px)
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", N, N, 8, 6, 0, 0, 0))
    data += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    open(path, "wb").write(data)

def write_tga(path, px):
    # uncompressed 32-bit BGRA, top-left origin (descriptor bit 5) with 8 alpha bits
    head = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 0x28)
    body = b"".join(bytes((to8(p[2]), to8(p[1]), to8(p[0]), to8(p[3]))) for row in px for p in row)
    open(path, "wb").write(head + body)

if __name__ == "__main__":
    px = render()
    write_png(sys.argv[1], px)
    if len(sys.argv) > 2:
        write_tga(sys.argv[2], px)
