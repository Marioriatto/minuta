# Prueba manual de RF-12 / APP-010 — Periodo de detección

Guion para probar en el teléfono el periodo de detección del colchón con el
puente en modo simulado (sin Arduino). Duración: ~10 min (pruebas 1–3) + 1 h
en segundo plano (prueba 4).

## Antes de empezar
- **Colchón vinculado** a tu cuenta (Accesorios → vincular) y su token en
  `hardware/bridge/bridge.toml` (`[devices] mattress`).
- Un **perfil de bebé activo**; sin él la app muestra "Crea un perfil de bebé
  en Ajustes…".
- **Notificaciones** de la app permitidas en el teléfono.

## Prueba 1 — iniciar y detener (2 min)
1. Arranca el puente con el simulador:
   ```powershell
   cd hardware\bridge; .\.venv\Scripts\Activate.ps1; python -m colchon_bridge run --simulate normal
   ```
2. En la app: Accesorios → Colchón. **Peso actual** pasa de ~0 a ~5,84 kg a
   los 10 s.
3. Elige **Sin límite** → **Iniciar detección**.
   - ✅ Aparece "Detección iniciada…" y el estado cambia a "Activa desde las
     HH:MM, sin límite de tiempo".
4. Intenta iniciarla otra vez (por ejemplo, desde otro teléfono con la misma
   cuenta).
   - ✅ Se rechaza: ya hay un periodo abierto (`detection_already_active`).
5. **Detener detección**.
   - ✅ "Detección detenida." y el estado vuelve a "Detección detenida".

## Prueba 2 — alerta de movimiento (~2 min)
1. Con `--simulate normal` en marcha, inicia la detección.
2. El simulador hace un movimiento cada ~45 s (a partir de los 40 s).
   - ✅ Llega una **notificación de movimiento** y aparece en la pestaña
     **Alertas** (como máximo una cada 30 s, `movement_cooldown_s`).
3. Detén la detección y espera otros 45 s.
   - ✅ **No** llegan más alertas de movimiento.

## Prueba 3 — alerta de ausencia (~2 min)
En `alarm` el bebé "se levanta" a los 60 s, así que la detección debe estar
activa **antes** de arrancar el simulador.
1. Detén el puente (Ctrl+C).
2. Inicia la detección en la app (puede salir el aviso de que el colchón no
   responde; es normal).
3. Arranca el escenario de alarma:
   ```powershell
   python -m colchon_bridge run --simulate alarm
   ```
4. - ✅ Presencia a los ~10 s; hacia los ~70 s (60 s + 10 s de confirmación,
     `absence_confirm_s`) llega la **alerta de ausencia**.
5. El mismo escenario sube la temperatura: si la cuna tiene umbrales, también
   llega la alerta de **temperatura alta**.

## Prueba 4 — fin automático (1 h, en segundo plano)
1. Inicia la detección con **1 hora**.
   - ✅ El estado dice "Activa desde las X hasta las X+1".
2. Deja el puente encendido y vuelve pasada la hora.
   - ✅ En ≤ 1 min tras la hora de fin el estado pasa a "Detección detenida"
     (job `cm-close-detections` → evento `detection_ended` con
     `payload.automatic = true`).
   - ✅ Después de la hora de fin ya no llegan alertas de movimiento
     (`device_poll` deja de devolver el periodo).

## Si algo falla, anota
- Número de prueba y paso, y la **hora exacta**.
- Las últimas ~20 líneas de la consola del puente.
- Captura de la app.

## Resultado

| Prueba | Fecha | Resultado | Notas |
|---|---|---|---|
| 1. Iniciar y detener | 2026-11-25 | ✅ Pasó | Puente en modo simulado |
| 2. Movimiento | 2026-11-25 | ✅ Pasó | |
| 3. Ausencia | 2026-11-25 | ✅ Pasó | |
| 4. Fin automático | 2026-11-25 | ✅ Pasó | |
