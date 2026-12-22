// NES su MKR Vidor 4000 con controller PS4 via USB (adattatore OTG a Y).
// app.h, signature.h, defines.h, jtag.c e jtag.h vengono dal workflow.

#include <PS4USB.h>
#include <wiring_private.h>
#include "jtag.h"
#include "defines.h"

USBHost usbHost;
PS4USB PS4(&usbHost);

// Pin letti dalla FPGA, nell'ordine dei pulsanti NES (HIGH = premuto)
enum { NES_A, NES_B, NES_SELECT, NES_START, NES_UP, NES_DOWN, NES_LEFT, NES_RIGHT };
const int PIN_NES[8] = { 0, 1, 2, 3, 4, 5, 6, 17 };

bool usbPronto = false;
bool eraConnesso = false;

void scriviPulsanti(uint8_t stato) {
  for (int i = 0; i < 8; i++) {
    digitalWrite(PIN_NES[i], (stato >> i) & 1 ? HIGH : LOW);
  }
}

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

void setup() {
  for (int i = 0; i < 8; i++) {
    digitalWrite(PIN_NES[i], LOW);
    pinMode(PIN_NES[i], OUTPUT);
  }

  setup_fpga();   // avvia il bitstream del NES

  usbPronto = usbHost.Init() != -1;
}

void loop() {
  if (!usbPronto) {   // LED veloce: USB host non avviato
    digitalWrite(LED_BUILTIN, (millis() / 100) % 2);
    return;
  }

  usbHost.Task();

  bool connesso = PS4.connected();
  if (connesso != eraConnesso) {
    eraConnesso = connesso;
    if (connesso) PS4.setLed(Green);
  }

  // Se il controller viene scollegato, tutti i pulsanti sono rilasciati
  scriviPulsanti(connesso ? leggiPS4() : 0);

  // LED: fisso = controller collegato, lento = in attesa
  digitalWrite(LED_BUILTIN, connesso || (millis() / 1000) % 2);
}
