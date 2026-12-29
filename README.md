# Vidor4000 NES

> **Thanks to Daniel Butt.** This project started from his [NES-FPGA-Emulator](https://github.com/Daniel-Butt/NES-FPGA-Emulator), the first NES I got running on my MKR Vidor 4000. His code has since been replaced and is no longer included here, but without his work this project would not have begun.

NES on the FPGA of the Arduino MKR Vidor 4000: games from a microSD card, HDMI video and sound, and PS4 controller. Everything is built with GitHub Actions, with no need to install Quartus.

## Hardware

- Arduino MKR Vidor 4000 and an HDMI display (sound needs speakers on the TV or monitor)
- MKR MEM Shield with a FAT32 microSD card
- PS4 controller connected via USB, with a powered OTG Y adapter

The FPGA uses pins D7, D8, D9 and D10. D4 and D5 are used by the shield.

## Usage

1. Copy your `.nes` games to a `NES` folder on the microSD card. Long file names are fine.
2. Build the project (see below) and upload the `vidor_nes` sketch to the board.
3. At power-on a menu lists the games, up to 150.

| PS4 | Menu | Game |
|---|---|---|
| D-pad up/down | select | D-pad |
| D-pad left/right | change page | D-pad |
| Cross | start | A |
| Square or R1 | | B |
| Share | | Select |
| Options | start | Start |
| Share + Options for 1 second | | back to the menu |

Adding games does not require a new build. No games are included: do not upload commercial ROMs to this repository.

While a game or the menu is running, the board LED is steady when the controller is connected and blinks slowly while waiting for it. Five flashes mean that the FPGA is not responding, six that USB did not start.

## Building

The workflow **Compila FPGA Vidor 4000 NES** is started manually from the *Actions* tab. It downloads Quartus Prime Lite 18.1 from a private repository, using the `BUILD_TOOLS_TOKEN` secret, so in a fork that step has to be adapted.

The `vidor-nes-sketch` artifact contains the complete sketch, including the FPGA bitstream. To compile it, the Arduino IDE needs the **Arduino SAMD Boards** package and the **SD** and **USB Host Library SAMD** libraries.

After the first upload the USB port is used by the controller: to upload again, double-press the reset button on the board.

## Structure

- `fpga/`: PPU, sound chip, mapper, SDRAM controller, internal memories, SPI loader, HDMI video and audio output and Quartus project
- `fpga/T65/`: 6502 CPU
- `arduino/`: sketch, NES program for the menu and FPGA start via JTAG
- `tools/`: build preparation, test ROM, bitstream conversion

## Current limits

- mappers 0 (NROM), 1 (MMC1), 2 (UxROM) and 3 (CNROM) only
- games with a save battery work, but saves are lost at power-off or when returning to the menu

## Use of artificial intelligence

Much of the code in this project was written with the assistance of an artificial intelligence. Builds and tests on the board were carried out by the author.

## License and credits

The project is distributed under the **GPL v3** license (see `LICENSE`). Third-party files keep their own terms:

- **T65**, 6502 core in `fpga/T65/`, by Daniel Wallner, Mike Johnson, Wolfgang Scherr and Morten Leikvoll: BSD-style license, included in each file.
- **FPGA start** in `arduino/`: `VidorJTAG`, `VidorMailbox` and `jtag_host` are by Arduino, LGPL 2.1 or later (`LICENSE-LGPL-2.1.txt`); `libxsvf.h` and `tap.c` come from libxsvf (Clifford Wolf and RIEGL), ISC-style license.
- **USB Host Library SAMD**, installed from the Arduino IDE and not included: GPL v2.

Nintendo and NES are trademarks of their respective owners. This is a hobby project, not affiliated with Nintendo, Arduino or Intel.
