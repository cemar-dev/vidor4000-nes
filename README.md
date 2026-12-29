# Vidor4000 NES

NES su Arduino MKR Vidor 4000, con giochi da microSD e controller PS4.
Si compila interamente con GitHub Actions.

## Hardware

- Arduino MKR Vidor 4000 e monitor HDMI
- MKR MEM Shield con microSD FAT32
- controller PS4 via USB, con adattatore OTG a Y

La FPGA usa D7, D8, D9 e D10. D4 e D5 sono dello shield.

## Uso

1. Copiare i giochi `.nes` nella cartella `NES` della microSD.
2. Actions → *Compila FPGA Vidor 4000 NES* → *Run workflow*.
3. Scaricare `vidor-nes-sketch` e caricare lo sketch `vidor_nes`.

All'accensione compare l'elenco dei giochi (fino a 150).

| PS4 | Menu | Gioco |
|---|---|---|
| Croce su/giù | scegli | croce |
| Croce sinistra/destra | cambia pagina | croce |
| X | avvia | A |
| Quadrato | | B |
| Share | | Select |
| Options | avvia | Start |
| Share + Options per 1 secondo | | torna al menu |

Per aggiungere giochi non serve ricompilare.

Non caricare ROM commerciali nel repository.

## Struttura

- `fpga/`: PPU, memorie, caricamento SPI, uscita video e progetto Quartus 18.1
- `fpga/T65/`: CPU 6502
- `arduino/`: sketch, programma NES del menu e avvio della FPGA via JTAG
- `tools/`: preparazione della build, ROM di prova, conversione del bitstream

## Limiti attuali

- solo mapper 0 (NROM)
- nessun audio

## Licenza e crediti

Il progetto è distribuito con licenza **GPL v3** (vedi `LICENSE`). I file di
altri autori mantengono la propria:

- **T65**, core 6502 in `fpga/T65/`, di Daniel Wallner, Mike Johnson, Wolfgang
  Scherr e Morten Leikvoll: licenza di tipo BSD, riportata in ogni file.
- **Avvio della FPGA** in `arduino/`: `VidorJTAG`, `VidorMailbox` e `jtag_host`
  sono di Arduino, LGPL 2.1 o successiva (`LICENSE-LGPL-2.1.txt`); `libxsvf.h` e
  `tap.c` vengono da libxsvf (Clifford Wolf e RIEGL), licenza di tipo ISC.
- **USB Host Library SAMD**, installata dall'IDE e non inclusa: GPL v2.

Il progetto è nato provando
[NES-FPGA-Emulator](https://github.com/Daniel-Butt/NES-FPGA-Emulator) di Daniel
Butt, di cui non contiene più codice. Buona parte del codice è stata scritta con
l'aiuto di un'intelligenza artificiale.

Nintendo e NES sono marchi dei rispettivi proprietari. Questo è un progetto
amatoriale, non affiliato a Nintendo, Arduino o Intel.
