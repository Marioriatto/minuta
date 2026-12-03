import '../../../core/errors/result.dart';
import '../../../core/errors/run_catching.dart';
import '../domain/device.dart';
import '../domain/devices_repository.dart';
import '../domain/lights_settings.dart';
import '../domain/thresholds.dart';
import 'device_mapper.dart';
import 'devices_remote_source.dart';

class DevicesRepositoryImpl implements DevicesRepository {
  DevicesRepositoryImpl(this._remote);

  final DevicesRemoteSource _remote;

  @override
  Future<Result<List<Device>>> list() => runCatching(() async {
        final rows = await _remote.fetchAll();
        return rows.map(DeviceMapper.fromRow).toList();
      });

  @override
  Stream<List<Device>> watch() =>
      _remote.stream().map((rows) => rows.map(DeviceMapper.fromRow).toList());

  @override
  Future<Result<Device>> claim({required String code, String? name}) =>
      runCatching(
        () async => DeviceMapper.fromRow(
          await _remote.claim(code: code, name: name),
        ),
      );

  @override
  Future<Result<Device>> setLights(LightsChange change) => runCatching(
        () async => DeviceMapper.fromRow(
          await _remote.setLights(
            deviceId: change.deviceId,
            on: change.on,
            brightness: change.brightness,
            speed: change.speed,
            minutes: change.minutes,
            keepTimer: change.keepTimer,
          ),
        ),
      );

  @override
  Future<Result<Device>> setThresholds({
    required String deviceId,
    required Thresholds thresholds,
  }) =>
      runCatching(
        () async => DeviceMapper.fromRow(
          await _remote.setThresholds(
            deviceId: deviceId,
            tempMin: thresholds.tempMin,
            tempMax: thresholds.tempMax,
            humMin: thresholds.humMin,
            humMax: thresholds.humMax,
          ),
        ),
      );

  @override
  Future<Result<void>> buzz({
    required String deviceId,
    required int milliseconds,
  }) =>
      runCatching<void>(
        () => _remote.sendCommand(
          deviceId: deviceId,
          command: 'buzz',
          params: {'ms': milliseconds},
        ),
      );

  @override
  Future<Result<void>> feed({
    required String deviceId,
    required int angle,
    required int seconds,
  }) =>
      runCatching<void>(
        () => _remote.sendCommand(
          deviceId: deviceId,
          command: 'feed',
          params: {'angle': angle, 'seconds': seconds},
        ),
      );

  @override
  Future<Result<void>> playToy({
    required String deviceId,
    required int seconds,
  }) =>
      runCatching<void>(
        () => _remote.sendCommand(
          deviceId: deviceId,
          command: 'play',
          params: {'seconds': seconds},
        ),
      );

  @override
  Future<Result<void>> stopToy({required String deviceId}) => runCatching<void>(
        () => _remote.sendCommand(deviceId: deviceId, command: 'stop'),
      );

  @override
  Future<Result<void>> snapshot({required String deviceId}) =>
      runCatching<void>(
        () => _remote.sendCommand(deviceId: deviceId, command: 'snapshot'),
      );

  @override
  Future<Result<void>> tare({required String deviceId}) => runCatching<void>(
        () => _remote.sendCommand(deviceId: deviceId, command: 'tare'),
      );

  @override
  Future<Result<Device>> resetConfig({required String deviceId}) => runCatching(
        () async => DeviceMapper.fromRow(
          await _remote.resetConfig(deviceId: deviceId),
        ),
      );

  @override
  Future<Result<void>> unclaim({required String deviceId}) =>
      runCatching<void>(() => _remote.unclaim(deviceId: deviceId));
}
