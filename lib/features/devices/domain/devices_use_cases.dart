import '../../../core/errors/app_failure.dart';
import '../../../core/errors/result.dart';
import 'device.dart';
import 'device_code.dart';
import 'devices_repository.dart';
import 'feeder_settings.dart';
import 'lights_settings.dart';
import 'thresholds.dart';
import 'toy_settings.dart';

class ListDevices {
  const ListDevices(this._repo);
  final DevicesRepository _repo;
  Future<Result<List<Device>>> call() => _repo.list();
}

/// Vincula un módulo (RF-06, APP-003). El código se normaliza antes de enviarlo.
class ClaimDevice {
  const ClaimDevice(this._repo);
  final DevicesRepository _repo;

  Future<Result<Device>> call({required String code, String? name}) {
    if (DeviceCode.validate(code) != null) {
      return Future.value(const Err(ValidationFailure()));
    }
    final trimmed = name?.trim();
    return _repo.claim(
      code: DeviceCode.normalize(code),
      name: (trimmed == null || trimmed.isEmpty) ? null : trimmed,
    );
  }
}

class SetLights {
  const SetLights(this._repo);
  final DevicesRepository _repo;

  Future<Result<Device>> call(LightsChange change) {
    final valid = LightsRules.isValidLevel(change.brightness) &&
        LightsRules.isValidLevel(change.speed) &&
        LightsRules.isValidTimer(change.minutes);
    if (!valid) return Future.value(const Err(ValidationFailure()));
    return _repo.setLights(change);
  }
}

/// Pitido del buzzer de la cuna. Solo para cunas y con una duración razonable
/// (el firmware además lo limita a 5 s).
class BuzzCradle {
  const BuzzCradle(this._repo);
  final DevicesRepository _repo;

  static const defaultMs = 1000;
  static const minMs = 100;
  static const maxMs = 5000;

  Future<Result<void>> call(Device device, {int milliseconds = defaultMs}) {
    if (device.kind != DeviceKind.cradle ||
        milliseconds < minMs ||
        milliseconds > maxMs) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.buzz(deviceId: device.id, milliseconds: milliseconds);
  }
}

/// Iniciar alimentación (RF-25, APP-006): solo para el módulo de alimentación,
/// con el ángulo y la duración de su configuración.
class StartFeeding {
  const StartFeeding(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device) {
    if (device.kind != DeviceKind.feeder) {
      return Future.value(const Err(ValidationFailure()));
    }
    final settings = FeederSettings.fromConfig(device.config);
    return _repo.feed(
      deviceId: device.id,
      angle: settings.angle,
      seconds: settings.seconds,
    );
  }
}

/// Iniciar un juego del juguete (RF-27, RF-28) de [minutes] minutos, una de
/// las duraciones de [ToyRules.durationsMinutes].
class StartToyGame {
  const StartToyGame(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device, {required int minutes}) {
    if (device.kind != DeviceKind.toy || !ToyRules.isValidMinutes(minutes)) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.playToy(
      deviceId: device.id,
      seconds: ToyRules.secondsFor(minutes),
    );
  }
}

/// Detener el juego en curso del juguete.
class StopToyGame {
  const StopToyGame(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device) {
    if (device.kind != DeviceKind.toy) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.stopToy(deviceId: device.id);
  }
}

/// Tomar foto de la habitación (RF-32): solo para el módulo de habitación.
class TakeSnapshot {
  const TakeSnapshot(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device) {
    if (device.kind != DeviceKind.room) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.snapshot(deviceId: device.id);
  }
}

/// Tarar la balanza del colchón (COL-001, RF-11). No se permite con un periodo
/// de detección activo: con el bebé encima el cero quedaría mal.
class TareMattress {
  const TareMattress(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device, {required bool detectionActive}) {
    if (device.kind != DeviceKind.mattress || detectionActive) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.tare(deviceId: device.id);
  }
}

/// Restablecer valores de fábrica (APP-014, RF-07): solo para luces, cuna y
/// alimentación, que tienen configuración propia.
class ResetDeviceConfig {
  const ResetDeviceConfig(this._repo);
  final DevicesRepository _repo;

  Future<Result<Device>> call(Device device) {
    if (!device.kind.hasFactoryReset) {
      return Future.value(const Err(ValidationFailure()));
    }
    return _repo.resetConfig(deviceId: device.id);
  }
}

/// Desvincular un módulo (APP-003, RF-06).
class UnclaimDevice {
  const UnclaimDevice(this._repo);
  final DevicesRepository _repo;

  Future<Result<void>> call(Device device) =>
      _repo.unclaim(deviceId: device.id);
}

class SetThresholds {
  const SetThresholds(this._repo);
  final DevicesRepository _repo;

  Future<Result<Device>> call({
    required String deviceId,
    required Thresholds thresholds,
  }) =>
      _repo.setThresholds(deviceId: deviceId, thresholds: thresholds);
}
