# CLAUDE.md — Colchón Minuta (arquitectura y traspaso)

> Documento vivo. Última actualización: 2026-11-25. Fuente de verdad funcional: el SRS (PDF). Si algo no está en el SRS, **preguntar** antes de decidir.

## 1. Qué es el proyecto y cómo se trabaja

**Colchón Minuta** es un monitor de bebé IoT: colchón con peso/temperatura/humedad, cuna ambiente, juego de luces y app móvil con notificaciones push.

- Prioridad del proyecto: **entregar avances incrementales para aprender Scrum**. Se prefiere lo simple que funcione sobre lo completo.
- Idioma: español (Costa Rica). Textos de UI en ARB listos para i18n.
- Todo cambio debe trazarse a un **RF / RNF / HU** del SRS.

### Protocolo obligatorio por fase
1. Preguntas de decisión (máx. 3 por ronda, con opción recomendada).
2. Resumen de 5 líneas y esperar "ok".
3. Generar código.
4. Cerrar con: (a) tabla de trazabilidad RF/RNF/HU, (b) qué probar, (c) riesgos/supuestos, (d) pendiente para la siguiente fase.
5. No avanzar sin aprobación.

### Reglas de código
- Capas `presentation / domain / data`; **sin lógica de negocio en widgets**.
- Secretos fuera del repo. Estados explícitos: loading / empty / error / offline.
- Tests por módulo. `test/architecture/layers_test.dart` hace cumplir las capas.

### Restricciones de seguridad (no negociables)
- **No leer ni imprimir** `google_secret.txt` ni `config/*.json` (claves reales).
- **No ejecutar nada contra Supabase** desde Claude Code sin permiso explícito. El proyecto Supabase `minuta` es **producción**: pedir "ok" antes de migraciones, despliegues o escrituras.
- **No tocar** el proyecto Supabase `hackaton-nasa`.
- `hardware/bridge/bridge.toml` contiene tokens: está en `.gitignore`; nunca subirlo ni pegarlo en el chat.
- `google_secret.txt` está ignorado por git (`.gitignore:27`, verificado con `git check-ignore` el 2026-11-20).

## 2. Decisiones de alcance (y por qué)

| Decisión | Por qué |
|---|---|
| **Ignorar el WiFi del SRS** | El prototipo es un Arduino UNO por USB; el usuario lo pidió explícitamente. |
| Hardware mínimo: medir **temperatura, humedad y peso real** | Es lo único exigido para la demo; el resto es simulable. |
| **Puente en Python** entre el COM y la nube | El UNO no tiene red; la PC hace de gateway hacia Supabase. |
| App móvil + Supabase para push | Compensa el software limitado del hardware. |
| Diseño: "con el sistema visual actual" | No hay diseño Figma aportado; reutilizar tema existente. |
| Luces = 4 LED en pines PWM | Permite brillo y patrón giratorio (RF-20/21) con un UNO. |
| Alcance de la entrega de hoy: vincular + luces + cuna | Es lo que cabe en un sprint corto y se puede probar de punta a punta. |
| **Ampliaciones simplificadas** (2026-11-25): colchón = solo balanza; alimentación = **un servo** que inclina el biberón; habitación = **cámara de la PC** | Decisión del usuario: lo mínimo que se pueda demostrar con un UNO y el puente. |
| Alimentación: botón "Iniciar alimentación" → inclina N° durante N s y vuelve | Ángulo/duración de `devices.config` (fábrica 90° / 5 s). Sin horario. |
| Habitación: foto bajo demanda con botón en la app | Sin sensor de puerta; el puente toma la foto con OpenCV. |
| Movimiento solo en el colchón | La detección de movimiento de habitación y juguete no se implementa. |
| **Juguete** (2026-12-02): 3 botones (A2/A3/A4) + 3 LED (D9/D10/D13) en el mismo UNO; juego "presiona el que se enciende" con duración desde la app | Decisión del usuario. LED solo encendido/apagado (sin PWM por el servo), así que **sin RF-29**. Solo con DHT22 (el AHT20 ocupa A4). Habitación se deja como está. |

**Fuera de alcance por ahora:** temperatura y cantidad del biberón (RF-23, RF-24), recordatorios de alimentación (RF-26), sensor de puerta (RF-31), movimiento de habitación (HAB-001), brillo y movimiento del juguete (RF-29, RF-30), voz (RF-19), vaciado de `storage_cleanup`, exportación `.xlsx`.

## 3. Stack

| Capa | Tecnología | Nota |
|---|---|---|
| App | Flutter / Dart | Arquitectura feature-first |
| Estado | Riverpod **2.6.1** | `Notifier`/`AsyncNotifier`; sin `ref.mounted` ni `NotifierProvider.autoDispose`; se usa flag `_disposed` + `ref.onDispose`; `AsyncValue.value` |
| Navegación | go_router **14.8.1** | Rutas anidadas bajo `accessories` |
| Backend | Supabase (Postgres, RLS, Realtime, pg_cron, Edge Functions en Deno) | `supabase_flutter` con `publishableKey` |
| i18n | `gen-l10n` con `lib/l10n/app_es.arb` | ~190 claves; **solo añadir claves**, no renombrar |
| Firmware | Arduino UNO (C++), `colchon_uno.ino` **v0.4.0** | Protocolo serie CSV; DHT22 o AHT20 con `USE_DHT22`; librerías HX711, Servo, DHT/AHTX0 |
| Puente | Python ≥ 3.11 (`tomllib`) | Tests con pytest |
| Errores | `Result<T>` + `AppFailure` (sealed) + `runCatching` | Mapeo en `failure_mapper.dart` |

## 4. Estructura de carpetas

```
colchon_minuta/
├─ CLAUDE.md
├─ docs/
│  ├─ hardware_bom.md            # lista de materiales
│  ├─ hardware_protocolo.md      # protocolo serie + §6 estado del despliegue
│  └─ fase3_ampliaciones.md
├─ hardware/
│  ├─ README.md
│  ├─ arduino/colchon_uno/colchon_uno.ino
│  └─ bridge/                    # puente Python (COM → Supabase)
│     ├─ colchon_bridge/{__main__,api,bridge,calibrate,config,links,logic,protocol}.py
│     ├─ tests/                  # 61 tests
│     ├─ bridge.example.toml     # plantilla (sí va a git)
│     └─ bridge.toml             # real, CON tokens (ignorado por git)
├─ supabase/
│  ├─ functions/device/index.ts  # Edge Function de módulos
│  ├─ config.toml.device-snippet # verify_jwt = false para `device`
│  ├─ migrations/                # 20261119000000_lights_cradle.sql … 20261121000000_revoke_devices_update.sql
│  └─ schema/                    # foto del esquema de producción (referencia, no migración)
├─ lib/
│  ├─ app/router/app_router.dart
│  ├─ core/{errors,router,ui}/   # app_failure, failure_mapper, app_routes, failure_l10n
│  ├─ l10n/app_es.arb
│  └─ features/
│     ├─ devices/{domain,data,presentation,devices_providers.dart}
│     ├─ lights/presentation/lights_page.dart
│     └─ cradle/presentation/cradle_page.dart
└─ test/{architecture,support,features/...}
```

### Reglas de capas (verificadas por test)
- `domain`: sin `flutter`, `riverpod`, `supabase`, ni imports de `data`/`presentation`.
- `presentation`: sin imports de `/data/` ni `supabase`.
- `data`: sin imports de `/presentation/`.
- `<feature>_providers.dart` es el **único** punto de cableado data↔domain.


## 5. Arquitectura de punta a punta

```
Arduino UNO ──USB/COM (CSV, 115200)──► Puente Python ──HTTPS──► Edge Function `device` ──RPC──► Postgres
   ▲                                        ▲   │ poll cada 3 s                                     │
   └── comandos (LIGHT, BUZ, TARE)  ◄───────┘   └───────────────────────────────────────────────────┘
                                                                                Realtime ──► App Flutter
```

**Por qué así:**
- **Protocolo serie CSV, no JSON**: el UNO tiene 2 KB de RAM.
- **Edge Function y no PostgREST directo**: el módulo no es un usuario de Supabase; se autentica con un token propio y la `service_role` nunca sale de la función (`verify_jwt = false`).
- **Un token por módulo lógico** (`mattress`, `cradle`, `lights`): aísla y permite revocar por separado.
- **Poll cada 3 s** en vez de push al dispositivo: el puente está detrás de NAT y es el mecanismo más simple.

### Hardware (pines, `colchon_uno.ino` v0.4.0; los de v0.3.0 más el juguete)
| Elemento | Pin |
|---|---|
| HX711 DT / SCK | D2 / **A1** |
| DHT22 (por defecto) | D7 |
| AHT20 (I2C, con `USE_DHT22 0`) | A4 (SDA) / A5 (SCL) |
| 4 LED PWM (220 Ω) | **D3, D5, D6, D11** |
| Buzzer activo | D8 |
| Botones (INPUT_PULLUP) | D4, **A0** |
| Servo MG996R (alimentación) | **D12**, con fuente de 5 V / 2 A aparte y GND común |
| Juguete: 3 LED (220 Ω, solo on/off) | **D9, D10, D13** |
| Juguete: 3 botones (INPUT_PULLUP) | **A2, A3, A4** (solo con DHT22; `USE_TOY = USE_DHT22`) |

Por qué cambiaron en la v0.3.0: la librería `Servo` usa el Timer1 y anula el PWM de D9/D10 (donde iban dos LED).
Sketches: `colchon_uno.ino` (todo: balanza, DHT22/AHT20, luces, buzzer, servo, juguete; v0.4.0, compilado en las dos variantes de sensor el 2026-12-02: DHT22 40 % flash / 478 B RAM, AHT20 sin juguete 46 % / 712 B) y `cuna_uno.ino` (cuna sin balanza ni servo, DHT22 en D7, pines viejos; ver `docs/hardware_cuna.md`). Ambos compilan para UNO con el `arduino-cli` del IDE (`C:\Program Files\Arduino IDE\resources\app\lib\backend\resources\arduino-cli.exe`); `colchon_uno` v0.3.1 compilado en las dos variantes de sensor el 2026-11-26.
Librerías: HX711 (Bogdan Necula), Servo, DHT sensor library (o Adafruit AHTX0 + BusIO). Calibración del factor de escala en EEPROM.
**Decisión (2026-11-25): un solo UNO** para todo (`colchon_uno.ino`); el puente lee un solo COM.
Sketches de prueba en `hardware/arduino/pruebas/` (pines v0.3.0, Monitor Serie 115200, compilados el 2026-11-25): `prueba_conexiones` (LED, botones, buzzer, DHT22), `prueba_balanza` (lectura + **calibración sin Python**: `t`, `c <gramos>`, `g` guarda en EEPROM con el mismo formato que `colchon_uno`, factor = crudo/kg igual que `calibrate.py`) y `prueba_servo` (`<ángulo>`, `p [grados s]`, movimiento suave de 1° en 1°).
**Peso sin bloquear (v0.3.1):** `pollScale()` toma una lectura cruda solo cuando `scale.is_ready()` y `currentWeight()` envía el promedio de las últimas 5 (se guarda crudo, así tara/calibración nuevas se aplican a todo). Ya no hay pausa del patrón de luces. Siguen bloqueando, pero solo al pedirlos: `TARE` (~1 s) y `RAW`.

### Protocolo serie (resumen; detalle en `docs/hardware_protocolo.md`)
- Arduino → PC: `H,<fw>` (hello), `R,<kg>,<°C>,<%>` (lectura cada 2 s), `B,<n>` (botón), `K,<cmd>` (ack), `E,<código>` (error), `X,<raw>` (calibración), `G,<aciertos>,<fallos>` (fin de juego del juguete; uno por cada `TOY,<s>`).
- PC → Arduino: `LIGHT,<0|1>,<brillo 0-100>,<velocidad 0-100>`, `BUZ,<ms>`, `SERVO,<ángulo 0-180>,<s 1-30>`, `TOY,<s 1-1800>` (`TOY,0` termina), `TARE`, `RAW`, `CAL,<factor>`, `PING`.

### Lógica del puente
- RNF-01: lo urgente (eventos y cruces de umbral) sube al instante; el resto, cada **2 s** si hay algo nuevo; poll cada **3 s**. Las horas (`occurred_at`, `recorded_at`) van con **milisegundos** desde el 2026-12-03, para medir la latencia con `alerts.created_at` / `pushed_at` (consulta en la conversación del 2026-12-02: las 6 alertas que había eran anteriores a la subida urgente; `push_s` 0,41–0,52 s). Lecturas guardadas cada 10 s (`sample_interval_s`). Reintentos y buffer de **2000** lecturas.
- Eventos `presence` / `movement` / `absence`; ausencia y movimiento solo con **periodo de detección abierto**.
- Comandos de nube: `tare` (colchón), `buzz` (cuna), `feed` (alimentación: `params.angle`/`params.seconds` → `SERVO`, y evento `feeding_started`), `snapshot` (habitación: foto con OpenCV, `[camera] index` en `bridge.toml`, sube a `/capture` y confirma con `capture_id`; con `--simulate` usa una imagen fija "SIMULADA"). La app encola `buzz` y `feed` insertando en `commands` (RLS + trigger `commands_enforce_refs` validan dueño); botones "Hacer sonar la cuna" e "Iniciar alimentación". El token `feeder` en `bridge.toml` es opcional.
- Juguete (token `toy`, opcional): comandos `play` (`params.seconds`, 120 por defecto, 1–1800 → `TOY`, evento `toy_game_started`) y `stop` (`TOY,0`). El `G` del Arduino genera `toy_game_ended` (`hits`, `misses`, `played_s`); `reported_state` lleva `playing`, `last_hits`, `last_misses`. Si el `G` no llega en duración + 10 s, se cierra con `interrupted: true`. **No** se usa el `H` para detectar reinicios: también responde a `PING`. `--simulate` también juega (1 acierto cada 4 s).
- Luces: estado efectivo = `config` + `ends_at` comparado con `server_time` (el reloj del servidor manda, no el de la PC).
- Tras un `Hello` (reinicio del Arduino) se reenvía el estado de luces.

## 6. Backend (Supabase)

### Edge Function `device` (`/functions/v1/device/…`)
Auth: `Authorization: Bearer <token de 64 hex>` → `authenticate_device`.

| Ruta | Método | RPC | Errores |
|---|---|---|---|
| `/ingest` | POST | `device_ingest(p_device_id, p_payload)` | 401, 409 `device_not_claimed`, 413 `payload_too_large` (256 KB), 422 |
| `/poll` | GET/POST | `device_poll(p_device_id)` | 401, 409 |
| `/ack` | POST | `device_ack_command(p_device_id, p_command_id, p_status, p_result)` | 422 `invalid_command_id` / `invalid_status` |
| `/capture` | POST (JPEG binario, `Content-Type: image/jpeg`, ≤ 2 MB) | Storage `captures/<owner>/<device>/<ms>.jpg` + `device_register_capture` | 409, 413, 415 `unsupported_media_type`, 422 `invalid_jpeg`, 500 `storage_error` |

`/capture` **desplegada** el 2026-11-25: función `device` **versión 4**, `verify_jwt = false` (antes v3, idéntica al repo salvo un comentario). Redesplegar: `supabase functions deploy device --no-verify-jwt`.

Estado: **desplegada (v1) y funcionando contra producción** (confirmado por el usuario el 2026-11-25 con el puente en modo simulado).

### Funciones SQL relevantes
- Dispositivos: `provision_device`, `claim_device` (código de 16 alfanuméricos; errores `invalid_or_used_code`, `device_not_found`), `authenticate_device`, `device_ingest`, `device_poll`, `device_ack_command`.
- Bebés: `weigh_baby(p_baby_id)` ("Pesar ahora": copia `reported_state.weight_kg` del colchón al perfil); trigger `guard_baby_weight` impide escribir `babies.weight` por otra vía.
- Detección (RF-12): `start_detection(p_device_id, p_baby_id, p_minutes default null)` (exige colchón propio, bebé activo y que no haya otro periodo vigente; registra `detection_started`) y `stop_detection()` (cierra el vigente; registra `detection_ended`). Errores: `mattress_not_linked`, `baby_not_found`, `invalid_duration`, `detection_already_active`, `no_active_detection`. Las sobrecargas viejas (`p_ends_at` / `p_period_id`) se borraron.
- App → config: `set_lights(p_device_id, p_on, p_brightness, p_speed, p_minutes default null, p_keep_timer default false)`, `set_thresholds`.
- Administración (2026-11-26): `reset_device_config(p_device_id)` copia `device_kinds.default_config` (solo `lights`, `cradle`, `feeder`); `unclaim_device(p_device_id)` cierra el periodo de detección vigente (con su `detection_ended`), vence comandos pendientes, revoca el token (`token_hash = 'revoked:…'`) y deja `owner_id = null`. El historial se conserva. Reusar el hardware = `provision_device` con **otro serial** (es único). `close_expired_detections` solo mira módulos que siguen con el mismo dueño (si no, `fill_device_context` rompería el job).
- Mantenimiento: `expire_lights_timers` (job **pg_cron** `cm-expire-lights`, cada minuto).
- Triggers: `bump_config_version`, `fill_device_context`, `evaluate_thresholds`, `create_alert_from_event`, `audit_devices`.

### Seguridad en base de datos
- **RLS** activo. Funciones `SECURITY DEFINER` con `set search_path = ''`.
- `set_*`: ejecutable por `authenticated`; `expire_lights_timers`: solo `service_role`; `anon` sin acceso.
- **Brecha conocida:** `authenticated` conserva `UPDATE` de columna sobre `devices.config` y `devices.name` (puede saltarse la validación de las funciones). Solo afecta a sus propias filas. **Cerrada** el 2026-11-21 con `20261121000000_revoke_devices_update.sql`.
- Pendiente: activar *leaked password protection*.

### Configuración por defecto de luces
`{"on":false,"brightness":50,"speed":50,"timer_minutes":null,"ends_at":null}`

### Migraciones
- Aplicadas en producción: `lights_cradle`, `lights_keep_timer` (una sola sobrecarga de `set_lights`), `baby_weight_from_mattress` (`babies.weight` nullable + `weigh_baby` + trigger `guard_baby_weight`), `push_alerts`, `detection_rpc`, `drop_legacy_detection_overloads` y `close_expired_detections` (job `cm-close-detections`: registra `detection_ended` al vencer un periodo; verificado con `list_migrations` el 2026-11-21).
- Aplicadas el 2026-11-25 (verificado con `list_migrations` y consulta de solo lectura): `feeder_servo` (versión 20261126004600) y `room_camera` (20261126004606).
- Aplicada el 2026-11-26: `device_admin` (versión 20261126211946; archivo `20261126000000_device_admin.sql`). Umbrales de fábrica de la cuna ya existían en `device_kinds`: 18–26 °C, 30–60 %.
  - `feeder` **ya existía** con `default_config` de la base inicial (`amount`, `target_temperature_c`, `duration_minutes`), sin `angle`/`seconds`: la app usa 90° / 5 s por defecto (`FeederRules`). `feeding_started` creado sin severidad.
  - `room`: tipo creado; bucket privado `captures` (solo JPEG ≤ 2 MB); política `captures_owner_read` en `storage.objects` (SELECT, `authenticated`, primera carpeta = `auth.uid()`). La tabla `captures`, `device_register_capture`, la cuota de 1 GB, la caducidad de 30 días y `storage_cleanup` ya existían.
  - Falta crear los módulos (el usuario, en el SQL Editor): `provision_device('feeder', 'SN-PROTO-FEEDER')` y `provision_device('room', 'SN-PROTO-ROOM')`.
- Aplicada el 2026-12-02 (con "ok" del usuario; verificado con consulta de solo lectura): `toy_game` (versión 20261203040159; archivo `20261202000000_toy_game.sql`). Eventos `toy_game_started` / `toy_game_ended` creados (categoría `toy`, sin severidad). El tipo `toy` **ya existía** con `default_config` de la base inicial `{"brightness": 50, "play_minutes": 10}` (no se cambió; el puente usa 120 s si `play` no trae `seconds`; la app deberá mandar `seconds`). Falta: `provision_device('toy', 'SN-PROTO-TOY')` (el usuario, en el SQL Editor).
- `revoke_devices_update`: aplicada el 2026-11-21 **a mano en el SQL Editor**, así que **no aparece** en `list_migrations` (el historial de migraciones no la registra).
- Ojo: en producción el dueño de `babies` es **`owner_id`** (no `parent_id` como dice `docs/fase2_contrato.md`).
- **Foto del esquema** de producción: `supabase/schema/produccion_2026-11-21.sql` (`pg_dump --schema-only --schema=public`, sin datos). Es **referencia**, no una migración: ya incluye todas las migraciones de arriba. Para regenerarla: `pg_dump "<cadena Session pooler sin contraseña>" --schema-only --schema=public --no-owner -f supabase/schema/produccion_<fecha>.sql` (host `aws-0-us-east-1.pooler.supabase.com`; la conexión directa `db.<ref>.supabase.co` es solo IPv6). La migración inicial original (`init.sql`) no se recuperó.

## 7. App Flutter — cómo está hecha

- **Dominio** (`features/devices/domain`): `Device` (`isOnline(now)` con ventana de **30 s**; `temperatureC`/`humidityPct` salen de `reportedState`), `DeviceCode` (normaliza y valida 16 caracteres), `LightsSettings`/`LightsRules`, `Thresholds` + `ThresholdsValidator` (acepta coma decimal) + `MetricLevel`, `DevicesRepository`, casos de uso (`ListDevices`, `ClaimDevice`, `SetLights`, `SetThresholds`).
- **Datos**: `DeviceMapper`, `DevicesRemoteSource` (select, stream Realtime, RPCs), `DevicesRepositoryImpl`.
- **Estado**: `DevicesNotifier` (carga inicial + suscripción Realtime + upsert), `deviceByIdProvider` (family), `nowProvider` (tick cada 10 s para recalcular "en línea").
- **Controladores**: `ClaimDeviceController`; `DeviceActionsController` con cola **"el último gana"** para el slider de luces (evita saturar el RPC); `DeviceAdminController` (restablecer / desvincular) usado por `DeviceMenuButton`, el menú ⋮ de la barra de cada pantalla de módulo. Al desvincular, el menú navega a Accesorios y llama a `forget` (quita el módulo de `DevicesNotifier`, porque Realtime no avisa cuando RLS deja de mostrarlo).
- **Rutas**: `accessories` → `claim`, `lights/:id`, `cradle/:id`, `mattress/:id`, `feeder/:id`, `room/:id`, `toy/:id`.
- **Juguete** (2026-12-02): `ToyRules` (duraciones 1/2/5/10 min, 2 por defecto; no se guardan en el módulo) y `ToyStatus` (`playing`, `last_hits`, `last_misses` de `reported_state`; resultado solo si vienen los dos), casos de uso `StartToyGame` / `StopToyGame` (comandos `play` con `seconds` y `stop`), `DeviceActionsController.playToy` / `stopToy`, `features/toy/presentation/toy_page.dart` (chips, confirmación, "Jugando…" + Detener, tarjeta "Último juego"). "Jugando" solo se muestra con el módulo en línea. Eventos `toy_game_started` / `toy_game_ended` con texto en Inicio y Registros (los viejos `toy_session_*` siguen mapeados).
- **Registros** (RF-10, APP-005): feature `records`; pestaña Registros con Peso/Temperatura/Humedad (`readings_hourly`: promedio, mín y máx por hora) y Eventos (mismo filtro de bebé que Inicio), agrupados por día ("Hoy", "Ayer", fecha) y paginados de 50 en 50 con `.range()` (+ `RecordsRules.append` sin duplicados). Controladores `HourlyRecordsNotifier` (family por métrica) y `EventRecordsNotifier`; `recordsScopeProvider` (sesión + bebé activo) reinicia las listas. El dominio llama `RecordsBatch` a la página de resultados (la pantalla es `RecordsPage`). Ya no existe `ComingSoonTab`.
- **Habitación**: feature `room` (`Capture`, `CapturesRepository` → `CapturesRepositoryImpl` con URLs firmadas de 1 h vía `createSignedUrlsResult`, `room_providers.dart` con `capturesProvider` family), `TakeSnapshot` + `DeviceActionsController.snapshot` en devices, `room_page.dart` (botón "Tomar foto", galería, recarga a los 8 s y con deslizar).
- **Alimentación**: `FeederSettings`/`FeederRules` (ángulo 10–180°, 1–30 s; fábrica 90°/5 s), caso de uso `StartFeeding`, `DeviceActionsController.feed`, `features/feeder/presentation/feeder_page.dart`.
- **Errores**: `InvalidDeviceCodeFailure` y `NotFoundFailure` mapeados desde `PostgrestException` y traducidos en `failure_l10n.dart`.

## 8. Estado actual y verificación

| Pieza | Estado |
|---|---|
| Migraciones + Edge Function | Aplicadas/desplegadas; función `device` **funcionando** (2026-11-25) |
| RF-12 periodo de detección | **Verificado en el teléfono** el 2026-11-25 con `docs/prueba_rf12.md` (iniciar/detener, movimiento, ausencia, fin automático) |
| Firmware y puente | Firmware v0.3.1 compila (DHT22 y AHT20); 47/47 tests Python el 2026-11-25; **sin probar con hardware ni con la cámara real** |
| Flutter (devices/lights/cradle/feeder/room/records) | `flutter analyze` sin avisos y `flutter test` 241/241 el 2026-11-25 (Flutter con Dart 3.13.5) |
| Registros (RF-10) | Código listo el 2026-11-25 (solo lectura, sin cambios en Supabase); **falta** probar en el teléfono |
| Alimentación (RF-25) | Código y migración en producción (2026-11-25); **falta** crear el módulo y probar con el servo |
| Habitación (RF-32) | Código, migración y Edge Function v4 en producción (2026-11-25); **falta** crear el módulo y probar con la cámara (simulada y real) |
| Fase 2 (perfiles de bebé) | **Validada por el usuario** el 2026-11-25 |
| Restablecer / desvincular (APP-014, APP-003) | Migración `device_admin` aplicada y app lista el 2026-11-26; **falta** probar en el teléfono |
| Tarar y confirmar alimentación (CM-69, CM-99) | App lista el 2026-11-26 (`flutter test` 260/260): "Tarar" en el colchón (en línea y sin detección, con confirmación, comando `tare`); alimentación con confirmación y "Alimentando…" durante 3 s + duración (`FeederRules.inProgressFor`, estimado); **falta** probar en el teléfono |
| Juguete (RF-27, RF-28) | Firmware v0.4.0 compila, puente con 59/59 tests (2026-12-02); migración `toy_game` **aplicada** (2026-12-02); pantalla en la app lista (`flutter analyze` sin avisos, `flutter test` 268/268 el 2026-12-02); **falta** crear el módulo, probar en el teléfono y con hardware |
| Push (RF-03) | **Verificado de punta a punta** el 2026-11-19: puente `--simulate alarm` → alerta `temperature_high` de la cuna → función `push` (`sent:1`) → notificación recibida en el teléfono |

### Checklist de primera ejecución
1. `flutter gen-l10n && dart fix --apply && dart format lib test && flutter analyze && flutter test`
2. `cd hardware/bridge && python -m pytest`
3. Subir `colchon_uno.ino`; armar 4 LED y el resto según §5.
4. Poner el puerto COM correcto en `bridge.toml`.
5. `python -m colchon_bridge run --simulate normal` (primera prueba de la Edge Function).
6. En la app: Accesorios → vincular módulos con sus claim codes (uso único; se regeneran con `provision_device`).
7. Mover el control de luces: los LED deben responder en ~3 s.

## 9. Trazabilidad

| Requisito | Dónde |
|---|---|
| RF-20 / RF-21 (brillo y velocidad de luces) | `lights_page.dart`, `set_lights`, patrón giratorio en firmware |
| Temporizador de luces | `ends_at`, `expire_lights_timers`, `p_keep_timer` |
| Cuna: temperatura/humedad y umbrales | `cradle_page.dart`, `set_thresholds`, trigger `evaluate_thresholds` |
| Vinculación de módulos | `claim_device_page.dart`, `claim_device` |
| RF-03 / APP-001 push y pestaña Alertas | `features/alerts`, `features/notifications`, Edge Function `push`, migración `push_alerts` (ver `docs/push_firebase.md`) |
| RF-05 dashboard de Inicio | `features/dashboard` (`HomeDashboardPage`, `readings_hourly`, `events`); estados vacíos para cuenta nueva |
| RF-12 / APP-010 periodo de detección | `features/detection` (`StartDetection`, `StopDetection`, `activeDetectionProvider`), `features/mattress/presentation/mattress_page.dart` (ruta `accessories/mattress/:id`), `start_detection` / `stop_detection` |
| RF-11 peso del bebé medido por el colchón | `WeighBaby`, menú "Pesar ahora" en `babies_page.dart`, `weigh_baby` |
| Login con Google | `signInWithOAuth` ya implementado; se activa con `SOCIAL_LOGIN=true` + proveedor en Supabase |
| Ingesta de sensores | Puente + Edge Function `device` + `device_ingest` |
| RF-10 / APP-005 registros por tipo | `features/records` (`RecordsPage`, `records_controllers.dart`, `RecordsRepositoryImpl`) sobre `readings_hourly` y `events` |
| RF-32 / HAB-003 foto de la habitación (bajo demanda) | `room_page.dart`, `TakeSnapshot`, `capturesProvider`, comando `snapshot`, `Bridge._snapshot` + `camera.py` (OpenCV), ruta `/capture`, migración `room_camera` |
| RF-25 / APP-006 iniciar alimentación (servo) | `feeder_page.dart`, `StartFeeding`, comando `feed`, `Bridge._feed`, `SERVO` en firmware, migración `feeder_servo` |
| RF-27 / RF-28 (JUG-001, JUG-002) juego del juguete | `toyUpdate()` en `colchon_uno.ino`, `TOY` / `G`, `Bridge._play` / `_toy_ended`, comandos `play` / `stop`, migración `toy_game`, `toy_page.dart`, `StartToyGame` / `StopToyGame`, `ToyStatus` |
| Seguridad / secretos | Token por módulo, RLS, `bridge.toml` ignorado |

## 10. Pendiente y riesgos

**Siguiente:** crear el módulo `toy`, vincularlo y probar el juego en el teléfono; crear los módulos `feeder` y `room` (SQL Editor), vincularlos en la app y probar servo y cámara; probar con el hardware real (sin `--simulate`) y cerrar en Jira las subtareas de prueba; Figma si se aportan diseños.

**Backlog:** en Jira, proyecto **CM** (10 épicas, 35 historias). Sincronizado el 2026-12-02 (`docs/backlog.md`): solo quedan abiertas las pruebas con hardware y teléfono (CM-57, 59, 67, 68, 76–80, 82, 90 y la historia RNF-01, CM-118). Lo fuera de alcance quedó en Done con la etiqueta `fuera-de-alcance` (el proyecto no tiene estado "Won't do"); *leaked password protection* marcada `no-aplica` (plan gratuito).

**Riesgos:** firmware v0.3.1 (peso sin bloquear) sin probar con el HX711 real; el resultado de los tests de Claude Code en paralelo es desconocido.

## 11. Trampas conocidas (para quien siga)
- Riverpod 2.6.1: no existe `ref.mounted`; usar `_disposed`.
- `dart format` parte líneas largas y deja avisos `require_trailing_commas`: correr `dart fix --apply` y `dart format` una segunda vez.
- `SurfaceCard` es un `Material` (no `DecoratedBox`) para que el efecto de toque de un `ListTile` interno se vea; no volver a `DecoratedBox` con color.
- `Slider.value` requiere `.clamp(0.0, 100.0).toDouble()`.
- `pg_cron`/`now()` en tests SQL: `now()` es constante dentro de una transacción.
- Con el MCP de Supabase, `execute_sql` multi-sentencia solo devuelve el último resultado.
- El entorno de Claude (chat) no tiene Flutter/Dart/Deno: nada de lo anterior se compiló allí.
