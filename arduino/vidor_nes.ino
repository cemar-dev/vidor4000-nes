// NES su MKR Vidor 4000: gioco dalla microSD del MKR MEM Shield,
// controller PS4 via USB (adattatore OTG a Y).
// app.h, signature.h, defines.h, jtag.c e jtag.h vengono dal workflow.
//
// LED: fisso = controller collegato, un lampo lento = in attesa del controller.
// Lampi ripetuti con pausa = errore:
//   2 microSD non letta      3 file NES/GIOCO.NES mancante
//   4 gioco non supportato   5 FPGA non risponde o copia non riuscita
//   6 USB non avviata
// Con gli errori 2, 3 e 4 parte la ROM di prova.

#include <PS4USB.h>
#include <SPI.h>
#include <SD.h>
#include <wiring_private.h>
#include "jtag.h"
#include "defines.h"

const char NOME_GIOCO[] = "NES/GIOCO.NES";

const int PIN_SD_CS    = 4;   // MEM Shield: microSD
const int PIN_FLASH_CS = 5;   // MEM Shield: flash, non usata
const int PIN_NES_CS   = 7;   // FPGA, sullo stesso bus SPI (D8, D9, D10)

const SPISettings SPI_NES(4000000, MSBFIRST, SPI_MODE0);

USBHost usbHost;
PS4USB PS4(&usbHost);

enum { NES_A, NES_B, NES_SELECT, NES_START, NES_UP, NES_DOWN, NES_LEFT, NES_RIGHT };

uint8_t bufferSD[512];
uint8_t errore = 0;
bool eraConnesso = false;
unsigned long ultimoInvio = 0;

// ---------------------------------------------------------------- FPGA

void nesInizio(uint8_t comando) {
  SPI.beginTransaction(SPI_NES);
  digitalWrite(PIN_NES_CS, LOW);
  SPI.transfer(comando);
}

void nesFine() {
  digitalWrite(PIN_NES_CS, HIGH);
  SPI.endTransaction();
}

void nesComando(uint8_t comando, uint8_t valore) {
  nesInizio(comando);
  SPI.transfer(valore);
  nesFine();
}

// Legge la somma dei byte ricevuti; false se la FPGA non risponde
bool nesSomma(uint16_t &somma) {
  nesInizio(0x50);
  uint8_t firma = SPI.transfer(0);
  uint8_t alto = SPI.transfer(0);
  uint8_t basso = SPI.transfer(0);
  nesFine();
  somma = ((uint16_t)alto << 8) | basso;
  return firma == 0x4E;
}

// ---------------------------------------------------------------- gioco

// Copia "lunghezza" byte dal file alla memoria del NES
bool copia(File &file, uint8_t comando, uint16_t indirizzo, uint32_t lunghezza, uint16_t &somma) {
  while (lunghezza > 0) {
    int n = lunghezza < sizeof(bufferSD) ? lunghezza : sizeof(bufferSD);
    if (file.read(bufferSD, n) != n) return false;

    nesInizio(comando);
    SPI.transfer(indirizzo >> 8);
    SPI.transfer(indirizzo & 0xFF);
    for (int i = 0; i < n; i++) {
      SPI.transfer(bufferSD[i]);
      somma += bufferSD[i];
    }
    nesFine();

    indirizzo += n;
    lunghezza -= n;
  }
  return true;
}

// Restituisce 0 se il gioco e' partito, altrimenti il codice di errore
uint8_t caricaGioco() {
  uint16_t ricevuta;
  if (!nesSomma(ricevuta)) return 5;

  if (!SD.begin(PIN_SD_CS)) return 2;

  File file = SD.open(NOME_GIOCO);
  if (!file) return 3;

  uint8_t h[16];
  if (file.read(h, 16) != 16 || h[0] != 'N' || h[1] != 'E' || h[2] != 'S' || h[3] != 0x1A) {
    file.close();
    return 4;
  }

  // Alcuni file vecchi hanno testo nell'ultima parte dell'intestazione:
  // in quel caso il byte 7 non e' affidabile
  uint8_t mapper = h[6] >> 4;
  if (h[12] == 0 && h[13] == 0 && h[14] == 0 && h[15] == 0) mapper |= h[7] & 0xF0;

  uint8_t prg = h[4];    // blocchi da 16 KB
  uint8_t chr = h[5];    // blocchi da 8 KB, 0 = CHR-RAM
  bool quattroSchermi = h[6] & 8;
  uint32_t inizio = 16 + ((h[6] & 4) ? 512 : 0);

  if (mapper != 0 || prg < 1 || prg > 2 || chr > 1 || quattroSchermi ||
      file.size() < inizio + prg * 16384UL + chr * 8192UL) {
    file.close();
    return 4;
  }

  nesComando(0x30, 0);   // ferma il NES

  uint16_t somma = 0;
  bool ok = file.seek(inizio);
  if (prg == 1) {        // 16 KB: visibili due volte
    ok = ok && copia(file, 0x10, 0x0000, 16384, somma);
    ok = ok && file.seek(inizio);
    ok = ok && copia(file, 0x10, 0x4000, 16384, somma);
  } else {
    ok = ok && copia(file, 0x10, 0x0000, 32768, somma);
  }

  if (chr == 1) {
    ok = ok && copia(file, 0x20, 0x0000, 8192, somma);
  } else {
    nesInizio(0x20);
    SPI.transfer(0);
    SPI.transfer(0);
    for (int i = 0; i < 8192; i++) SPI.transfer(0);
    nesFine();
  }
  file.close();

  if (!ok || !nesSomma(ricevuta) || ricevuta != somma) return 5;

  uint8_t controllo = 1;              // avvia
  if (h[6] & 1) controllo |= 2;       // mirroring verticale
  if (chr == 0) controllo |= 4;       // CHR-RAM
  nesComando(0x30, controllo);
  return 0;
}

// ---------------------------------------------------------------- controller

uint8_t leggiPS4() {
  uint8_t s = 0;

  if (PS4.getButtonPress(CROSS))   s |= 1 << NES_A;
  if (PS4.getButtonPress(SQUARE))  s |= 1 << NES_B;
  if (PS4.getButtonPress(SHARE))   s |= 1 << NES_SELECT;
  if (PS4.getButtonPress(OPTIONS)) s |= 1 << NES_START;

  bool su = PS4.getButtonPress(UP);
  bool giu = PS4.getButtonPress(DOWN);
  bool sinistra = PS4.getButtonPress(LEFT);
  bool destra = PS4.getButtonPress(RIGHT);

  // Sulla croce del NES due direzioni opposte non sono possibili
  if (su && !giu)          s |= 1 << NES_UP;
  if (giu && !su)          s |= 1 << NES_DOWN;
  if (sinistra && !destra) s |= 1 << NES_LEFT;
  if (destra && !sinistra) s |= 1 << NES_RIGHT;

  return s;
}

void aggiornaLed(bool connesso) {
  if (errore) {
    unsigned long t = millis() % (errore * 400UL + 1200UL);
    digitalWrite(LED_BUILTIN, t < errore * 400UL && t % 400 < 200);
  } else {
    digitalWrite(LED_BUILTIN, connesso || (millis() / 1000) % 2);
  }
}

// ---------------------------------------------------------------- avvio

void setup() {
  // Tutti i dispositivi SPI disattivati prima di accendere il bus
  digitalWrite(PIN_SD_CS, HIGH);
  pinMode(PIN_SD_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);
  pinMode(PIN_FLASH_CS, OUTPUT);

  setup_fpga();   // avvia il bitstream del NES

  digitalWrite(PIN_NES_CS, HIGH);
  pinMode(PIN_NES_CS, OUTPUT);
  SPI.begin();
  delay(100);

  errore = caricaGioco();

  if (usbHost.Init() == -1 && errore == 0) errore = 6;
}

void loop() {
  usbHost.Task();

  bool connesso = PS4.connected();
  if (connesso != eraConnesso) {
    eraConnesso = connesso;
    if (connesso) PS4.setLed(Green);
  }

  // Se il controller viene scollegato, tutti i pulsanti sono rilasciati
  if (millis() - ultimoInvio >= 4) {
    ultimoInvio = millis();
    nesComando(0x40, connesso ? leggiPS4() : 0);
  }

  aggiornaLed(connesso);
}
