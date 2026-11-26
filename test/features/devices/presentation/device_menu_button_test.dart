import 'package:colchon_minuta/core/router/app_routes.dart';
import 'package:colchon_minuta/features/devices/devices_providers.dart';
import 'package:colchon_minuta/features/devices/domain/device.dart';
import 'package:colchon_minuta/features/devices/presentation/widgets/device_menu_button.dart';
import 'package:colchon_minuta/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../../../support/fake_devices.dart';

class _Devices extends DevicesNotifier {
  _Devices(this.devices);
  final List<Device> devices;

  @override
  Future<List<Device>> build() async => devices;
}

/// Pantalla de módulo mínima con el menú en la barra, más Accesorios.
Widget _host(FakeDevicesRepository repo, Device device) {
  final router = GoRouter(
    initialLocation: '/module',
    routes: [
      GoRoute(
        path: AppRoutes.accessories,
        builder: (_, __) => const Scaffold(body: Text('ACCESORIOS')),
      ),
      GoRoute(
        path: '/module',
        builder: (_, __) => Scaffold(
          appBar: AppBar(actions: [DeviceMenuButton(device: device)]),
        ),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      devicesRepositoryProvider.overrideWithValue(repo),
      devicesProvider.overrideWith(() => _Devices([device])),
    ],
    child: MaterialApp.router(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    ),
  );
}

void main() {
  testWidgets('el colchón solo ofrece desvincular', (tester) async {
    final mattress = makeDevice(kind: DeviceKind.mattress, name: 'Colchón');
    await tester.pumpWidget(_host(FakeDevicesRepository(), mattress));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    expect(find.text('Restablecer valores de fábrica'), findsNothing);
    expect(find.text('Desvincular'), findsOneWidget);
  });

  testWidgets('restablecer pide confirmación y avisa', (tester) async {
    final repo = FakeDevicesRepository();
    await tester.pumpWidget(_host(repo, makeDevice(id: 'l1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restablecer valores de fábrica'));
    await tester.pumpAndSettle();
    expect(
      find.text('La configuración de Luces vuelve a la de fábrica.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Restablecer'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['reset:l1']);
    expect(find.text('Valores de fábrica restablecidos.'), findsOneWidget);
  });

  testWidgets('cancelar no desvincula', (tester) async {
    final repo = FakeDevicesRepository();
    await tester.pumpWidget(_host(repo, makeDevice(id: 'l1')));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desvincular'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(repo.calls, isEmpty);
  });

  testWidgets('desvincular confirma y vuelve a Accesorios', (tester) async {
    final repo = FakeDevicesRepository();
    final cradle = makeDevice(id: 'c1', kind: DeviceKind.cradle, name: 'Cuna');
    await tester.pumpWidget(_host(repo, cradle));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Más opciones'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Desvincular'));
    await tester.pumpAndSettle();
    expect(find.text('¿Desvincular Cuna?'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Desvincular'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['unclaim:c1']);
    expect(find.text('ACCESORIOS'), findsOneWidget);
    expect(find.text('Módulo desvinculado.'), findsOneWidget);
  });
}
