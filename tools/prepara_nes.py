#!/usr/bin/env python3
"""Prepara la cartella di compilazione e lo sketch del NES.

Uso: prepara_nes.py <rom di prova.nes> <cartella build> <cartella sketch>
"""
import shutil, sys
from pathlib import Path

rom_path, build, sketch = map(Path, sys.argv[1:4])
repo = Path(__file__).resolve().parent.parent

# --- progetto Quartus ---------------------------------------------------------
shutil.copytree(repo / "fpga", build, dirs_exist_ok=True)
(build / "nes_vidor.qpf").write_text('PROJECT_REVISION = "nes_vidor"\n')

# ROM di prova: contenuto iniziale delle memorie, finche' lo sketch non ne carica un altro
rom = rom_path.read_bytes()
if rom[:4] != b"NES\x1A" or rom[4] not in (1, 2) or rom[5] != 1 or len(rom) != 16 + rom[4] * 16384 + 8192:
    sys.exit("::error::ROM di prova non valida")
size = rom[4] * 16384
prg, chars = rom[16:16 + size] * (32768 // size), rom[16 + size:]


def mif(name, data):
    (build / name).write_text(
        f"WIDTH=8;\nDEPTH={len(data)};\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n"
        + "".join(f"{i:X} : {v:02X};\n" for i, v in enumerate(data)) + "END;\n")


mif("prg.mif", prg)
mif("chr_lo.mif", bytes(v for i, v in enumerate(chars) if not i & 8))
mif("chr_hi.mif", bytes(v for i, v in enumerate(chars) if i & 8))

# --- sketch Arduino: app.h e signature.h li aggiunge make_bitstream.py ----------
shutil.copytree(repo / "arduino", sketch, dirs_exist_ok=True)
(sketch / "vidor_nes.ino").replace(sketch / f"{sketch.name}.ino")
