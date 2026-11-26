/*
  Colchón Minuta — PRUEBA DEL SERVO DEL BIBERÓN (MG996R).
  Desde el Monitor Serie (115200 baudios, "Nueva línea").

  Conexiones (las mismas que colchon_uno.ino v0.3.0):
    Servo naranja (señal) -> D12
    Servo rojo   -> +5V de la FUENTE APARTE (5 V / 2 A), NUNCA al 5V del Arduino
    Servo marrón -> GND de esa fuente, UNIDO también al GND del Arduino
    Capacitor 470-1000 µF entre +5V y GND de la fuente (pata larga al +)

  Librería: "Servo" (Administrar bibliotecas).

  Comandos:
    <número 0-180>   mueve el servo a ese ángulo (por ejemplo: 45)
    p                prueba de alimentación: inclina 90°, espera 5 s y vuelve a 0°
    p <grados> <s>   igual, con otro ángulo y duración (por ejemplo: p 120 3)

  Si el Arduino se reinicia cuando el servo arranca, el servo está tomando la
  corriente del Arduino o falta el capacitor / la tierra común.
  Prueba primero SIN biberón y luego con el biberón vacío.
*/
#include <Servo.h>

const uint8_t PIN_SERVO = 12;
const uint8_t REST_ANGLE = 0;
const uint8_t STEP_DELAY_MS = 8;  // movimiento suave: ~1,5 s de 0° a 180°

Servo servo;
uint8_t current = REST_ANGLE;
char lineBuf[24];
uint8_t lineLen = 0;

// Mueve de a 1° para no dar un tirón (el biberón no se derrama de golpe).
void moveTo(uint8_t target) {
  while (current != target) {
    current += (target > current) ? 1 : -1;
    servo.write(current);
    delay(STEP_DELAY_MS);
  }
}

void help() {
  Serial.println(F("Comandos: <0-180> = ir a ese angulo | p = prueba 90 grados 5 s | p <grados> <s>"));
}

void handle(char *line) {
  if (line[0] == 'p') {
    int angle = 90, secs = 5;
    sscanf(line + 1, "%d %d", &angle, &secs);
    angle = constrain(angle, 0, 180);
    secs = constrain(secs, 1, 30);
    Serial.print(F("Inclinando a "));
    Serial.print(angle);
    Serial.print(F(" grados durante "));
    Serial.print(secs);
    Serial.println(F(" s..."));
    moveTo(angle);
    delay((unsigned long)secs * 1000UL);
    moveTo(REST_ANGLE);
    Serial.println(F("Listo: de vuelta en reposo (0 grados)."));
  } else if (line[0] >= '0' && line[0] <= '9') {
    int angle = constrain(atoi(line), 0, 180);
    moveTo(angle);
    Serial.print(F("Angulo: "));
    Serial.println(angle);
  } else {
    help();
  }
}

void setup() {
  Serial.begin(115200);
  servo.attach(PIN_SERVO);
  servo.write(REST_ANGLE);
  Serial.println(F("== Prueba del servo (D12) =="));
  Serial.println(F("Servo en reposo (0 grados)."));
  help();
}

void loop() {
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
}
