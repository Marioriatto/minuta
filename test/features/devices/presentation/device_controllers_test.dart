import 'dart:async';

import 'package:colchon_minuta/core/errors/app_failure.dart';
import 'package:colchon_minuta/features/devices/devices_providers.dart';
import 'package:colchon_minuta/features/devices/domain/device.dart';
import 'package:colchon_minuta/features/devices/domain/device_code.dart';
import 'package:colchon_minuta/features/devices/domain/lights_settings.dart';
import 'package:colchon_minuta/features/devices/domain/thresholds.dart';
import 'package:colchon_minuta/features/devices/presentation/controllers/claim_device_controller.dart';
import 'package:colchon_minuta/features/devices/presentation/controllers/device_actions_controller.dart';
import 'package:colchon_minuta/features/devices/presentation/controllers/device_admin_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_devices.dart';

ProviderContainer _container(FakeDevicesRepository repo) {
  final c = ProviderContainer(
    overrides: [
      devicesRepositoryProvider.overrideWithValue(repo),
      devicesProvider.overrideWith(FakeDevicesNotifier.new),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

LightsChange _change(int brightness) => LightsChange(
      deviceId: 'd1',
      on: true,
      brightness: brightness,
      speed: 50,
    );

void main() {
  group('ClaimDeviceController', () {
    test('código vacío muestra error de campo sin llamar al servidor',
        () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c.read(claimDeviceControllerProvider.notifier).submit(code: '');
      final s = c.read(claimDeviceControllerProvider);
      expect(s.codeError, DeviceCodeError.empty);
      expect(repo.calls, isEmpty);
    });

    test('vincula con éxito', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c
          .read(claimDeviceControllerProvider.notifier)
          .submit(code: 'D05C-7563-7154-4754', name: 'Luces');
      final s = c.read(claimDeviceControllerProvider);
      expect(s.claimed, isNotNull);
      expect(s.failure, isNull);
      expect(repo.calls.single, startsWith('claim:D05C756371544754'));
    });

    test('un fallo del servidor queda en el estado', () async {
      final repo = FakeDevicesRepository()
        ..failWith = const InvalidDeviceCodeFailure();
      final c = _container(repo);
      await c
          .read(claimDeviceControllerProvider.notifier)
          .submit(code: 'D05C756371544754');
      final s = c.read(claimDeviceControllerProvider);
      expect(s.failure, isA<InvalidDeviceCodeFailure>());
      expect(s.claimed, isNull);
      expect(s.busy, isFalse);
    });
  });

  group('DeviceActionsController', () {
    test('guarda umbrales', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c.read(deviceActionsControllerProvider.notifier).setThresholds(
            deviceId: 'd1',
            thresholds: const Thresholds(tempMax: 26),
          );
      final s = c.read(deviceActionsControllerProvider);
      expect(s.done, DeviceActionDone.thresholds);
      expect(repo.calls.single, 'thresholds:d1:26.0');
    });

    test('un fallo de luces queda en el estado', () async {
      final repo = FakeDevicesRepository()..failWith = const NetworkFailure();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .setLights(_change(10));
      expect(
        c.read(deviceActionsControllerProvider).failure,
        isA<NetworkFailure>(),
      );
    });

    test('hacer sonar la cuna envía el pitido y avisa', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .buzz(makeDevice(id: 'c1', kind: DeviceKind.cradle));
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.buzz,
      );
      expect(repo.calls.single, 'buzz:c1:1000');
    });

    test('iniciar la alimentación encola el comando y avisa', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .feed(makeDevice(id: 'f1', kind: DeviceKind.feeder));
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.feed,
      );
      expect(repo.calls.single, 'feed:f1:90:5');
    });

    test('tarar el colchón envía el comando y avisa', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c.read(deviceActionsControllerProvider.notifier).tare(
            makeDevice(id: 'm1', kind: DeviceKind.mattress),
            detectionActive: false,
          );
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.tare,
      );
      expect(repo.calls.single, 'tare:m1');
    });

    test('iniciar y detener el juego del juguete avisan', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      final notifier = c.read(deviceActionsControllerProvider.notifier);
      final toy = makeDevice(id: 't1', kind: DeviceKind.toy);
      await notifier.playToy(toy, minutes: 2);
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.toyPlay,
      );
      await notifier.stopToy(toy);
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.toyStop,
      );
      expect(repo.calls, ['play:t1:120', 'stop:t1']);
    });

    test('una duración inválida queda como error de validación', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .playToy(makeDevice(id: 't1', kind: DeviceKind.toy), minutes: 7);
      expect(
        c.read(deviceActionsControllerProvider).failure,
        isA<ValidationFailure>(),
      );
      expect(repo.calls, isEmpty);
    });

    test('tomar foto encola el comando y avisa', () async {
      final repo = FakeDevicesRepository();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .snapshot(makeDevice(id: 'r1', kind: DeviceKind.room));
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.snapshot,
      );
      expect(repo.calls.single, 'snapshot:r1');
    });

    test('si la alimentación falla el error queda en el estado', () async {
      final repo = FakeDevicesRepository()..failWith = const NetworkFailure();
      final c = _container(repo);
      await c
          .read(deviceActionsControllerProvider.notifier)
          .feed(makeDevice(id: 'f1', kind: DeviceKind.feeder));
      expect(
        c.read(deviceActionsControllerProvider).failure,
        isA<NetworkFailure>(),
      );
    });

    test('mientras un cambio viaja solo se envía el más reciente', () async {
      final repo = FakeDevicesRepository()..gate = Completer<void>();
      final c = _container(repo);
      final notifier = c.read(deviceActionsControllerProvider.notifier);

      final first = notifier.setLights(_change(10));
      await Future<void>.delayed(Duration.zero);
      final second = notifier.setLights(_change(20));
      final third = notifier.setLights(_change(30));
      repo.gate!.complete();
      await Future.wait([first, second, third]);

      expect(repo.lightsChanges.map((l) => l.brightness), [10, 30]);
      expect(
        c.read(deviceActionsControllerProvider).done,
        DeviceActionDone.lights,
      );
    });
  });

  group('DeviceAdminController', () {
    ProviderContainer withDevices(
      FakeDevicesRepository repo,
      List<Device> devices,
    ) {
      final c = ProviderContainer(
        overrides: [
          devicesRepositoryProvider.overrideWithValue(repo),
          devicesProvider.overrideWith(() => _FixedDevicesNotifier(devices)),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('restablecer aplica la configuración devuelta', () async {
      final lights = makeDevice(id: 'l1', config: const {'on': true});
      final repo = FakeDevicesRepository();
      final c = withDevices(repo, [lights]);
      await c.read(devicesProvider.future);

      await c.read(deviceAdminControllerProvider.notifier).resetConfig(lights);

      expect(c.read(deviceAdminControllerProvider).done, DeviceAdminDone.reset);
      expect(c.read(deviceByIdProvider('l1'))!.config, {'on': false});
      expect(repo.calls.single, 'reset:l1');
    });

    test('desvincular avisa y forget lo quita de la lista', () async {
      final cradle = makeDevice(id: 'c1', kind: DeviceKind.cradle);
      final repo = FakeDevicesRepository();
      final c = withDevices(repo, [cradle, makeDevice(id: 'l1')]);
      await c.read(devicesProvider.future);
      final notifier = c.read(deviceAdminControllerProvider.notifier);

      await notifier.unclaim(cradle);
      expect(
        c.read(deviceAdminControllerProvider).done,
        DeviceAdminDone.unclaimed,
      );
      // Sigue en la lista hasta que la pantalla navega y llama a forget.
      expect(c.read(deviceByIdProvider('c1')), isNotNull);

      notifier.forget('c1');
      expect(c.read(deviceByIdProvider('c1')), isNull);
      expect(c.read(deviceByIdProvider('l1')), isNotNull);
      expect(c.read(deviceAdminControllerProvider).done, isNull);
    });

    test('si desvincular falla el módulo se queda', () async {
      final cradle = makeDevice(id: 'c1', kind: DeviceKind.cradle);
      final repo = FakeDevicesRepository()..failWith = const NetworkFailure();
      final c = withDevices(repo, [cradle]);
      await c.read(devicesProvider.future);

      await c.read(deviceAdminControllerProvider.notifier).unclaim(cradle);

      expect(
        c.read(deviceAdminControllerProvider).failure,
        isA<NetworkFailure>(),
      );
      expect(c.read(deviceByIdProvider('c1')), isNotNull);
    });
  });
}

class _FixedDevicesNotifier extends DevicesNotifier {
  _FixedDevicesNotifier(this.devices);
  final List<Device> devices;

  @override
  Future<List<Device>> build() async => devices;
}
