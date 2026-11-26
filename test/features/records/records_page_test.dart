import 'package:colchon_minuta/core/errors/result.dart';
import 'package:colchon_minuta/features/dashboard/domain/dashboard_models.dart';
import 'package:colchon_minuta/features/records/domain/records_models.dart';
import 'package:colchon_minuta/features/records/presentation/records_page.dart';
import 'package:colchon_minuta/features/records/records_providers.dart';
import 'package:colchon_minuta/l10n/generated/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repo implements RecordsRepository {
  _Repo({this.weights = const []});
  final List<HourlyRecord> weights;

  @override
  Future<Result<RecordsBatch<HourlyRecord>>> hourly({
    required DashboardMetric metric,
    required String? babyId,
    required int offset,
    required int limit,
  }) async =>
      Ok(
        RecordsBatch(
          metric == DashboardMetric.weight ? weights : const <HourlyRecord>[],
          hasMore: false,
        ),
      );

  @override
  Future<Result<RecordsBatch<ActivityEvent>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  }) async =>
      Ok(
        RecordsBatch(
          [
            ActivityEvent(
              id: 'e1',
              type: 'feeding_started',
              occurredAt: DateTime.now().toUtc(),
            ),
          ],
          hasMore: false,
        ),
      );
}

Widget _host(RecordsRepository repo) => ProviderScope(
      overrides: [
        recordsRepositoryProvider.overrideWithValue(repo),
        recordsScopeProvider.overrideWithValue(
          const RecordsScope(signedIn: true, babyId: 'b1'),
        ),
      ],
      child: const MaterialApp(
        locale: Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RecordsPage(),
      ),
    );

void main() {
  testWidgets('peso por hora: encabezado de día, valor y mín/máx',
      (tester) async {
    final now = DateTime.now();
    final repo = _Repo(
      weights: [
        HourlyRecord(
          id: 'h1',
          metric: DashboardMetric.weight,
          bucketStart: DateTime(now.year, now.month, now.day, 0).toUtc(),
          average: 5.84,
          min: 5.8,
          max: 5.9,
          samples: 360,
        ),
      ],
    );
    await tester.pumpWidget(_host(repo));
    await tester.pumpAndSettle();

    for (final tab in ['Peso', 'Temperatura', 'Humedad', 'Eventos']) {
      expect(find.text(tab), findsOneWidget);
    }
    expect(find.text('Hoy'), findsOneWidget);
    expect(find.text('5,84 kg'), findsOneWidget);
    expect(find.text('mín 5,80 kg · máx 5,90 kg'), findsOneWidget);
    expect(find.text('No hay más registros'), findsOneWidget);
  });

  testWidgets('sin datos muestra el estado vacío de cada pestaña',
      (tester) async {
    await tester.pumpWidget(_host(_Repo()));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Aún no hay registros de peso. Aparecen cuando el colchón envía datos.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Eventos'));
    await tester.pumpAndSettle();
    expect(find.text('Inició la alimentación'), findsOneWidget);
  });

  test('formatMetric usa la unidad y los decimales de cada métrica', () {
    expect(formatMetric(DashboardMetric.weight, 5.836), '5,84 kg');
    expect(formatMetric(DashboardMetric.temperature, 24.26), '24,3 °C');
    expect(formatMetric(DashboardMetric.humidity, 50), '50,0 %');
  });
}
