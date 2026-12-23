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

- `fpga/`: PPU, memorie, caricamento SPI e progetto Quartus 18.1
- `arduino/`: sketch e programma NES del menu
- `tools/`: preparazione della build, ROM di prova, conversione del bitstream

CPU, PLL e uscita HDMI vengono da
[Daniel-Butt/NES-FPGA-Emulator](https://github.com/Daniel-Butt/NES-FPGA-Emulator),
scaricato a un commit fisso durante la compilazione perché non ha una licenza.

## Limiti attuali

- solo mapper 0 (NROM)
- nessun audio
