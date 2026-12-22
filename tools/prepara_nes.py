#!/usr/bin/env python3
"""Adatta i sorgenti di Daniel-Butt/NES-FPGA-Emulator alla compilazione su
GitHub Actions e ci inserisce la ROM scelta.

Uso: prepara_nes.py <cartella sorgenti> <gioco.nes> <cartella sketch>
"""
import re, shutil, sys
from pathlib import Path

src, rom_path, sketch = map(Path, sys.argv[1:4])
nes = src / "NES"


def stop(msg):
    sys.exit(f"::error::{msg}")


def edit(path, *changes):
    """Ogni sostituzione deve riuscire, altrimenti la build si ferma."""
    text = path.read_text(encoding="utf-8", errors="surrogateescape")
    for pattern, new, count in changes:
        text, n = re.subn(pattern, lambda m: new, text, flags=re.M)
        if n != count:
            stop(f"{path.name}: attese {count} sostituzioni, fatte {n}: {pattern}")
    path.write_text(text, encoding="utf-8", errors="surrogateescape")


# --- ROM -------------------------------------------------------------------
if not rom_path.is_file():
    stop(f"ROM non trovata: {rom_path}")
rom = rom_path.read_bytes()
if rom[:4] != b"NES\x1A":
    stop("il file non e' una ROM in formato iNES")
mapper = (rom[6] >> 4) | (rom[7] & 0xF0)
if mapper != 0:
    stop(f"mapper {mapper} non supportato: funziona solo il mapper 0")
if rom[4] not in (1, 2) or rom[5] != 1:
    stop("servono 16 o 32 KB di PRG e 8 KB di CHR-ROM")
start = 16 + (512 if rom[6] & 4 else 0)
size = rom[4] * 16384
prg, chr_rom = rom[start:start + size], rom[start + size:start + size + 8192]
if len(prg) != size or len(chr_rom) != 8192:
    stop("ROM troncata")
vertical = bool(rom[6] & 1)
print(f"ROM: {rom_path.name}, PRG {size // 1024} KB, "
      f"mirroring {'verticale' if vertical else 'orizzontale'}")

prg = prg * (32768 // size)
(nes / "games/rom.mif").write_text(
    "WIDTH=8;\nDEPTH=32768;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n"
    + "".join(f"{i:X} : {v:02X};\n" for i, v in enumerate(prg)) + "END;\n")
edit(nes / "MemoryController.vhd", (r'"games/Donkey Kong Jr\.mif"', '"games/rom.mif"', 1))

chr_vhdl = ",\n\t\t".join(
    ", ".join(f'x"{v:02X}"' for v in chr_rom[i:i + 16]) for i in range(0, 8192, 16))
edit(nes / "ROM_INIT.vhd",
     (r"^\ttype CHR_ROM_ARRAY is .*$",
      "\ttype CHR_ROM_ARRAY is array (0 to 8191) of std_logic_vector(7 downto 0);\n"
      f"\tconstant GAME_CHR_ROM : CHR_ROM_ARRAY := (\n\t\t{chr_vhdl});", 1))

# --- PPU: mirroring preso dalla ROM (l'originale ha solo quello verticale) ---
bit = 0 if vertical else 1
table = {"00": 0, "01": 0 if bit else 1, "10": 1 if bit else 0, "11": 1}
changes = [(r"DONKEY_KONG_JR_CHR_ROM", "GAME_CHR_ROM", 1),
           (r'NAME_IDX := "0" & unsigned\(PPU_CTRL_IN\(PPU_CTRL_IDX\)\(0 downto 0\)\);',
            "NAME_IDX := unsigned(PPU_CTRL_IN(PPU_CTRL_IDX)(1 downto 0));", 1),
           (r"ATR_TBL_IDX := NAME_IDX & ",
            f'ATR_TBL_IDX := "0" & NAME_IDX({bit} downto {bit}) & ', 1),
           (r"ATR_TBL\(to_integer\(addr\(11 downto 10\) & ",
            f'ATR_TBL(to_integer("0" & addr({10 + bit} downto {10 + bit}) & ', 1)]
for sel, page in table.items():
    for var in ("NAME_OFFSET", "NAME_OFFSET2"):
        changes.append((rf'^\t+when "{sel}" \t=> {var} := .*$',
                        f'\t\t\t\t\twhen "{sel}" => {var} := x"{"3C0" if page else "000"}";', 1))
edit(nes / "PPU.vhd", *changes)

# --- progetto Quartus --------------------------------------------------------
edit(nes / "NES.qsf",
     (r'"20\.1\.1 Lite Edition"', '"18.1.0 Lite Edition"', 1),
     (r"^set_global_assignment -name SMART_RECOMPILE ON$",
      "set_global_assignment -name SMART_RECOMPILE OFF\n"
      "set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL", 1))
for d in ("db", "incremental_db", "output_files"):   # resti di Quartus 20.1
    shutil.rmtree(nes / d, ignore_errors=True)

# --- sketch Arduino -----------------------------------------------------------
sketch.mkdir(parents=True, exist_ok=True)
for f in ("jtag.c", "jtag.h", "defines.h"):
    shutil.copy(src / "Arduino/Sketch" / f, sketch / f)
shutil.copy(src / "Arduino/Sketch/Sketch.ino", sketch / f"{sketch.name}.ino")
defines = sketch / "defines.h"
text = defines.read_text(errors="surrogateescape")
for name, header in (("signatures[4096]", "signature.h"), ("bitstream[]", "app.h")):
    text, n = re.subn(re.escape(name) + r" = \{.*?\n\};",
                      f'{name} = {{\n#include "{header}"\n}};', text, flags=re.S)
    if n != 1:
        stop(f"defines.h: blocco {name} non trovato")
defines.write_text(text, errors="surrogateescape")
