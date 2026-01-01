#!/usr/bin/env python3
"""Genera assets/dmg/fondo.png (660×400): degradado y una flecha «arrastra» entre la app y Aplicaciones, sin texto. Solo biblioteca estándar."""
import struct, sys, zlib
W, H = 660, 400
def px(x, y):
    t = y / H; r, g, b = int(16 + 14 * t), int(24 + 22 * t), int(40 + 40 * t)          # degradado azul noche
    # flecha: cuerpo 250..370 × 193..207 y punta 370..405 (triángulo)
    dentro = (250 <= x <= 370 and 193 <= y <= 207) or (370 < x <= 405 and abs(y - 200) <= (405 - x) * 24 / 35)
    if dentro: r, g, b = 150, 190, 255
    return r, g, b
raw = b"".join(b"\x00" + bytes(c for x in range(W) for c in px(x, y)) for y in range(H))
def chunk(t, d): c = struct.pack(">I", len(d)) + t + d; return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
open(sys.argv[1] if len(sys.argv) > 1 else "assets/dmg/fondo.png", "wb").write(png)
