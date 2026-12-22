#!/usr/bin/env python3
"""Genera una ROM NES di prova (mapper 0) senza codice di terzi.

Mostra due righe di testo e una pallina che si muove con la croce;
tenendo premuto A il testo diventa rosso.
"""
import sys

FONT = {
    "V": "X...X X...X X...X X...X X...X .X.X. ..X..",
    "I": ".XXX. ..X.. ..X.. ..X.. ..X.. ..X.. .XXX.",
    "D": "XXXX. X...X X...X X...X X...X X...X XXXX.",
    "O": ".XXX. X...X X...X X...X X...X X...X .XXX.",
    "R": "XXXX. X...X X...X XXXX. X.X.. X..X. X...X",
    "N": "X...X XX..X X.X.X X..XX X...X X...X X...X",
    "E": "XXXXX X.... X.... XXXX. X.... X.... XXXXX",
    "S": ".XXXX X.... X.... .XXX. ....X ....X XXXX.",
    "K": "X...X X..X. X.X.. XX... X.X.. X..X. X...X",
    "M": "X...X XX.XX X.X.X X.X.X X...X X...X X...X",
    "U": "X...X X...X X...X X...X X...X X...X .XXX.",
    "L": "X.... X.... X.... X.... X.... X.... XXXXX",
    "A": ".XXX. X...X X...X XXXXX X...X X...X X...X",
    "P": "XXXX. X...X X...X XXXX. X.... X.... X....",
}
BALL = [0x3C, 0x7E, 0xFF, 0xFF, 0xFF, 0xFF, 0x7E, 0x3C]

chr_rom = bytearray(8192)
tile = {" ": 0}
for n, (letter, rows) in enumerate(FONT.items(), start=2):
    tile[letter] = n
    for y, row in enumerate(rows.split()):
        chr_rom[n * 16 + y] = int(row.replace("X", "1").replace(".", "0"), 2) << 2
chr_rom[16:24] = bytes(BALL)

code, labels, fixes = bytearray(), {}, []
ORG = 0xC000


def L(name): labels[name] = ORG + len(code)
def b(*v): code.extend(v)


def ab(op, name):                      # operando assoluto a 16 bit
    fixes.append((len(code) + 1, name, False)); b(op, 0, 0)


def rel(op, name):                     # salto relativo
    fixes.append((len(code) + 1, name, True)); b(op, 0)


def lda(v): b(0xA9, v)
def sta(a): b(0x8D, a & 255, a >> 8)
def ppuaddr(a): lda(a >> 8); sta(0x2006); lda(a & 255); sta(0x2006)


def copy(name, n):                     # copia n byte da tabella a PPUDATA
    b(0xA2, 0); L("c_" + name)
    ab(0xBD, name); sta(0x2007); b(0xE8, 0xE0, n); rel(0xD0, "c_" + name)


L("reset")
b(0x78, 0xD8, 0xA2, 0xFF, 0x9A)        # SEI CLD LDX #FF TXS
lda(0); sta(0x2000); sta(0x2001)
for i in "12":                         # aspetta due vblank
    L("vb" + i); b(0x2C, 0x02, 0x20); rel(0x10, "vb" + i)
ppuaddr(0x2000)                        # azzera i 1024 byte di nametable
lda(0); b(0xA0, 4, 0xA2, 0)
L("clr"); sta(0x2007); b(0xCA); rel(0xD0, "clr"); b(0x88); rel(0xD0, "clr")
ppuaddr(0x3F00); copy("pal", 32)
ppuaddr(0x2000 + 12 * 32 + 10); copy("t1", 12)
ppuaddr(0x2000 + 15 * 32 + 8); copy("t2", 16)
lda(0xF0); b(0xA2, 0)                  # sprite fuori schermo
L("oam"); b(0x9D, 0x00, 0x02, 0xE8); rel(0xD0, "oam")
lda(124); b(0x85, 0x10); lda(150); b(0x85, 0x11)   # X e Y della pallina
lda(0); sta(0x2005); sta(0x2005)
lda(0x80); sta(0x2000); lda(0x1E); sta(0x2001)
L("loop"); ab(0x4C, "loop")

L("nmi")
lda(1); sta(0x4016); lda(0); sta(0x4016)
b(0xA2, 8)                             # 8 pulsanti -> $12, A nel bit 7
L("pad"); b(0xAD, 0x16, 0x40, 0x4A, 0x26, 0x12, 0xCA); rel(0xD0, "pad")
for mask, op, zp, tag in ((1, 0xE6, 0x10, "r"), (2, 0xC6, 0x10, "l"),
                          (4, 0xE6, 0x11, "d"), (8, 0xC6, 0x11, "u")):
    b(0xA5, 0x12, 0x29, mask); rel(0xF0, "no_" + tag); b(op, zp); L("no_" + tag)
b(0xA5, 0x11); sta(0x0200); lda(1); sta(0x0201); lda(0); sta(0x0202)
b(0xA5, 0x10); sta(0x0203)
lda(0); sta(0x2003); lda(2); sta(0x4014)
ppuaddr(0x3F01)
b(0xA2, 0x30, 0xA5, 0x12); rel(0x10, "col"); b(0xA2, 0x16)
L("col"); b(0x8E, 0x07, 0x20)
lda(0); sta(0x2006); sta(0x2006); sta(0x2005); sta(0x2005)
b(0x40)                                # RTI

L("pal"); b(*([0x0F, 0x30, 0x10, 0x00] * 4 + [0x0F, 0x2A, 0x10, 0x00] * 4))
L("t1"); b(*(tile[c] for c in "VIDOR NES OK"))
L("t2"); b(*(tile[c] for c in "MUOVI LA PALLINA"))

for pos, name, relative in fixes:
    if relative:
        d = labels[name] - (ORG + pos + 1)
        assert -128 <= d <= 127
        code[pos] = d & 255
    else:
        code[pos:pos + 2] = labels[name].to_bytes(2, "little")

prg = bytearray(code.ljust(16384, b"\xFF"))
for off, name in ((0x3FFA, "nmi"), (0x3FFC, "reset"), (0x3FFE, "reset")):
    prg[off:off + 2] = labels[name].to_bytes(2, "little")

with open(sys.argv[1], "wb") as f:
    f.write(b"NES\x1A" + bytes([1, 1, 1, 0]) + bytes(8) + prg + chr_rom)
