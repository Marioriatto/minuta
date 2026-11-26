/*
  Colchón Minuta — PRUEBA DE CONEXIONES DE LA CUNA con los pines NUEVOS (v0.3.0).
  Úsalo después de recablear: revisa LED, botones, buzzer y DHT22 sin el puente.
  Monitor Serie a 115200 baudios.

  Conexiones (colchon_uno.ino v0.3.0):
    LED x4  D3, D5, D6, D11 -> 220 ohm -> LED (pata larga) ; pata corta -> GND
    Buzzer  D8 -> (+) buzzer activo (-) -> GND
    Botón 1 D4 <-> GND   Botón 2 A0 <-> GND   (INPUT_PULLUP)
    DHT22   DATA -> D7, VCC -> 5V, GND (10 kΩ entre DATA y 5V si es el sensor suelto)

  Librería: "DHT sensor library" de Adafruit (+ Adafruit Unified Sensor).

  Qué debe pasar:
    - Al arrancar: un pitido corto y los 4 LED se encienden uno por uno, en el
      orden del patrón giratorio (D3 -> D5 -> D6 -> D11). Si uno no prende,
      revisa ese pin, su resistencia y la polaridad del LED.
    - Luego los LED "respiran" (brillo que sube y baja): prueba el PWM.
    - Botón 1 o 2: el Monitor Serie dice cuál y suena un pitido.
    - Cada 2 s: temperatura y humedad del DHT22.
*/
#include <DHT.h>

const uint8_t PIN_LEDS[4] = {3, 5, 6, 11};
const char *LED_NAMES[4] = {"D3", "D5", "D6", "D11"};
const uint8_t PIN_BUZZER = 8;
const uint8_t PIN_BTN[2] = {4, A0};
const char *BTN_NAMES[2] = {"Boton 1 (D4)", "Boton 2 (A0)"};
const uint8_t PIN_DHT = 7;
const unsigned long DEBOUNCE_MS = 40;

DHT dht(PIN_DHT, DHT22);
bool btnState[2] = {false, false};
unsigned long btnChanged[2] = {0, 0};
unsigned long lastDht = 0, buzzUntil = 0;

void beep(unsigned int ms) {
  digitalWrite(PIN_BUZZER, HIGH);
  buzzUntil = millis() + ms;
}

void setup() {
  Serial.begin(115200);
  Serial.println(F("== Prueba de conexiones (pines v0.3.0) =="));
  pinMode(PIN_BUZZER, OUTPUT);
  for (uint8_t i = 0; i < 2; i++) pinMode(PIN_BTN[i], INPUT_PULLUP);
  for (uint8_t i = 0; i < 4; i++) {
    pinMode(PIN_LEDS[i], OUTPUT);
    analogWrite(PIN_LEDS[i], 0);
  }
  dht.begin();

  digitalWrite(PIN_BUZZER, HIGH);
  delay(150);
  digitalWrite(PIN_BUZZER, LOW);
  Serial.println(F("Buzzer: deberias haber oido un pitido."));

  for (uint8_t i = 0; i < 4; i++) {
    Serial.print(F("LED en "));
    Serial.println(LED_NAMES[i]);
    analogWrite(PIN_LEDS[i], 255);
    delay(600);
    analogWrite(PIN_LEDS[i], 0);
  }
  Serial.println(F("Ahora los LED respiran. Pulsa los botones para probarlos."));
}

void loop() {
  // LED "respirando": prueba que el PWM (brillo) funciona en los 4 pines.
  uint8_t level = (uint8_t)(127.5 + 127.5 * sin(millis() / 600.0));
  for (uint8_t i = 0; i < 4; i++) analogWrite(PIN_LEDS[i], level);

  for (uint8_t i = 0; i < 2; i++) {
    bool pressed = digitalRead(PIN_BTN[i]) == LOW;
    if (pressed != btnState[i] && millis() - btnChanged[i] > DEBOUNCE_MS) {
      btnChanged[i] = millis();
      btnState[i] = pressed;
      if (pressed) {
        Serial.print(BTN_NAMES[i]);
        Serial.println(F(": pulsado"));
        beep(80);
      }
    }
  }

  if (buzzUntil && (long)(millis() - buzzUntil) >= 0) {
    digitalWrite(PIN_BUZZER, LOW);
    buzzUntil = 0;
  }

  if (millis() - lastDht >= 2000) {
    lastDht = millis();
    float h = dht.readHumidity(), t = dht.readTemperature();
    if (isnan(t) || isnan(h)) {
      Serial.println(F("DHT22: sin lectura (revisa DATA en D7, 5V, GND y la resistencia de 10 kOhm)"));
    } else {
      Serial.print(F("DHT22: "));
      Serial.print(t, 1);
      Serial.print(F(" C, "));
      Serial.print(h, 1);
      Serial.println(F(" %"));
    }
  }
}
