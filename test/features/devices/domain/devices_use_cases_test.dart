import 'package:colchon_minuta/core/errors/app_failure.dart';
import 'package:colchon_minuta/core/errors/result.dart';
import 'package:colchon_minuta/features/devices/domain/device.dart';
import 'package:colchon_minuta/features/devices/domain/devices_use_cases.dart';
import 'package:colchon_minuta/features/devices/domain/feeder_settings.dart';
import 'package:colchon_minuta/features/devices/domain/lights_settings.dart';
import 'package:colchon_minuta/features/devices/domain/toy_settings.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_devices.dart';

void main() {
  group('BuzzCradle', () {
    test('solo la cuna puede sonar y con duración válida', () async {
      final repo = FakeDevicesRepository();
      final buzz = BuzzCradle(repo);
      final lights = makeDevice(kind: DeviceKind.lights);
      final cradle = makeDevice(id: 'c1', kind: DeviceKind.cradle);

      Object? failureOf(Result<void> r) =>
          r.when(ok: (_) => null, err: (f) => f);

      expect(failureOf(await buzz(lights)), isA<ValidationFailure>());
      expect(
        failureOf(await buzz(cradle, milliseconds: 10)),
        isA<ValidationFailure>(),
      );
      expect(
        failureOf(await buzz(cradle, milliseconds: 9000)),
        isA<ValidationFailure>(),
      );
      expect(repo.calls, isEmpty);

      expect(failureOf(await buzz(cradle)), isNull);
      expect(repo.calls, ['buzz:c1:1000']);
    });
  });

  group('StartFeeding', () {
    Object? failureOf(Result<void> r) => r.when(ok: (_) => null, err: (f) => f);

    test('solo el módulo de alimentación puede iniciar', () async {
      final repo = FakeDevicesRepository();
      final cradle = makeDevice(kind: DeviceKind.cradle);
      expect(
        failureOf(await StartFeeding(repo)(cradle)),
        isA<ValidationFailure>(),
      );
      expect(repo.calls, isEmpty);
    });

    test('usa el ángulo y la duración de la configuración', () async {
      final repo = FakeDevicesRepository();
      final feeder = makeDevice(
        id: 'f1',
        kind: DeviceKind.feeder,
        config: {'angle': 120, 'seconds': 8},
      );
      expect(failureOf(await StartFeeding(repo)(feeder)), isNull);
      expect(repo.calls, ['feed:f1:120:8']);
    });

    test('sin configuración usa los valores de fábrica', () async {
      final repo = FakeDevicesRepository();
      await StartFeeding(repo)(makeDevice(id: 'f1', kind: DeviceKind.feeder));
      expect(repo.calls, ['feed:f1:90:5']);
    });
  });

  group('StartToyGame / StopToyGame', () {
    Object? failureOf(Result<void> r) => r.when(ok: (_) => null, err: (f) => f);

    test('solo el juguete y con una duración ofrecida', () async {
      final repo = FakeDevicesRepository();
      final feeder = makeDevice(kind: DeviceKind.feeder);
      final toy = makeDevice(id: 't1', kind: DeviceKind.toy);
      expect(
        failureOf(await StartToyGame(repo)(feeder, minutes: 2)),
        isA<ValidationFailure>(),
      );
      expect(
        failureOf(await StartToyGame(repo)(toy, minutes: 3)),
        isA<ValidationFailure>(),
      );
      expect(
        failureOf(await StopToyGame(repo)(feeder)),
        isA<ValidationFailure>(),
      );
      expect(repo.calls, isEmpty);
    });

    test('convierte los minutos a segundos y detiene', () async {
      final repo = FakeDevicesRepository();
      final toy = makeDevice(id: 't1', kind: DeviceKind.toy);
      expect(failureOf(await StartToyGame(repo)(toy, minutes: 5)), isNull);
      expect(failureOf(await StopToyGame(repo)(toy)), isNull);
      expect(repo.calls, ['play:t1:300', 'stop:t1']);
    });
  });

  group('ToyStatus', () {
    test('lee playing y el último resultado', () {
      final s = ToyStatus.fromReportedState(
        {'playing': true, 'last_hits': 14, 'last_misses': 2},
      );
      expect(s.playing, isTrue);
      expect(s.hasResult, isTrue);
      expect((s.lastHits, s.lastMisses), (14, 2));
    });

    test('sin datos o con datos incompletos no hay resultado', () {
      expect(ToyStatus.fromReportedState(const {}).playing, isFalse);
      expect(ToyStatus.fromReportedState(const {}).hasResult, isFalse);
      final partial = ToyStatus.fromReportedState(
        {'playing': 'sí', 'last_hits': 3, 'last_misses': -1},
      );
      expect(partial.playing, isFalse);
      expect(partial.hasResult, isFalse);
    });

    test('las duraciones ofrecidas incluyen la de fábrica', () {
      expect(ToyRules.isValidMinutes(ToyRules.defaultMinutes), isTrue);
      expect(ToyRules.durationsMinutes, [1, 2, 5, 10]);
    });
  });

  group('TakeSnapshot', () {
    test('solo la habitación puede tomar fotos', () async {
      final repo = FakeDevicesRepository();
      final feeder = makeDevice(kind: DeviceKind.feeder);
      final r1 = await TakeSnapshot(repo)(feeder);
      expect(r1.when(ok: (_) => null, err: (f) => f), isA<ValidationFailure>());
      expect(repo.calls, isEmpty);

      final room = makeDevice(id: 'r1', kind: DeviceKind.room);
      final r2 = await TakeSnapshot(repo)(room);
      expect(r2.when(ok: (_) => true, err: (_) => false), isTrue);
      expect(repo.calls, ['snapshot:r1']);
    });
  });

  group('TareMattress', () {
    test('solo el colchón y sin detección activa', () async {
      final repo = FakeDevicesRepository();
      final tare = TareMattress(repo);
      final mattress = makeDevice(id: 'm1', kind: DeviceKind.mattress);

      Object? failureOf(Result<void> r) =>
          r.when(ok: (_) => null, err: (f) => f);

      expect(
        failureOf(await tare(makeDevice(), detectionActive: false)),
        isA<ValidationFailure>(),
      );
      expect(
        failureOf(await tare(mattress, detectionActive: true)),
        isA<ValidationFailure>(),
      );
      expect(failureOf(await tare(mattress, detectionActive: false)), isNull);
      expect(repo.calls, ['tare:m1']);
    });
  });

  test('FeederRules.inProgressFor suma la espera del puente y la duración', () {
    expect(
      FeederRules.inProgressFor(const FeederSettings(seconds: 5)),
      const Duration(seconds: 8),
    );
  });

  group('ResetDeviceConfig', () {
    test('solo luces, cuna y alimentación tienen valores de fábrica', () async {
      final repo = FakeDevicesRepository();
      final reset = ResetDeviceConfig(repo);
      for (final kind in [DeviceKind.mattress, DeviceKind.room]) {
        final r = await reset(makeDevice(kind: kind));
        expect(
          r.when(ok: (_) => null, err: (f) => f),
          isA<ValidationFailure>(),
        );
      }
      for (final kind in [
        DeviceKind.lights,
        DeviceKind.cradle,
        DeviceKind.feeder,
      ]) {
        await reset(makeDevice(id: kind.name, kind: kind));
      }
      expect(repo.calls, ['reset:lights', 'reset:cradle', 'reset:feeder']);
    });
  });

  test('UnclaimDevice desvincula cualquier tipo de módulo', () async {
    final repo = FakeDevicesRepository();
    await UnclaimDevice(repo)(makeDevice(id: 'm1', kind: DeviceKind.mattress));
    expect(repo.calls.single, 'unclaim:m1');
  });

  group('FeederSettings', () {
    test('valores fuera de rango o con otro tipo vuelven al de fábrica', () {
      final s = FeederSettings.fromConfig({'angle': 500, 'seconds': 'x'});
      expect(s.angle, FeederRules.defaultAngle);
      expect(s.seconds, FeederRules.defaultSeconds);
    });

    test('acepta los límites y números con decimales', () {
      final s = FeederSettings.fromConfig({'angle': 180, 'seconds': 1.0});
      expect(s.angle, 180);
      expect(s.seconds, 1);
      expect(FeederRules.isValidAngle(FeederRules.minAngle - 1), isFalse);
      expect(FeederRules.isValidSeconds(FeederRules.maxSeconds + 1), isFalse);
    });
  });

  group('ClaimDevice', () {
    test('un código inválido no llega al servidor', () async {
      final repo = FakeDevicesRepository();
      final result = await ClaimDevice(repo)(code: 'ABC');
      expect(result, isA<Err<Device>>());
      expect((result as Err<Device>).failure, isA<ValidationFailure>());
      expect(repo.calls, isEmpty);
    });

    test('normaliza el código y recorta el nombre', () async {
      final repo = FakeDevicesRepository();
      await ClaimDevice(repo)(code: 'd05c-7563-7154-4754', name: '  Cuna  ');
      expect(repo.calls, ['claim:D05C756371544754:Cuna']);
    });

    test('un nombre vacío se envía como nulo', () async {
      final repo = FakeDevicesRepository();
      await ClaimDevice(repo)(code: 'D05C756371544754', name: '   ');
      expect(repo.calls, ['claim:D05C756371544754:null']);
    });
  });

  group('SetLights', () {
    LightsChange change({int brightness = 50, int speed = 50, int? minutes}) =>
        LightsChange(
          deviceId: 'd1',
          on: true,
          brightness: brightness,
          speed: speed,
          minutes: minutes,
        );

    test('rechaza valores fuera de rango sin llamar al servidor', () async {
      final repo = FakeDevicesRepository();
      final useCase = SetLights(repo);
      for (final bad in [
        change(brightness: 101),
        change(speed: -1),
        change(minutes: 0),
        change(minutes: 721),
      ]) {
        expect(await useCase(bad), isA<Err<Device>>());
      }
      expect(repo.lightsChanges, isEmpty);
    });

    test('envía un cambio válido', () async {
      final repo = FakeDevicesRepository();
      final result = await SetLights(repo)(change(minutes: 30));
      expect(result, isA<Ok<Device>>());
      expect(repo.lightsChanges.single.minutes, 30);
    });
  });
}
