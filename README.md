# Vidor4000 NES

NES su Arduino MKR Vidor 4000, compilato interamente con GitHub Actions.

Il core è [Daniel-Butt/NES-FPGA-Emulator](https://github.com/Daniel-Butt/NES-FPGA-Emulator).
Non ha una licenza, quindi qui non è copiato: il workflow lo scarica a un commit
fisso e `tools/prepara_nes.py` lo adatta durante la compilazione.

## Compilare

1. Aggiungere il secret `BUILD_TOOLS_TOKEN` (lo stesso di vidor4000-c64).
2. Actions → *Compila FPGA Vidor 4000 NES* → *Run workflow*.
   Senza ROM viene usata quella di prova, generata da `tools/make_test_rom.py`.
3. Scaricare `vidor-nes-sketch` e caricare lo sketch `vidor_nes` sulla scheda.

Per un gioco: caricare il file in `rom/` e indicarne il percorso all'avvio.
Tenere il repository privato se contiene ROM commerciali.

## Limiti attuali

- solo mapper 0, con 8 KB di CHR-ROM
- nessun audio
- sprite 8x16 non supportati
- la ROM è dentro il bitstream: ogni gioco richiede una compilazione

## Differenze dall'originale

- ROM e grafica prese direttamente dal file `.nes`
- mirroring orizzontale o verticale letto dalla ROM (prima solo verticale)
- progetto riportato a Quartus 18.1
