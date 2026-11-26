import 'package:colchon_minuta/features/devices/devices_providers.dart';
import 'package:colchon_minuta/features/devices/domain/device.dart';
import 'package:colchon_minuta/features/feeder/presentation/feeder_page.dart';
import 'package:colchon_minuta/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_devices.dart';

final _now = DateTime.utc(2026, 11, 26, 15);

class _Devices extends DevicesNotifier {
  _Devices(this.devices);
  final List<Device> devices;

  @override
  Future<List<Device>> build() async => devices;
}

Widget _host(FakeDevicesRepository repo) {
  final feeder = makeDevice(
    id: 'f1',
    kind: DeviceKind.feeder,
    name: 'Biberón',
    config: const {'angle': 60, 'seconds': 4},
    lastSeenAt: _now.subtract(const Duration(seconds: 5)),
  );
  return ProviderScope(
    overrides: [
      devicesRepositoryProvider.overrideWithValue(repo),
      devicesProvider.overrideWith(() => _Devices([feeder])),
      nowProvider.overrideWith((ref) => Stream.value(_now)),
    ],
    child: const MaterialApp(
      locale: Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: FeederPage(deviceId: 'f1'),
    ),
  );
}

void main() {
  testWidgets('cancelar la confirmación no mueve el servo', (tester) async {
    final repo = FakeDevicesRepository();
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Iniciar alimentación'));
    await tester.pumpAndSettle();
    expect(
      find.text('El biberón se inclinará 60° durante 4 s.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty);
  });

  testWidgets('al confirmar muestra "Alimentando…" y luego se reactiva',
      (tester) async {
    final repo = FakeDevicesRepository();
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Iniciar alimentación'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Iniciar'));
    await tester.pump();
    await tester.pump();

    expect(repo.calls, ['feed:f1:60:4']);
    expect(find.text('Alimentando…'), findsOneWidget);

    // 3 s de espera del puente + 4 s de servo.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Alimentando…'), findsNothing);
    expect(find.text('Iniciar alimentación'), findsOneWidget);
  });
}
