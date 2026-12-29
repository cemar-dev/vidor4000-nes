// NES su MKR Vidor 4000: giochi dalla microSD del MKR MEM Shield,
// controller PS4 via USB (adattatore OTG a Y).
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).
//
// All'avvio un menu elenca i giochi della cartella NES della microSD.
//   Menu:   su/giu scegli, sinistra/destra pagina, X o Options avvia
//   Gioco:  X = A, Quadrato o R1 = B, Share = Select, Options = Start
//           Share + Options per un secondo = torna al menu
//
// LED: fisso = controller collegato, un lampo lento = in attesa del controller.
//   5 lampi = la FPGA non risponde, 6 lampi = USB non avviata

#include <PS4USB.h>
#include <SPI.h>
#include <SD.h>
#include "VidorMailbox.h"
#include "nes_menu.h"

__attribute__((used, section(".fpga_bitstream_signature")))
const unsigned char signatures[4096] = {
#include "signature.h"
};

__attribute__((used, section(".fpga_bitstream")))
const unsigned char bitstream[] = {
#include "app.h"
};

extern void enableFpgaClock();

const char CARTELLA[] = "NES";

const int PIN_SD_CS    = 4;   // MEM Shield: microSD
const int PIN_FLASH_CS = 5;   // MEM Shield: flash, non usata
const int PIN_NES_CS   = 7;   // FPGA, sullo stesso bus SPI (D8, D9, D10)

const SPISettings SPI_NES(4000000, MSBFIRST, SPI_MODE0);

USBHost usbHost;
PS4USB PS4(&usbHost);

enum { NES_A, NES_B, NES_SELECT, NES_START, NES_UP, NES_DOWN, NES_LEFT, NES_RIGHT };

// Elenco dei giochi
const int MAX_GIOCHI = 150;
const int LUNG_NOME = 26;
struct Gioco {
  char nome[LUNG_NOME + 1];
  uint16_t indice;            // posizione nella cartella
};
Gioco giochi[MAX_GIOCHI];
int numGiochi = 0;
int scelto = 0;

Sd2Card scheda;
SdVolume volume;
SdFile radice;
SdFile cartella;
bool cartellaAperta = false;

uint8_t bufferSD[512];
uint8_t errore = 0;
bool nelMenu = true;
bool attendiRilascio = false;   // ignora i tasti finche' non sono tutti rilasciati
bool eraConnesso = false;
unsigned long ultimoInvio = 0;
unsigned long inizioUscita = 0;

// ---------------------------------------------------------------- FPGA

// La FPGA parte con l'immagine di fabbrica: via JTAG le si dice
// di passare al nostro bitstream
bool avviaFpga() {
  enableFpgaClock();
  if (!VidorMailbox.begin()) return false;
  uint32_t comando = 3;
  VidorMailbox.sendEvent(&comando, 1);
  delay(1000);
  VidorMailbox.end();
  return true;
}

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

// Scrive un blocco nella memoria del NES e ne aggiorna la somma
void nesScrivi(uint8_t comando, uint16_t indirizzo, const uint8_t *dati, int n, uint16_t &somma) {
  nesInizio(comando);
  SPI.transfer(indirizzo >> 8);
  SPI.transfer(indirizzo & 0xFF);
  for (int i = 0; i < n; i++) {
    SPI.transfer(dati[i]);
    somma += dati[i];
  }
  nesFine();
}

// Indirizzi nella SDRAM
const uint32_t SDRAM_PRG = 0x000000;
const uint32_t SDRAM_CHR = 0x200000;
const uint32_t SDRAM_RAM = 0x400000;     // RAM della cartuccia ($6000)

// Opzioni della cartuccia
enum { CART_MMC1 = 1, CART_PRG_SDRAM = 2, CART_CHR_SDRAM = 4, CART_RAM = 8,
       CART_UXROM = 16, CART_CNROM = 32 };

// Dimensioni in banchi (PRG da 16 KB, CHR da 4 KB) e opzioni
void nesCartuccia(uint8_t banchiPrg, uint8_t banchiChr, uint8_t opzioni) {
  nesInizio(0x60);
  SPI.transfer(banchiPrg - 1);
  SPI.transfer(banchiChr - 1);
  SPI.transfer(opzioni);
  nesFine();
}

void sdramInizio(uint8_t comando, uint32_t indirizzo) {
  nesInizio(comando);
  SPI.transfer(indirizzo >> 16);
  SPI.transfer((indirizzo >> 8) & 0xFF);
  SPI.transfer(indirizzo & 0xFF);
}

void sdramScrivi(uint32_t indirizzo, const uint8_t *dati, int n, uint16_t &somma) {
  sdramInizio(0x11, indirizzo);
  for (int i = 0; i < n; i++) {
    SPI.transfer(dati[i]);
    somma += dati[i];
  }
  nesFine();
}

// Rilegge la SDRAM e aggiunge i byte alla somma
void sdramRileggi(uint32_t indirizzo, uint32_t lunghezza, uint16_t &somma) {
  sdramInizio(0x70, indirizzo);
  SPI.transfer(0);
  while (lunghezza-- > 0) somma += SPI.transfer(0);
  nesFine();
}

// ---------------------------------------------------------------- microSD

int confronta(const char *a, const char *b) {
  while (*a && toupper((uint8_t)*a) == toupper((uint8_t)*b)) { a++; b++; }
  return toupper((uint8_t)*a) - toupper((uint8_t)*b);
}

// Inserisce il gioco in ordine alfabetico
void aggiungiGioco(const char *nome, uint16_t indice) {
  if (numGiochi >= MAX_GIOCHI) return;
  int i = numGiochi++;
  while (i > 0 && confronta(giochi[i - 1].nome, nome) > 0) {
    giochi[i] = giochi[i - 1];
    i--;
  }
  strncpy(giochi[i].nome, nome, LUNG_NOME);
  giochi[i].nome[LUNG_NOME] = 0;
  giochi[i].indice = indice;
}

// Legge la cartella voce per voce, per avere anche i nomi lunghi
// (la libreria SD fornisce solo quelli da 8+3 caratteri)
void leggiCartella() {
  static const uint8_t POSIZIONI[13] = { 1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30 };
  static char lungo[261];
  uint8_t v[32];
  uint8_t controllo = 0;      // somma del nome corto dichiarata dal nome lungo
  int attesa = -1;            // prossimo pezzo di nome lungo, 0 = completo

  numGiochi = 0;
  cartella.rewind();
  for (uint16_t indice = 0; cartella.read(v, 32) == 32; indice++) {
    if (v[0] == 0x00) break;                        // fine della cartella
    if (v[0] == 0xE5) { attesa = -1; continue; }    // voce cancellata

    if ((v[11] & 0x3F) == 0x0F) {                   // pezzo di nome lungo
      int n = v[0] & 0x1F;
      if (v[0] & 0x40) {
        memset(lungo, 0, sizeof(lungo));
        controllo = v[13];
        attesa = n;
      }
      if (n < 1 || n > 20 || n != attesa || v[13] != controllo) { attesa = -1; continue; }
      for (int i = 0; i < 13; i++) {
        uint16_t c = v[POSIZIONI[i]] | (v[POSIZIONI[i] + 1] << 8);
        if (c == 0xFFFF) c = 0;
        lungo[(n - 1) * 13 + i] = c < 0x80 ? (char)c : '?';
      }
      attesa = n - 1;
      continue;
    }

    uint8_t s = 0;
    for (int i = 0; i < 11; i++) s = (s << 7) + (s >> 1) + v[i];
    bool usaLungo = attesa == 0 && s == controllo;
    attesa = -1;

    if (v[11] & 0x1A) continue;                     // cartelle, etichetta, nascosti
    if (v[8] != 'N' || v[9] != 'E' || v[10] != 'S') continue;

    char corto[9];
    memcpy(corto, v, 8);
    corto[8] = 0;
    for (int i = 7; i >= 0 && corto[i] == ' '; i--) corto[i] = 0;

    if (usaLungo) {
      char *punto = strrchr(lungo, '.');
      if (punto) *punto = 0;
    }
    aggiungiGioco(usaLungo && lungo[0] ? lungo : corto, indice);
  }
}

// Apre la microSD e legge l'elenco; restituisce il messaggio da mostrare
const char *apriScheda() {
  numGiochi = 0;
  scelto = 0;
  if (cartellaAperta) cartella.close();
  radice.close();
  cartellaAperta = false;

  if (!scheda.init(SPI_HALF_SPEED, PIN_SD_CS)) return "MICROSD NON TROVATA";
  if (!volume.init(&scheda) || !radice.openRoot(&volume)) return "FORMATTA LA MICROSD IN FAT32";
  if (!cartella.open(&radice, CARTELLA, O_READ)) return "MANCA LA CARTELLA NES";
  cartellaAperta = true;
  leggiCartella();
  if (numGiochi == 0) return "NESSUN FILE .NES";
  return NULL;
}

// ---------------------------------------------------------------- menu

const int RIGA_TITOLO = 2;
const int RIGA_LISTA = 5;
const int RIGHE_LISTA = 20;
const int RIGA_AIUTO = 27;

void scriviRiga(int riga, int colonna, const char *testo) {
  uint8_t t[32];
  uint16_t somma = 0;
  memset(t, ' ', 32);
  for (int i = colonna; i < 32 && *testo; i++) {
    uint8_t c = toupper((uint8_t)*testo++);
    t[i] = (c >= 0x20 && c <= 0x5F) ? c : '-';
  }
  nesScrivi(0x10, riga * 32, t, 32, somma);
}

void mostraFreccia() {
  uint16_t somma = 0;
  uint8_t s[4] = { 0xF8, 1, 0, 16 };
  if (numGiochi > 0) s[0] = (RIGA_LISTA + scelto % RIGHE_LISTA) * 8 - 1;
  nesScrivi(0x10, 0x0400, s, 4, somma);
}

void mostraPagina() {
  int primo = scelto - scelto % RIGHE_LISTA;
  for (int i = 0; i < RIGHE_LISTA; i++) {
    scriviRiga(RIGA_LISTA + i, 4, primo + i < numGiochi ? giochi[primo + i].nome : "");
  }
  mostraFreccia();
}

void mostraMessaggio(const char *testo) {
  scriviRiga(RIGA_AIUTO, 2, testo ? testo : "X AVVIA");
}

// Carica nel NES il programma del menu
bool avviaMenu() {
  uint16_t somma = 0, ricevuta;
  nesComando(0x40, 0);
  nesComando(0x30, 0);
  nesCartuccia(2, 2, 0);

  memset(bufferSD, 0, 512);
  for (int i = 0; i < 512; i += 256) nesScrivi(0x20, i, bufferSD, 256, somma);
  for (int c = 0; c < 64; c++) {
    memset(bufferSD, 0, 16);
    memcpy(bufferSD, MENU_FONT + c * 8, 8);
    nesScrivi(0x20, (0x20 + c) * 16, bufferSD, 16, somma);
  }
  nesScrivi(0x20, 16, MENU_FRECCIA, 8, somma);

  memset(bufferSD, ' ', 512);
  nesScrivi(0x10, 0x0000, bufferSD, 512, somma);
  nesScrivi(0x10, 0x0200, bufferSD, 512, somma);
  memset(bufferSD, 0xF8, 256);
  nesScrivi(0x10, 0x0400, bufferSD, 256, somma);
  nesScrivi(0x10, 0x4000, MENU_CODICE, sizeof(MENU_CODICE), somma);
  nesScrivi(0x10, 0x7FFA, MENU_VETTORI, sizeof(MENU_VETTORI), somma);

  if (!nesSomma(ricevuta) || ricevuta != somma) return false;
  nesComando(0x30, 3);

  scriviRiga(RIGA_TITOLO, 2, "VIDOR NES");
  nelMenu = true;
  attendiRilascio = true;
  return true;
}

void apriMenu(bool rileggiScheda) {
  if (!avviaMenu()) {
    errore = 5;
    return;
  }
  errore = 0;
  const char *messaggio = NULL;
  if (rileggiScheda) messaggio = apriScheda();
  mostraPagina();
  mostraMessaggio(messaggio);
}

// ---------------------------------------------------------------- gioco

// Copia "lunghezza" byte dal file alla memoria del NES
bool copia(SdFile &file, uint8_t comando, uint16_t indirizzo, uint32_t lunghezza, uint16_t &somma) {
  while (lunghezza > 0) {
    int n = lunghezza < sizeof(bufferSD) ? lunghezza : sizeof(bufferSD);
    if (file.read(bufferSD, n) != n) return false;
    nesScrivi(comando, indirizzo, bufferSD, n, somma);
    indirizzo += n;
    lunghezza -= n;
  }
  return true;
}

bool copiaSdram(SdFile &file, uint32_t indirizzo, uint32_t lunghezza, uint16_t &somma) {
  while (lunghezza > 0) {
    int n = lunghezza < sizeof(bufferSD) ? lunghezza : sizeof(bufferSD);
    if (file.read(bufferSD, n) != n) return false;
    sdramScrivi(indirizzo, bufferSD, n, somma);
    indirizzo += n;
    lunghezza -= n;
  }
  return true;
}

bool potenzaDiDue(uint8_t n) {
  return n != 0 && (n & (n - 1)) == 0;
}

// Avvia il gioco scelto; se non e' possibile lo scrive nel menu
void avviaGioco() {
  static char messaggio[32];
  SdFile file;
  uint8_t h[16];

  if (!file.open(&cartella, giochi[scelto].indice, O_READ) || file.read(h, 16) != 16) {
    file.close();
    apriMenu(true);
    mostraMessaggio("LETTURA NON RIUSCITA");
    return;
  }
  if (h[0] != 'N' || h[1] != 'E' || h[2] != 'S' || h[3] != 0x1A) {
    file.close();
    mostraMessaggio("NON E' UN FILE NES VALIDO");
    return;
  }

  // Alcuni file vecchi hanno testo nell'ultima parte dell'intestazione:
  // in quel caso il byte 7 non e' affidabile
  uint8_t mapper = h[6] >> 4;
  if (h[12] == 0 && h[13] == 0 && h[14] == 0 && h[15] == 0) mapper |= h[7] & 0xF0;

  uint8_t prg = h[4];    // blocchi da 16 KB
  uint8_t chr = h[5];    // blocchi da 8 KB, 0 = CHR-RAM
  uint32_t inizio = 16 + ((h[6] & 4) ? 512 : 0);

  if (mapper > 3) {
    file.close();
    snprintf(messaggio, sizeof(messaggio), "MAPPER %d NON SUPPORTATO", mapper);
    mostraMessaggio(messaggio);
    return;
  }
  bool misureOk;
  if (mapper == 0) misureOk = prg >= 1 && prg <= 2 && chr <= 1;
  else             misureOk = potenzaDiDue(prg) && prg <= 32 && (chr == 0 || (potenzaDiDue(chr) && chr <= 16));
  if (mapper == 3) misureOk = misureOk && prg <= 2 && chr >= 1;
  if (!misureOk || (h[6] & 8) ||
      file.fileSize() < inizio + prg * 16384UL + chr * 8192UL) {
    file.close();
    mostraMessaggio("FILE NON SUPPORTATO");
    return;
  }

  nesComando(0x40, 0);
  nesComando(0x30, 0);   // ferma il NES

  uint16_t somma = 0, ricevuta;
  bool sdramOk = true;
  bool ok = file.seekSet(inizio);

  // Mapper 1 e 2: programma nella SDRAM. Grafica oltre 8 KB: nella SDRAM
  uint32_t lungPrg = (mapper == 1 || mapper == 2) ? prg * 16384UL : 0;
  uint32_t lungChr = chr > 1 ? chr * 8192UL : 0;
  uint16_t sommaSdram = 0;
  uint8_t opzioni = 0;
  if (mapper == 1) opzioni = CART_MMC1 | CART_RAM;
  if (mapper == 2) opzioni = CART_UXROM;
  if (mapper == 3) opzioni = CART_CNROM;
  if (lungPrg) opzioni |= CART_PRG_SDRAM;
  if (lungChr) opzioni |= CART_CHR_SDRAM;
  nesCartuccia(lungPrg ? prg : 2, chr ? chr * 2 : 2, opzioni);

  if (lungPrg) {
    ok = ok && copiaSdram(file, SDRAM_PRG, lungPrg, sommaSdram);
  } else if (prg == 1) { // 16 KB: visibili due volte
    ok = ok && copia(file, 0x10, 0x0000, 16384, somma);
    ok = ok && file.seekSet(inizio);
    ok = ok && copia(file, 0x10, 0x4000, 16384, somma);
  } else {
    ok = ok && copia(file, 0x10, 0x0000, 32768, somma);
  }

  if (lungChr) {
    ok = ok && copiaSdram(file, SDRAM_CHR, lungChr, sommaSdram);
  } else if (chr == 1) {
    ok = ok && copia(file, 0x20, 0x0000, 8192, somma);
  } else {
    memset(bufferSD, 0, sizeof(bufferSD));
    for (int i = 0; i < 8192; i += 512) nesScrivi(0x20, i, bufferSD, 512, somma);
  }
  file.close();

  if (ok && (lungPrg || lungChr)) {
    uint16_t riletta = 0;
    if (lungPrg) sdramRileggi(SDRAM_PRG, lungPrg, riletta);
    if (lungChr) sdramRileggi(SDRAM_CHR, lungChr, riletta);
    sdramOk = riletta == sommaSdram;
  }
  somma += sommaSdram;

  if (mapper == 1) {     // RAM della cartuccia vuota
    memset(bufferSD, 0, sizeof(bufferSD));
    for (int i = 0; i < 8192; i += 512) sdramScrivi(SDRAM_RAM + i, bufferSD, 512, somma);
  }

  if (!ok || !sdramOk || !nesSomma(ricevuta) || ricevuta != somma) {
    apriMenu(true);
    if (!errore) mostraMessaggio(sdramOk ? "COPIA NON RIUSCITA" : "ERRORE DELLA SDRAM");
    return;
  }

  uint8_t controllo = 1;              // avvia
  if (h[6] & 1) controllo |= 2;       // mirroring verticale
  if (chr == 0) controllo |= 4;       // CHR-RAM
  nesComando(0x30, controllo);
  nelMenu = false;
  attendiRilascio = true;
}

// ---------------------------------------------------------------- controller

uint8_t leggiPS4() {
  uint8_t s = 0;

  if (PS4.getButtonPress(CROSS))   s |= 1 << NES_A;
  if (PS4.getButtonPress(SQUARE))  s |= 1 << NES_B;
  if (PS4.getButtonPress(R1))      s |= 1 << NES_B;      // comodo per correre e saltare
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

// Tasti nel menu, con ripetizione se si tiene premuta la croce
void gestisciMenu(uint8_t s) {
  static uint8_t prima = 0;
  static unsigned long prossimo = 0;
  const uint8_t CROCE = (1 << NES_UP) | (1 << NES_DOWN) | (1 << NES_LEFT) | (1 << NES_RIGHT);

  uint8_t nuovi = s & ~prima;
  prima = s;
  if (nuovi & CROCE) {
    prossimo = millis() + 400;
  } else if ((s & CROCE) && (long)(millis() - prossimo) >= 0) {
    nuovi |= s & CROCE;
    prossimo = millis() + 100;
  }

  if (nuovi & ((1 << NES_A) | (1 << NES_START))) {
    if (numGiochi > 0) avviaGioco();
    else apriMenu(true);              // riprova a leggere la microSD
    return;
  }
  if (numGiochi == 0 || !(nuovi & CROCE)) return;

  int pagina = scelto / RIGHE_LISTA;
  if (nuovi & (1 << NES_UP))    scelto = scelto > 0 ? scelto - 1 : numGiochi - 1;
  if (nuovi & (1 << NES_DOWN))  scelto = scelto < numGiochi - 1 ? scelto + 1 : 0;
  if (nuovi & (1 << NES_LEFT))  scelto = max(scelto - RIGHE_LISTA, 0);
  if (nuovi & (1 << NES_RIGHT)) scelto = min(scelto + RIGHE_LISTA, numGiochi - 1);

  if (scelto / RIGHE_LISTA != pagina) mostraPagina();
  else mostraFreccia();
  mostraMessaggio(NULL);
}

// ---------------------------------------------------------------- avvio

void setup() {
  // Tutti i dispositivi SPI disattivati prima di accendere il bus
  digitalWrite(PIN_SD_CS, HIGH);
  pinMode(PIN_SD_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);
  pinMode(PIN_FLASH_CS, OUTPUT);

  pinMode(LED_BUILTIN, OUTPUT);
  avviaFpga();   // se fallisce, il controllo in avviaMenu() da' errore 5

  digitalWrite(PIN_NES_CS, HIGH);
  pinMode(PIN_NES_CS, OUTPUT);
  SPI.begin();
  delay(100);

  apriMenu(true);

  if (usbHost.Init() == -1 && errore == 0) errore = 6;
}

void loop() {
  usbHost.Task();

  bool connesso = PS4.connected();
  if (connesso != eraConnesso) {
    eraConnesso = connesso;
    if (connesso) PS4.setLed(Green);
  }

  if (millis() - ultimoInvio >= 4) {
    ultimoInvio = millis();

    // Se il controller viene scollegato, tutti i pulsanti sono rilasciati
    uint8_t s = connesso ? leggiPS4() : 0;
    if (attendiRilascio) {
      if (s == 0) attendiRilascio = false;
      s = 0;
    }

    if (nelMenu) {
      if (errore != 5) gestisciMenu(s);
    } else {
      nesComando(0x40, s);

      const uint8_t USCITA = (1 << NES_SELECT) | (1 << NES_START);
      if ((s & USCITA) != USCITA) inizioUscita = millis();
      else if (millis() - inizioUscita >= 1000) apriMenu(false);
    }
  }

  aggiornaLed(connesso);
}
