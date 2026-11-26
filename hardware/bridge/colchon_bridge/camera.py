"""Cámara de la habitación (RF-32): la de la PC donde corre el puente.

OpenCV se importa solo al tomar la foto, así el puente funciona (y sus tests
corren) en una PC sin OpenCV ni cámara mientras no haya módulo `room`.
"""
from __future__ import annotations

import base64
import sys
from typing import Protocol

MAX_WIDTH = 1280        # se reduce si la cámara entrega más
JPEG_QUALITY = 80       # ~100–250 KB por foto a 1280 px
WARMUP_FRAMES = 5       # las primeras imágenes salen oscuras mientras ajusta la exposición


class CameraError(Exception):
    pass


class Camera(Protocol):
    def capture_jpeg(self) -> bytes: ...


class OpenCvCamera:
    """Abre la cámara solo para cada foto y la suelta enseguida (no deja el LED encendido)."""

    def __init__(self, index: int = 0):
        self.index = index

    def capture_jpeg(self) -> bytes:
        try:
            import cv2  # noqa: PLC0415 (import perezoso a propósito)
        except ImportError as e:
            raise CameraError("Falta OpenCV: pip install -r requirements.txt") from e

        backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
        cap = cv2.VideoCapture(self.index, backend)
        try:
            if not cap.isOpened():
                raise CameraError(f"No se pudo abrir la cámara {self.index}")
            frame = None
            for _ in range(WARMUP_FRAMES):
                ok, frame = cap.read()
            if frame is None or not ok:
                raise CameraError("La cámara no entregó imagen")
        finally:
            cap.release()

        h, w = frame.shape[:2]
        if w > MAX_WIDTH:
            frame = cv2.resize(frame, (MAX_WIDTH, int(h * MAX_WIDTH / w)), interpolation=cv2.INTER_AREA)
        ok, buf = cv2.imencode(".jpg", frame, [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY])
        if not ok:
            raise CameraError("No se pudo codificar la foto")
        return buf.tobytes()


class FakeCamera:
    """Para `--simulate`: siempre la misma imagen de 160×120 que dice SIMULADA."""

    def capture_jpeg(self) -> bytes:
        return SIMULATED_JPEG


SIMULATED_JPEG = base64.b64decode(
    "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAoHBwgHBgoICAgLCgoLDhgQDg0NDh0VFhEYIx8lJCIfIiEmKzcvJik0"
    "KSEiMEExNDk7Pj4+JS5ESUM8SDc9Pjv/2wBDAQoLCw4NDhwQEBw7KCIoOzs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7"
    "Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozv/wAARCAB4AKADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAA"
    "AAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAk"
    "M2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKT"
    "lJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QA"
    "HwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdh"
    "cRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hp"
    "anN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk"
    "5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwB1XP7G1T/oG3f/AH4b/Cl0b/kN2H/XzH/6EK3/ABF4i1Ww124t"
    "ra68uJNu1fLU4yoJ5I9TXoynK9kedGEbXZz/APY2qf8AQNu/+/Df4Uf2Nqn/AEDbv/vw3+FXf+Et13/n+/8AISf4"
    "Uf8ACW67/wA/3/kJP8KL1PILU/Mpf2Nqn/QNu/8Avw3+FH9jap/0Dbv/AL8N/hV3/hLdd/5/v/ISf4Uf8Jbrv/P9"
    "/wCQk/wovU8gtT8yl/Y2qf8AQNu/+/Df4Uf2Nqn/AEDbv/vw3+FXf+Et13/n+/8AISf4Uf8ACW67/wA/3/kJP8KL"
    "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"
)
