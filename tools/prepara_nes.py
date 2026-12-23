#!/usr/bin/env python3
"""Prepara la cartella di compilazione del NES.

Dal progetto Daniel-Butt/NES-FPGA-Emulator prende CPU, PLL e uscita HDMI, li
adatta al nuovo core di fpga/ e aggiunge la ROM di prova.

Uso: prepara_nes.py <sorgenti originali> <rom.nes> <cartella build> <cartella sketch>
"""
import re, shutil, sys
from pathlib import Path

src, rom_path, build, sketch = map(Path, sys.argv[1:5])
repo = Path(__file__).resolve().parent.parent
nes = src / "NES"


def stop(msg):
    sys.exit(f"::error::{msg}")


def adapt(name, *changes):
    """Copia un file in build; ogni sostituzione deve riuscire una volta."""
    text = (nes / name).read_text(encoding="utf-8", errors="surrogateescape")
    text = text.replace("\r\n", "\n")
    for pattern, new in changes:
        text, n = re.subn(pattern, lambda m: new, text)
        if n != 1:
            stop(f"{name}: sostituzione riuscita {n} volte: {pattern}")
    (build / Path(name).name).write_text(text, encoding="utf-8", errors="surrogateescape")


build.mkdir(parents=True, exist_ok=True)
sketch.mkdir(parents=True, exist_ok=True)
for f in (repo / "fpga").iterdir():
    shutil.copy(f, build / f.name)
(build / "nes_vidor.qpf").write_text('PROJECT_REVISION = "nes_vidor"\n')

for name in ("opcode_constants.vhd", "ip/DVI_OUT/DVI_OUT.v", "ip/DVI_OUT/TMDS_ENCODE.v"):
    adapt(name)

# La CPU usa il clock principale con un segnale di avanzamento (CE)
adapt("CPU_6502.vhd",
      (r"CLK\s*: in std_logic;", "CLK : in std_logic;\n\t\tCE  : in std_logic;"),
      (r"if\(CPU_STATE = FETCH\) then", "if(CE = '1' and CPU_STATE = FETCH) then"),
      (r"process\(CLK, RESET, NMIE\)", "process(CLK)"),
      (r"if \(NMIE = '1'\) then\s*NMI_STATE <= CALLED;\s*--reset CPU\s*"
       r"elsif \(RESET = '1'\) then\s*CPU_STATE <= INIT0;\s*"
       r"elsif \(rising_edge\(CLK\)\) then",
       "if rising_edge(CLK) then\n\t\tif (RESET = '1') then\n\t\t\tCPU_STATE <= INIT0;\n"
       "\t\t\tNMI_STATE <= STANDBY;\n\t\t\tOAM_COUNT <= (others => '0');\n"
       "\t\telsif (CE = '1') then"),
      (r"end case;\s*end if;\s*end process;\s*end RTL;",
       "end case;\n\t\tend if;\n\t\tif (NMIE = '1') then\n\t\t\tNMI_STATE <= CALLED;\n"
       "\t\tend if;\n\t\tend if;\n\tend process;\n\nend RTL;"),
      # STA/STX/STY assoluti non devono leggere prima il registro di destinazione
      (r"ADDR <= DATA_IN & M\(7 downto 0\);\s*R <= '1';\s*--PC <=",
       "ADDR <= DATA_IN & M(7 downto 0);\n\t\t\t\t\t\t\t\t\t\t\t"
       "if (IR(7 downto 4) /= x\"8\") then R <= '1'; end if;\n\t\t\t\t\t\t\t\t\t\t\t--PC <="))

# Terza uscita del PLL a 25 MHz per il video
adapt("vidor50PLL.vhd",
      (r"clk2_divide_by => \d+", "clk2_divide_by => 48"),
      (r"clk2_multiply_by => \d+", "clk2_multiply_by => 25"))

# --- ROM di prova: si vede se la microSD non viene letta ----------------------
rom = rom_path.read_bytes()
if rom[:4] != b"NES\x1A" or rom[4] not in (1, 2) or rom[5] != 1 or len(rom) != 16 + rom[4] * 16384 + 8192:
    stop("ROM di prova non valida")
size = rom[4] * 16384
prg, chars = rom[16:16 + size] * (32768 // size), rom[16 + size:]


def mif(name, data):
    (build / name).write_text(
        f"WIDTH=8;\nDEPTH={len(data)};\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n"
        + "".join(f"{i:X} : {v:02X};\n" for i, v in enumerate(data)) + "END;\n")


mif("prg.mif", prg)
mif("chr_lo.mif", bytes(v for i, v in enumerate(chars) if not i & 8))
mif("chr_hi.mif", bytes(v for i, v in enumerate(chars) if i & 8))

# --- sketch Arduino -----------------------------------------------------------
shutil.copy(repo / "arduino/vidor_nes.ino", sketch / f"{sketch.name}.ino")
shutil.copy(repo / "arduino/nes_menu.h", sketch / "nes_menu.h")
for f in ("jtag.c", "jtag.h"):
    shutil.copy(src / "Arduino/Sketch" / f, sketch / f)
text = (src / "Arduino/Sketch/defines.h").read_text(errors="surrogateescape")
for name, header in (("signatures[4096]", "signature.h"), ("bitstream[]", "app.h")):
    text, n = re.subn(re.escape(name) + r" = \{.*?\n\};",
                      f'{name} = {{\n#include "{header}"\n}};', text, flags=re.S)
    if n != 1:
        stop(f"defines.h: blocco {name} non trovato")
(sketch / "defines.h").write_text(text, errors="surrogateescape")
