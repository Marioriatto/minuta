/*
  Colchón Minuta — PRUEBA Y CALIBRACIÓN DE LA BALANZA (HX711 + 4 celdas).
  No usa el puente de Python: todo se hace desde el Monitor Serie del IDE
  (115200 baudios, "Nueva línea" al final de cada envío).

  Conexiones (las mismas que colchon_uno.ino v0.3.0):
    HX711  DT -> D2,  SCK -> A1,  VCC -> 5V,  GND -> GND
    Celdas al HX711: ver docs/hardware_protocolo.md y el diagrama 2 de la
    página de compras (los 4 "centros" a E+, E-, A-, A+).

  Librería: "HX711" de Bogdan Necula.

  Pasos:
    1. Sube este sketch con el colchón (la tabla de arriba) VACÍO y abre el Monitor Serie.
    2. Escribe  t  para poner en cero.
    3. Pon un peso conocido (por ejemplo una botella de 2 L llena = 2000 g)
       y escribe  c 2000  (los gramos del peso).
    4. Comprueba que marca bien quitando y poniendo el peso.
    5. Escribe  g  para guardar el factor en la EEPROM. colchon_uno.ino lo
       lee al arrancar, así que no hay que volver a calibrar con Python.

  Comandos:  t = tara (cero) · c <gramos> = calibrar · g = guardar
             r = valor crudo · i = ver el factor actual
*/
#include <EEPROM.h>
#include <HX711.h>

const uint8_t PIN_HX_DT = 2, PIN_HX_SCK = A1;
const unsigned long PRINT_EVERY_MS = 500;

// Mismo formato que colchon_uno.ino: [0] marca, [1..4] factor (float).
const int EE_MAGIC_ADDR = 0, EE_SCALE_ADDR = 1;
const uint8_t EE_MAGIC = 0xA7;

HX711 scale;
float factor = 1.0f;
char lineBuf[24];
uint8_t lineLen = 0;
unsigned long lastPrint = 0;
bool hxOk = false;

float loadFactor() {
  if (EEPROM.read(EE_MAGIC_ADDR) != EE_MAGIC) return 1.0f;
  float f;
  EEPROM.get(EE_SCALE_ADDR, f);
  return (isnan(f) || f == 0.0f) ? 1.0f : f;
}

void saveFactor(float f) {
  EEPROM.update(EE_MAGIC_ADDR, EE_MAGIC);
  EEPROM.put(EE_SCALE_ADDR, f);
}

void help() {
  Serial.println(F("Comandos: t = tara | c <gramos> = calibrar | g = guardar | r = crudo | i = factor"));
}

void handle(char *line) {
  char cmd = line[0];
  char *arg = line + 1;
  while (*arg == ' ') arg++;

  if (cmd == 't') {
    scale.tare(15);
    Serial.println(F("Listo: cero puesto (con el colchon vacio)."));
  } else if (cmd == 'c') {
    float grams = atof(arg);
    if (grams <= 0) {
      Serial.println(F("Escribe los gramos del peso conocido, por ejemplo: c 2000"));
      return;
    }
    float raw = scale.get_value(20);  // promedio de 20 lecturas, ya sin el cero
    if (fabs(raw) < 100) {
      Serial.println(F("La lectura casi no cambio: revisa que el peso este encima y las conexiones de las celdas."));
      return;
    }
    factor = raw / (grams / 1000.0f);  // unidades crudas por kg
    scale.set_scale(factor);
    Serial.print(F("Factor calculado: "));
    Serial.println(factor, 4);
    if (factor < 0) {
      Serial.println(F("Ojo: el factor es negativo. Funciona igual, pero si prefieres, intercambia A+ y A- en el HX711."));
    }
    Serial.println(F("Si las lecturas se ven bien, escribe g para guardarlo."));
  } else if (cmd == 'g') {
    saveFactor(factor);
    Serial.println(F("Factor guardado en la EEPROM. colchon_uno.ino lo usara al arrancar."));
  } else if (cmd == 'r') {
    Serial.print(F("Crudo (sin el cero): "));
    Serial.println(scale.get_value(10), 1);
  } else if (cmd == 'i') {
    Serial.print(F("Factor actual: "));
    Serial.println(factor, 4);
  } else {
    help();
  }
}

void setup() {
  Serial.begin(115200);
  Serial.println(F("== Prueba de la balanza (HX711) =="));
  scale.begin(PIN_HX_DT, PIN_HX_SCK);
  hxOk = scale.wait_ready_timeout(1000);
  if (!hxOk) {
    Serial.println(F("ERROR: el HX711 no responde. Revisa DT en D2, SCK en A1, VCC en 5V y GND."));
    return;
  }
  factor = loadFactor();
  scale.set_scale(factor);
  scale.tare(15);
  Serial.print(F("HX711 listo. Factor de la EEPROM: "));
  Serial.println(factor, 4);
  if (factor == 1.0f) Serial.println(F("(sin calibrar: las lecturas en kg no tendran sentido hasta calibrar)"));
  help();
}

void loop() {
  if (!hxOk) return;

  while (Serial.available()) {
    char ch = Serial.read();
    if (ch == '\r') continue;
    if (ch == '\n') {
      lineBuf[lineLen] = '\0';
      if (lineLen > 0) handle(lineBuf);
      lineLen = 0;
    } else if (lineLen < sizeof(lineBuf) - 1) {
      lineBuf[lineLen++] = ch;
    }
  }

  if (millis() - lastPrint >= PRINT_EVERY_MS && scale.wait_ready_timeout(300)) {
    lastPrint = millis();
    Serial.print(F("Peso: "));
    Serial.print(scale.get_units(5), 3);
    Serial.println(F(" kg"));
  }
}
