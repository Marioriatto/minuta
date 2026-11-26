import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../devices_providers.dart';
import '../../domain/device.dart';

enum DeviceAdminDone { reset, unclaimed }

@immutable
class DeviceAdminState {
  const DeviceAdminState({this.busy = false, this.failure, this.done});

  final bool busy;
  final AppFailure? failure;
  final DeviceAdminDone? done;
}

/// Acciones del menú ⋮ de un módulo: restablecer valores de fábrica (RF-07) y
/// desvincular (RF-06). Separado de DeviceActionsController para que sus avisos
/// no se mezclen con los de cada pantalla.
class DeviceAdminController extends Notifier<DeviceAdminState> {
  bool _disposed = false;

  @override
  DeviceAdminState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return const DeviceAdminState();
  }

  Future<void> resetConfig(Device device) async {
    state = const DeviceAdminState(busy: true);
    final result = await ref.read(resetDeviceConfigProvider)(device);
    if (_disposed) return;
    result.when(
      ok: (updated) {
        ref.read(devicesProvider.notifier).upsert(updated);
        state = const DeviceAdminState(done: DeviceAdminDone.reset);
      },
      err: (failure) => state = DeviceAdminState(failure: failure),
    );
  }

  /// Al terminar, la pantalla navega a Accesorios y llama a [forget].
  Future<void> unclaim(Device device) async {
    state = const DeviceAdminState(busy: true);
    final result = await ref.read(unclaimDeviceProvider)(device);
    if (_disposed) return;
    state = result.when(
      ok: (_) => const DeviceAdminState(done: DeviceAdminDone.unclaimed),
      err: (failure) => DeviceAdminState(failure: failure),
    );
  }

  /// Quita de la lista local el módulo ya desvinculado.
  void forget(String deviceId) {
    ref.read(devicesProvider.notifier).remove(deviceId);
    state = const DeviceAdminState();
  }
}

final deviceAdminControllerProvider =
    NotifierProvider<DeviceAdminController, DeviceAdminState>(
  DeviceAdminController.new,
);
