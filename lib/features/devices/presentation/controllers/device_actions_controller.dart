import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../devices_providers.dart';
import '../../domain/device.dart';
import '../../domain/lights_settings.dart';
import '../../domain/thresholds.dart';

enum DeviceActionDone {
  lights,
  thresholds,
  buzz,
  feed,
  snapshot,
  tare,
  toyPlay,
  toyStop,
}

@immutable
class DeviceActionState {
  const DeviceActionState({this.busy = false, this.failure, this.done});

  final bool busy;
  final AppFailure? failure;
  final DeviceActionDone? done;
}

/// Cambios de configuración de luces (RF-20/21/22) y umbrales (RF-18).
class DeviceActionsController extends Notifier<DeviceActionState> {
  bool _disposed = false;
  bool _sendingLights = false;
  LightsChange? _pendingLights;

  @override
  DeviceActionState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return const DeviceActionState();
  }

  /// Si el usuario mueve un control mientras otro cambio viaja, solo se envía
  /// el más reciente al terminar el anterior (el último gana).
  Future<void> setLights(LightsChange change) async {
    _pendingLights = change;
    if (_sendingLights) return;
    _sendingLights = true;
    try {
      while (_pendingLights != null && !_disposed) {
        final next = _pendingLights!;
        _pendingLights = null;
        state = const DeviceActionState(busy: true);
        final result = await ref.read(setLightsProvider)(next);
        if (_disposed) return;
        result.when(
          ok: (device) {
            ref.read(devicesProvider.notifier).upsert(device);
            state = const DeviceActionState(done: DeviceActionDone.lights);
          },
          err: (failure) {
            _pendingLights = null;
            state = DeviceActionState(failure: failure);
          },
        );
      }
    } finally {
      _sendingLights = false;
    }
  }

  /// Pitido del buzzer de la cuna.
  Future<void> buzz(Device cradle) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(buzzCradleProvider)(cradle);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.buzz),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  /// Iniciar alimentación: el servo inclina el biberón (RF-25).
  Future<void> feed(Device feeder) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(startFeedingProvider)(feeder);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.feed),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  /// Iniciar un juego del juguete de [minutes] minutos (RF-28).
  Future<void> playToy(Device toy, {required int minutes}) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(startToyGameProvider)(toy, minutes: minutes);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.toyPlay),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  /// Detener el juego en curso del juguete.
  Future<void> stopToy(Device toy) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(stopToyGameProvider)(toy);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.toyStop),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  /// Tomar foto de la habitación con la cámara de la PC (RF-32).
  Future<void> snapshot(Device room) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(takeSnapshotProvider)(room);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.snapshot),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  /// Poner en cero la balanza del colchón (RF-11).
  Future<void> tare(Device mattress, {required bool detectionActive}) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(tareMattressProvider)(
      mattress,
      detectionActive: detectionActive,
    );
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceActionState(done: DeviceActionDone.tare),
      err: (failure) => DeviceActionState(failure: failure),
    );
  }

  Future<void> setThresholds({
    required String deviceId,
    required Thresholds thresholds,
  }) async {
    state = const DeviceActionState(busy: true);
    final result = await ref.read(setThresholdsProvider)(
      deviceId: deviceId,
      thresholds: thresholds,
    );
    if (_disposed) return;
    result.when(
      ok: (device) {
        ref.read(devicesProvider.notifier).upsert(device);
        state = const DeviceActionState(done: DeviceActionDone.thresholds);
      },
      err: (failure) => state = DeviceActionState(failure: failure),
    );
  }
}

final deviceActionsControllerProvider =
    NotifierProvider<DeviceActionsController, DeviceActionState>(
  DeviceActionsController.new,
);
