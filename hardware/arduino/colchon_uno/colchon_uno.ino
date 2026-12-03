/*
  Colchón Minuta — prototipo con Arduino UNO (USB hacia la PC).
  Colchón (peso, HX711), cuna (temperatura y humedad: DHT22 o AHT20), luces
  (4 LED con brillo), buzzer, dos botones, alimentación (servo que inclina el
  biberón, RF-25) y juguete (3 botones con luz, RF-27/RF-28). No habla con
  Internet: el puente de Python (hardware/bridge) lee este puerto serie.
  Protocolo: docs/hardware_protocolo.md

  Librerías (Administrar bibliotecas): "HX711" de Bogdan Necula, "Servo"
  (viene con el IDE) y, según el sensor elegido abajo:
    DHT22 -> "DHT sensor library" de Adafruit (+ Adafruit Unified Sensor)
    AHT20 -> "Adafruit AHTX0" (+ Adafruit BusIO)

  Conexiones (v0.3.0: pines cambiados para el servo; ver docs/hardware_bom.md):
    HX711   DT -> D2, SCK -> A1, VCC -> 5V, GND -> GND
    DHT22   DATA -> D7, VCC -> 5V, GND  (10 kΩ entre DATA y 5V si es el sensor suelto)
    AHT20   SDA -> A4, SCL -> A5, VCC -> 5V (o 3,3V según tu módulo), GND
    LED x4  D3, D5, D6, D11 -> 220 ohm -> LED -> GND   (PWM: brillo + patrón giratorio)
    Buzzer  D8 -> buzzer ACTIVO -> GND
    Botón 1 D4 y GND (INPUT_PULLUP);  Botón 2 A0 y GND
    Servo   señal (naranja) -> D12; rojo -> +5V de una FUENTE APARTE (2 A);
            marrón -> GND de esa fuente UNIDO al GND del Arduino.
            Capacitor de 470-1000 µF entre +5V y GND de la fuente del servo.
  La librería Servo usa el Timer1 y anula el PWM de D9/D10: por eso los LED ya
  no van ahí. Si el buzzer toma más de 20 mA, usa un 2N2222 + 1 kΩ.
    Juguete (v0.4.0, solo con DHT22: el AHT20 ocupa A4):
      LED J1/J2/J3  D9, D10, D13 -> 220 ohm -> LED -> GND  (solo encendido/apagado)
      Botón J1/J2/J3 A2, A3, A4 y GND (INPUT_PULLUP)
*/
// Sensor de ambiente: 1 = DHT22 (en D7), 0 = AHT20 (I2C).
#ifndef USE_DHT22
#define USE_DHT22 1
#endif
// Juguete: necesita A4, que el AHT20 usa como SDA. Con AHT20 queda apagado.
#define USE_TOY USE_DHT22

#include <EEPROM.h>
#include <HX711.h>
#include <Servo.h>
#if USE_DHT22
#include <DHT.h>
#else
#include <Wire.h>
#include <Adafruit_AHTX0.h>
#endif

const char FW_VERSION[] = "0.4.0";  // 0.4.0: juguete (3 botones con luz)
const long BAUD = 115200;

const uint8_t PIN_HX_DT = 2, PIN_HX_SCK = A1;
const uint8_t PIN_LEDS[4] = {3, 5, 6, 11};  // PWM de Timer0/Timer2 (no D9/D10)
const uint8_t PIN_BUZZER = 8;
const uint8_t PIN_BTN[2] = {4, A0};
const uint8_t PIN_DHT = 7;
const uint8_t PIN_SERVO = 12;

const unsigned long SAMPLE_EVERY_MS = 2000;
const unsigned long DEBOUNCE_MS = 40;
const unsigned int BUZZ_MAX_MS = 5000;

// Servo del biberón (RF-25): reposo en 0°, inclina hasta SERVO_MAX_ANGLE.
const uint8_t SERVO_REST_ANGLE = 0;
const uint8_t SERVO_MAX_ANGLE = 180;
const uint8_t SERVO_MAX_SECONDS = 30;

// EEPROM: [0] marca, [1..4] factor de escala (float).
const int EE_MAGIC_ADDR = 0, EE_SCALE_ADDR = 1;
const uint8_t EE_MAGIC = 0xA7;

HX711 scale;
#if USE_DHT22
DHT dht(PIN_DHT, DHT22);
uint8_t dhtFailures = 0;  // lecturas fallidas seguidas (para avisar una vez)
#else
Adafruit_AHTX0 aht;
bool ahtOk = false;
#endif
bool hxOk = false;  // false si el HX711 no responde (p. ej. placa sin balanza)
// Promedio móvil de las últimas HX_AVG lecturas crudas. Se toma una muestra
// solo cuando el HX711 tiene un dato listo (10 por segundo), así leer el peso
// ya no bloquea el loop ni pausa el patrón de luces.
const uint8_t HX_AVG = 5;
long hxRaw[HX_AVG];
uint8_t hxCount = 0, hxNext = 0;
Servo feeder;
unsigned long servoReturnAt = 0;  // 0 = el biberón está en reposo

char lineBuf[48];
uint8_t lineLen = 0;
unsigned long lastSample = 0;
unsigned long buzzUntil = 0;
bool lightsOn = false;
uint8_t lightBrightness = 0;   // 0-100
uint8_t lightSpeed = 50;       // 0-100
uint8_t lightStep = 0;
unsigned long lastLightStep = 0;
bool btnState[2] = {false, false};
unsigned long btnChanged[2] = {0, 0};

#if USE_TOY
// Juguete (RF-27, RF-28): se enciende un LED al azar y el bebé presiona su
// botón. Acierto = otro LED; botón equivocado = fallo. Si nadie presiona en
// TOY_LIGHT_MS, la luz salta a otro botón (no cuenta como fallo).
const uint8_t PIN_TOY_LED[3] = {9, 10, 13};  // digitales: D9/D10 sin PWM por el servo
const uint8_t PIN_TOY_BTN[3] = {A2, A3, A4};
const unsigned long TOY_MAX_SECONDS = 1800;
const unsigned long TOY_LIGHT_MS = 3000;
bool toyActive = false;
unsigned long toyEndsAt = 0, toyLitAt = 0;
uint8_t toyLit = 0;
unsigned int toyHits = 0, toyMisses = 0;
bool toyBtnState[3] = {false, false, false};
unsigned long toyBtnChanged[3] = {0, 0, 0};
#endif

void saveScale(float f) {
  EEPROM.update(EE_MAGIC_ADDR, EE_MAGIC);
  EEPROM.put(EE_SCALE_ADDR, f);
}

float loadScale() {
  if (EEPROM.read(EE_MAGIC_ADDR) != EE_MAGIC) return 1.0f;
  float f;
  EEPROM.get(EE_SCALE_ADDR, f);
  if (isnan(f) || f == 0.0f) return 1.0f;
  return f;
}

// Patron giratorio (RF-20, RF-21): un LED al brillo elegido y el anterior atenuado.
void drawLights() {
  uint8_t level = map(lightBrightness, 0, 100, 0, 255);
  for (uint8_t i = 0; i < 4; i++) {
    uint8_t v = 0;
    if (lightsOn) {
      if (i == lightStep) v = level;
      else if (i == (lightStep + 3) % 4) v = level / 4;
    }
    analogWrite(PIN_LEDS[i], v);
  }
}

void updateLights() {
  if (!lightsOn) return;
  // velocidad 0 -> 1000 ms por paso; 100 -> 80 ms por paso
  unsigned long interval = map(lightSpeed, 0, 100, 1000, 80);
  if (millis() - lastLightStep >= interval) {
    lastLightStep = millis();
    lightStep = (lightStep + 1) % 4;
    drawLights();
  }
}

#if USE_TOY
void toyShow() {
  for (uint8_t i = 0; i < 3; i++)
    digitalWrite(PIN_TOY_LED[i], toyActive && i == toyLit ? HIGH : LOW);
}

// Enciende otro botón (nunca el mismo dos veces seguidas).
void toyNext() {
  toyLit = (toyLit + 1 + random(2)) % 3;
  toyLitAt = millis();
  toyShow();
}

// Fin del juego (por tiempo, por TOY,0 o al empezar otro): G,<aciertos>,<fallos>
void toyStop() {
  if (!toyActive) return;
  toyActive = false;
  toyShow();
  Serial.print(F("G,"));
  Serial.print(toyHits);
  Serial.print(',');
  Serial.println(toyMisses);
}

void toyStart(unsigned long secs) {
  toyStop();
  if (secs == 0) return;
  toyHits = toyMisses = 0;
  toyActive = true;
  toyEndsAt = millis() + min(secs, TOY_MAX_SECONDS) * 1000UL;
  toyNext();
}

void toyUpdate() {
  if (!toyActive) return;
  if ((long)(millis() - toyEndsAt) >= 0) {
    toyStop();
    return;
  }
  if (millis() - toyLitAt >= TOY_LIGHT_MS) toyNext();
  for (uint8_t i = 0; i < 3; i++) {
    bool pressed = digitalRead(PIN_TOY_BTN[i]) == LOW;
    if (pressed == toyBtnState[i] || millis() - toyBtnChanged[i] <= DEBOUNCE_MS) continue;
    toyBtnChanged[i] = millis();
    toyBtnState[i] = pressed;
    if (!pressed) continue;
    if (i == toyLit) {
      toyHits++;
      if (!buzzUntil) {  // pitido corto de premio, sin pisar una alarma de la cuna
        digitalWrite(PIN_BUZZER, HIGH);
        buzzUntil = millis() + 60;
      }
      toyNext();
    } else {
      toyMisses++;
    }
  }
}
#endif

void sendHello() {
  Serial.print(F("H,"));
  Serial.println(FW_VERSION);
}

// Guarda una lectura cruda si hay una lista. read() no espera: is_ready() ya
// confirmó que el dato está disponible.
void pollScale() {
  if (!hxOk || !scale.is_ready()) return;
  hxRaw[hxNext] = scale.read();
  hxNext = (hxNext + 1) % HX_AVG;
  if (hxCount < HX_AVG) hxCount++;
}

// kg tras calibrar. Se guarda el valor crudo y se convierte al enviar, así una
// tara o calibración nueva se aplica también a las muestras ya guardadas.
float currentWeight() {
  if (hxCount == 0) return NAN;
  long sum = 0;  // 5 × 2^23 cabe en un long; en float se perderían cuentas
  for (uint8_t i = 0; i < hxCount; i++) sum += hxRaw[i];
  return ((float)(sum / hxCount - scale.get_offset())) / scale.get_scale();
}

void sendSample() {
  float weight = currentWeight(), temp = NAN, hum = NAN;
#if USE_DHT22
  hum = dht.readHumidity();
  temp = dht.readTemperature();  // °C; NAN si no responde
  if (isnan(temp) || isnan(hum)) {
    temp = NAN;
    hum = NAN;
    if (dhtFailures < 255 && ++dhtFailures == 3) Serial.println(F("E,dht22_read_failed"));
  } else {
    dhtFailures = 0;
  }
#else
  if (ahtOk) {
    sensors_event_t h, t;
    if (aht.getEvent(&h, &t)) {
      temp = t.temperature;
      hum = h.relative_humidity;
    }
  }
#endif
  Serial.print(F("R,"));
  Serial.print(weight, 3);
  Serial.print(',');
  Serial.print(temp, 2);
  Serial.print(',');
  Serial.println(hum, 2);
}

void handleCommand(char *line) {
  char *arg = strchr(line, ',');
  if (arg) *arg++ = '\0';

  if (!strcmp(line, "LIGHT")) {
    // LIGHT,<encendido 0|1>,<brillo 0-100>,<velocidad 0-100>
    char *b = arg ? strchr(arg, ',') : NULL;
    char *v = b ? strchr(b + 1, ',') : NULL;
    if (!b || !v) {
      Serial.println(F("E,light_invalid"));
    } else {
      *b = '\0';
      *v = '\0';
      lightsOn = atoi(arg) != 0;
      lightBrightness = constrain(atoi(b + 1), 0, 100);
      lightSpeed = constrain(atoi(v + 1), 0, 100);
      drawLights();
      Serial.println(F("K,LIGHT"));
    }
  } else if (!strcmp(line, "BUZ")) {
    unsigned int ms = constrain(arg ? atoi(arg) : 300, 1, BUZZ_MAX_MS);
    digitalWrite(PIN_BUZZER, HIGH);
    buzzUntil = millis() + ms;
    Serial.println(F("K,BUZ"));
  } else if (!strcmp(line, "SERVO")) {
    // SERVO,<ángulo 0-180>,<segundos 1-30>: inclina el biberón, espera y vuelve
    // solo a reposo (sin bloquear el loop).
    char *s = arg ? strchr(arg, ',') : NULL;
    if (!s) {
      Serial.println(F("E,servo_invalid"));
    } else {
      *s = '\0';
      int angle = constrain(atoi(arg), 0, SERVO_MAX_ANGLE);
      unsigned long secs = constrain(atoi(s + 1), 1, SERVO_MAX_SECONDS);
      feeder.write(angle);
      servoReturnAt = millis() + secs * 1000UL;
      Serial.println(F("K,SERVO"));
    }
  } else if (!strcmp(line, "TOY")) {
    // TOY,<segundos 1-1800>: empieza el juego; TOY,0 lo termina.
#if USE_TOY
    toyStart(arg ? strtoul(arg, NULL, 10) : 0);
    Serial.println(F("K,TOY"));
#else
    Serial.println(F("E,toy_disabled"));
#endif
  } else if (!hxOk && (!strcmp(line, "TARE") || !strcmp(line, "RAW") ||
                       !strcmp(line, "CAL"))) {
    // Sin HX711, tare/get_value esperarían para siempre: se responde error.
    Serial.println(F("E,hx711_not_found"));
  } else if (!strcmp(line, "TARE")) {
    scale.tare(10);
    Serial.println(F("K,TARE"));
  } else if (!strcmp(line, "RAW")) {
    // Promedio crudo menos el cero: la PC calcula el factor con un peso conocido.
    Serial.print(F("X,"));
    Serial.println(scale.get_value(10), 1);
  } else if (!strcmp(line, "CAL")) {
    float f = arg ? atof(arg) : 0.0f;
    if (f != 0.0f && !isnan(f)) {
      scale.set_scale(f);
      saveScale(f);
      Serial.println(F("K,CAL"));
    } else {
      Serial.println(F("E,cal_invalid"));
    }
  } else if (!strcmp(line, "PING")) {
    sendHello();
  } else {
    Serial.println(F("E,unknown_command"));
  }
}

void readSerial() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\r') continue;
    if (c == '\n') {
      lineBuf[lineLen] = '\0';
      if (lineLen > 0) handleCommand(lineBuf);
      lineLen = 0;
    } else if (lineLen < sizeof(lineBuf) - 1) {
      lineBuf[lineLen++] = c;
    } else {
      lineLen = 0;  // línea demasiado larga: se descarta
      Serial.println(F("E,line_too_long"));
    }
  }
}

void readButtons() {
  for (uint8_t i = 0; i < 2; i++) {
    bool pressed = digitalRead(PIN_BTN[i]) == LOW;
    if (pressed != btnState[i] && millis() - btnChanged[i] > DEBOUNCE_MS) {
      btnChanged[i] = millis();
      btnState[i] = pressed;
      if (pressed) {
        Serial.print(F("B,"));
        Serial.println(i + 1);
        if (i == 0) {  // el botón 1 silencia el buzzer en el sitio
          digitalWrite(PIN_BUZZER, LOW);
          buzzUntil = 0;
        }
      }
    }
  }
}

void setup() {
  Serial.begin(BAUD);
  for (uint8_t i = 0; i < 4; i++) {
    pinMode(PIN_LEDS[i], OUTPUT);
    analogWrite(PIN_LEDS[i], 0);
  }
  pinMode(PIN_BUZZER, OUTPUT);
  digitalWrite(PIN_BUZZER, LOW);
  for (uint8_t i = 0; i < 2; i++) pinMode(PIN_BTN[i], INPUT_PULLUP);
#if USE_TOY
  for (uint8_t i = 0; i < 3; i++) {
    pinMode(PIN_TOY_LED[i], OUTPUT);
    digitalWrite(PIN_TOY_LED[i], LOW);
    pinMode(PIN_TOY_BTN[i], INPUT_PULLUP);
  }
  randomSeed(analogRead(A5));  // A5 queda al aire con DHT22: ruido como semilla
#endif
  feeder.attach(PIN_SERVO);
  feeder.write(SERVO_REST_ANGLE);

  scale.begin(PIN_HX_DT, PIN_HX_SCK);
  scale.set_scale(loadScale());
  // tare() espera sin límite a que el HX711 responda: sin balanza conectada el
  // Arduino se quedaría colgado aquí. Solo se tara si responde a tiempo.
  hxOk = scale.wait_ready_timeout(1000);
  if (hxOk) scale.tare(10);  // el colchón debe estar vacío al encender

#if USE_DHT22
  dht.begin();
#else
  ahtOk = aht.begin();
#endif
  sendHello();
  if (!hxOk) Serial.println(F("E,hx711_not_found"));
#if !USE_DHT22
  if (!ahtOk) Serial.println(F("E,aht20_not_found"));
#endif
}

void loop() {
  readSerial();
  readButtons();
  pollScale();
  updateLights();
#if USE_TOY
  toyUpdate();
#endif
  if (buzzUntil && (long)(millis() - buzzUntil) >= 0) {
    digitalWrite(PIN_BUZZER, LOW);
    buzzUntil = 0;
  }
  if (servoReturnAt && (long)(millis() - servoReturnAt) >= 0) {
    feeder.write(SERVO_REST_ANGLE);  // fin de la alimentación: biberón a reposo
    servoReturnAt = 0;
  }
  if (millis() - lastSample >= SAMPLE_EVERY_MS) {
    lastSample = millis();
    sendSample();
  }
}
