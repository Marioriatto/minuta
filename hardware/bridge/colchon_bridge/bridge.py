"""Orquesta el enlace serie, las reglas del colchón y la subida a la Edge Function."""
from __future__ import annotations

import logging
from collections import deque
from datetime import datetime, timezone
from typing import Callable

from . import protocol as p
from .api import ApiError, DeviceApi
from .camera import Camera, CameraError
from .config import Tuning
from .links import Link
from .logic import DetectedEvent, MattressLogic

log = logging.getLogger("colchon.bridge")

MAX_BUFFERED = 2000
DROP_STATUSES = {400, 401, 403, 404, 413, 422}  # reintentar no arreglaría nada
FEED_DEFAULT_ANGLE = 90      # inclinación del biberón si la app no la indica
FEED_DEFAULT_SECONDS = 5
TOY_DEFAULT_SECONDS = 120    # duración del juego si la app no la indica (RF-28)
TOY_RESULT_GRACE_S = 10      # margen para que llegue el G,… antes de darlo por perdido


def iso(epoch: float) -> str:
    """Hora UTC con milisegundos: permite medir la latencia de RNF-01 sin el
    margen de ±1 s que dejaba truncar a segundos."""
    moment = datetime.fromtimestamp(epoch, tz=timezone.utc)
    return moment.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def _parse_time(value: object) -> datetime | None:
    if not isinstance(value, str) or not value:
        return None
    try:
        parsed = datetime.fromisoformat(value)
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


class Outbox:
    """Lotes pendientes de un módulo; se conservan si la red falla."""

    def __init__(self) -> None:
        self.readings: deque[dict] = deque(maxlen=MAX_BUFFERED)
        self.events: deque[dict] = deque(maxlen=MAX_BUFFERED)
        self.state: dict = {}

    def empty(self) -> bool:
        return not self.readings and not self.events

    def take(self) -> tuple[list[dict], list[dict], dict]:
        batch = (list(self.readings)[:500], list(self.events)[:100], dict(self.state))
        for _ in batch[0]:
            self.readings.popleft()
        for _ in batch[1]:
            self.events.popleft()
        return batch

    def restore(self, readings: list[dict], events: list[dict]) -> None:
        self.readings.extendleft(reversed(readings))
        self.events.extendleft(reversed(events))


class Bridge:
    def __init__(self, link: Link, apis: dict[str, DeviceApi], tuning: Tuning,
                 clock: Callable[[], float], camera: Camera | None = None):
        self.link, self.apis, self.tuning, self.clock = link, apis, tuning, clock
        self.camera = camera  # solo con el módulo `room` (RF-32)
        self.mattress = MattressLogic(
            presence_threshold_kg=tuning.presence_threshold_kg,
            absence_confirm_s=tuning.absence_confirm_s,
            movement_delta_kg=tuning.movement_delta_kg,
            movement_cooldown_s=tuning.movement_cooldown_s)
        self.outbox = {name: Outbox() for name in apis}
        self.detection_active = False
        self.firmware: str | None = None
        self._last_stored: dict[str, float] = {}
        self._last_flush = 0.0
        self._last_poll = 0.0
        self._last_light: tuple[int, int, int] | None = None
        self._claimed_warned: set[str] = set()
        self.last_raw: float | None = None
        # RNF-01 (≤ 3 s): lo urgente se sube sin esperar el intervalo del lote.
        self._urgent = False
        # Umbrales de la cuna (config.thresholds) y último nivel visto por métrica.
        self.thresholds: dict[str, tuple[float | None, float | None]] = {}
        self._levels: dict[str, str] = {}
        # Juguete: (inicio, segundos) de cada juego que aún espera su `G,…`. Cada
        # TOY,<s> produce exactamente un G; si el Arduino se reinicia, el G nunca
        # llega y el juego se cierra por plazo (ver _expire_toy_games). No se usa
        # el `H`: también es la respuesta a PING y no prueba un reinicio.
        self._toy_games: deque[tuple[float, int]] = deque()

    # ---- entrada serie -----------------------------------------------------
    def process_serial(self) -> None:
        for line in self.link.read_lines():
            msg = p.parse_line(line)
            now = self.clock()
            if isinstance(msg, p.Sample):
                self._on_sample(msg, now)
            elif isinstance(msg, p.Hello):
                self.firmware = msg.firmware
                self._last_light = None  # el Arduino se reinició: reenviar las luces
                log.info("Arduino listo (firmware %s)", msg.firmware)
            elif isinstance(msg, p.GameResult):
                self._toy_ended(now, {"hits": msg.hits, "misses": msg.misses})
            elif isinstance(msg, p.Button):
                log.info("Botón %d pulsado", msg.id)
            elif isinstance(msg, p.RawValue):
                self.last_raw = msg.value
            elif isinstance(msg, p.DeviceError):
                log.warning("Arduino reporta: %s", msg.code)
            elif msg is None and line:
                log.debug("Línea ignorada: %r", line)

    def _level(self, metric: str, value: float) -> str:
        """Mismo criterio que `evaluate_thresholds` en la base: high / low / ok."""
        low, high = self.thresholds.get(metric, (None, None))
        if high is not None and value > high:
            return "high"
        if low is not None and value < low:
            return "low"
        return "ok"

    def _store(self, device: str, metric: str, value: float | None, now: float) -> None:
        if value is None or device not in self.outbox:
            return
        # Si la lectura cruza un umbral (o vuelve al rango), se guarda y se sube
        # ya, aunque no haya pasado el intervalo: la alerta (RF-18) no espera.
        level = self._level(metric, value)
        crossed = level != self._levels.get(metric, "ok")
        self._levels[metric] = level
        if not crossed and now - self._last_stored.get(metric, -1e12) < self.tuning.sample_interval_s:
            return
        if crossed:
            self._urgent = True
        self._last_stored[metric] = now
        self.outbox[device].readings.append(
            {"metric": metric, "value": round(value, 3), "recorded_at": iso(now)})

    def _on_sample(self, s: p.Sample, now: float) -> None:
        if s.weight_kg is not None:
            weight = max(0.0, s.weight_kg)
            self.outbox["mattress"].state["weight_kg"] = round(weight, 3)
            self._store("mattress", "weight", weight, now)
            for ev in self.mattress.update(weight, now, self.detection_active):
                self._queue_event("mattress", ev)
        if s.temperature_c is not None:
            self.outbox["cradle"].state["temperature_c"] = round(s.temperature_c, 2)
        if s.humidity_pct is not None:
            self.outbox["cradle"].state["humidity_pct"] = round(s.humidity_pct, 2)
        self._store("cradle", "temperature", s.temperature_c, now)
        self._store("cradle", "humidity", s.humidity_pct, now)

    def _queue_event(self, device: str, ev: DetectedEvent) -> None:
        log.info("Evento %s", ev.type)
        self._urgent = True
        self.outbox[device].events.append({
            "type": ev.type, "description": ev.description, "payload": ev.payload,
            "occurred_at": iso(ev.at),
            "dedupe_key": f"{device}:{ev.type}:{int(ev.at)}"})

    # ---- subida ------------------------------------------------------------
    def flush(self, force: bool = False) -> None:
        now = self.clock()
        if not force and not self._urgent and now - self._last_flush < self.tuning.flush_interval_s:
            return
        self._last_flush = now
        self._urgent = False
        for name, box in self.outbox.items():
            if box.empty():
                continue
            readings, events, state = box.take()
            try:
                result = self.apis[name].ingest(readings, events, state, self.firmware)
                log.debug("%s: subido %s", name, result)
            except ApiError as e:
                if e.status in DROP_STATUSES:
                    log.error("%s: el servidor rechazó el lote (%s); se descarta", name, e)
                else:
                    box.restore(readings, events)
                    self._warn_unclaimed(name, e)

    def _warn_unclaimed(self, name: str, e: ApiError) -> None:
        if e.code == "device_not_claimed":
            if name not in self._claimed_warned:
                log.warning("%s aún no está vinculado a una cuenta: vincúlalo en la app. "
                            "Los datos se guardan aquí mientras tanto.", name)
                self._claimed_warned.add(name)
        else:
            log.warning("%s: no se pudo subir (%s); se reintentará", name, e)

    # ---- comandos y configuración -------------------------------------------
    def poll(self, force: bool = False) -> None:
        now = self.clock()
        if not force and now - self._last_poll < self.tuning.poll_interval_s:
            return
        self._last_poll = now
        for name, api in self.apis.items():
            try:
                data = api.poll()
            except ApiError as e:
                self._warn_unclaimed(name, e)
                continue
            self._claimed_warned.discard(name)
            if name == "mattress":
                self.detection_active = data.get("detection") is not None
            if name == "cradle":
                self._apply_thresholds(data)
            if name == "lights":
                self._apply_lights(data)
            for cmd in data.get("commands", []):
                self._run_command(name, api, cmd)

    def _apply_thresholds(self, data: dict) -> None:
        """Umbrales de la cuna (RF-18) tal como los guarda `set_thresholds`."""
        cfg = data.get("config") or {}
        raw = cfg.get("thresholds") if isinstance(cfg, dict) else None
        parsed: dict[str, tuple[float | None, float | None]] = {}
        if isinstance(raw, dict):
            for metric in ("temperature", "humidity"):
                group = raw.get(metric)
                if not isinstance(group, dict):
                    continue
                low, high = group.get("min"), group.get("max")
                parsed[metric] = (
                    float(low) if isinstance(low, (int, float)) else None,
                    float(high) if isinstance(high, (int, float)) else None,
                )
        self.thresholds = parsed

    def _apply_lights(self, data: dict) -> None:
        """Estado efectivo = configuración + temporizador (RF-20, RF-21, RF-22).

        La hora que cuenta es la del servidor (`server_time`), no la de esta PC.
        """
        cfg = data.get("config") or {}
        on = bool(cfg.get("on", False))
        ends_at = _parse_time(cfg.get("ends_at"))
        server_now = _parse_time(data.get("server_time"))
        if on and ends_at is not None and server_now is not None and server_now >= ends_at:
            on = False
        brightness = cfg.get("brightness", 50)
        speed = cfg.get("speed", 50)
        if not all(isinstance(v, (int, float)) for v in (brightness, speed)):
            return
        state = (1 if on else 0, int(brightness), int(speed))
        if state != self._last_light:
            self._last_light = state
            self.link.write(p.cmd_light(*state))

    def _run_command(self, name: str, api: DeviceApi, cmd: dict) -> None:
        cid, kind, params = cmd.get("id"), cmd.get("command"), cmd.get("params") or {}
        if name == "room" and kind == "snapshot":
            self._snapshot(api, cid)
            return
        try:
            if name == "mattress" and kind == "tare":
                self.link.write(p.CMD_TARE)
                self.mattress.present = False
            elif name == "cradle" and kind == "buzz":
                self.link.write(p.cmd_buzz(int(params.get("ms", 500))))
            elif name == "feeder" and kind == "feed":
                self._feed(params)
            elif name == "toy" and kind == "play":
                self._play(params)
            elif name == "toy" and kind == "stop":
                self.link.write(p.cmd_toy(0))  # el Arduino responde G,… y ahí se cierra
            else:
                api.ack(cid, "failed", {"error": "unsupported_command"})
                return
            api.ack(cid, "done")
        except (ApiError, ValueError, TypeError) as e:
            log.warning("Comando %s falló: %s", kind, e)
            try:
                api.ack(cid, "failed", {"error": "bridge_error"})
            except ApiError:
                pass

    def _snapshot(self, api: DeviceApi, cid: object) -> None:
        """Foto de la habitación (RF-32) con la cámara de la PC; la sube y confirma."""
        status, result = "failed", None
        try:
            if self.camera is None:
                result = {"error": "camera_unavailable"}
            else:
                uploaded = api.upload_capture(self.camera.capture_jpeg())
                status, result = "done", {"capture_id": uploaded.get("id")}
                log.info("Foto subida (%s bytes)", uploaded.get("size_bytes"))
        except CameraError as e:
            log.warning("Cámara: %s", e)
            result = {"error": "camera_error"}
        except ApiError as e:
            log.warning("No se pudo subir la foto: %s", e)
            result = {"error": "upload_failed", "code": e.code}
        try:
            api.ack(cid, status, result)
        except ApiError:
            pass

    def _feed(self, params: dict) -> None:
        """Alimentación (RF-25): el servo inclina el biberón y vuelve solo.

        Se registra `feeding_started` para que aparezca en la actividad de la app.
        """
        angle = int(params.get("angle", FEED_DEFAULT_ANGLE))
        seconds = int(params.get("seconds", FEED_DEFAULT_SECONDS))
        self.link.write(p.cmd_servo(angle, seconds))
        now = self.clock()
        self._queue_event("feeder", DetectedEvent(
            "feeding_started", "Alimentación iniciada desde la app",
            {"angle": angle, "seconds": seconds}, now))

    def _play(self, params: dict) -> None:
        """Juguete (RF-27, RF-28): empieza un juego de `params.seconds` segundos."""
        seconds = int(params.get("seconds", TOY_DEFAULT_SECONDS))
        seconds = max(1, min(p.TOY_MAX_SECONDS, seconds))
        now = self.clock()
        # Si había un juego, el Arduino lo cierra (G,…) antes de empezar este.
        self.link.write(p.cmd_toy(seconds))
        self._toy_games.append((now, seconds))
        self.outbox["toy"].state["playing"] = True
        self._queue_event("toy", DetectedEvent(
            "toy_game_started", "Juego del juguete iniciado desde la app",
            {"seconds": seconds}, now))

    def _toy_ended(self, now: float, payload: dict) -> None:
        """Fin del juego: evento con el resultado y estado `playing = False`."""
        started = self._toy_games.popleft()[0] if self._toy_games else None
        log.info("Juego del juguete terminado: %s", payload)
        if "toy" not in self.outbox:
            return  # sin token `toy`: solo queda en el log
        if started is not None:
            payload = {**payload, "played_s": int(now - started)}
        box = self.outbox["toy"]
        box.state["playing"] = bool(self._toy_games)
        if "hits" in payload:
            box.state["last_hits"] = payload["hits"]
            box.state["last_misses"] = payload["misses"]
        self._queue_event("toy", DetectedEvent(
            "toy_game_ended", "Juego del juguete terminado", payload, now))

    def _expire_toy_games(self) -> None:
        """Cierra el juego si su `G` no llegó a tiempo (Arduino reiniciado o cable
        suelto): así la app no lo ve "jugando" para siempre."""
        now = self.clock()
        while self._toy_games:
            started, seconds = self._toy_games[0]
            if now < started + seconds + TOY_RESULT_GRACE_S:
                return
            self._toy_ended(now, {"interrupted": True})

    def step(self) -> None:
        self.process_serial()
        self._expire_toy_games()
        self.flush()
        self.poll()
