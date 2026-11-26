import 'package:colchon_minuta/core/errors/app_failure.dart';
import 'package:colchon_minuta/core/errors/result.dart';
import 'package:colchon_minuta/features/dashboard/domain/dashboard_models.dart';
import 'package:colchon_minuta/features/records/data/records_remote_source.dart';
import 'package:colchon_minuta/features/records/data/records_repository_impl.dart';
import 'package:colchon_minuta/features/records/domain/records_models.dart';
import 'package:colchon_minuta/features/records/presentation/controllers/records_controllers.dart';
import 'package:colchon_minuta/features/records/records_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// ------------------------------------------------------------------ dobles --

class _FakeRemote implements RecordsRemoteSource {
  _FakeRemote({this.hourlyRows = const [], this.eventRows = const []});

  final List<Map<String, dynamic>> hourlyRows;
  final List<Map<String, dynamic>> eventRows;
  final calls = <String>[];

  @override
  Future<List<Map<String, dynamic>>> hourly({
    required String metric,
    required String? babyId,
    required int offset,
    required int limit,
  }) async {
    calls.add('hourly:$metric:$babyId:$offset:$limit');
    return hourlyRows;
  }

  @override
  Future<List<Map<String, dynamic>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  }) async {
    calls.add('events:$babyId:$offset:$limit');
    return eventRows;
  }
}

HourlyRecord _rec(String id, DateTime at, [double v = 5.8]) => HourlyRecord(
      id: id,
      metric: DashboardMetric.weight,
      bucketStart: at,
      average: v,
      min: v,
      max: v,
      samples: 6,
    );

/// Repositorio en memoria con N registros por hora, del más nuevo al más viejo.
class _FakeRepo implements RecordsRepository {
  _FakeRepo(this.total);

  final int total;
  int? failOnOffset;
  final offsets = <int>[];
  final babies = <String?>[];

  @override
  Future<Result<RecordsBatch<HourlyRecord>>> hourly({
    required DashboardMetric metric,
    required String? babyId,
    required int offset,
    required int limit,
  }) async {
    offsets.add(offset);
    babies.add(babyId);
    if (failOnOffset == offset) return const Err(NetworkFailure());
    final start = DateTime.utc(2026, 11, 25, 23);
    final end = (offset + limit).clamp(0, total);
    final items = [
      for (var i = offset; i < end; i++)
        _rec('h$i', start.subtract(Duration(hours: i))),
    ];
    return Ok(RecordsBatch(items, hasMore: end < total));
  }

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
              occurredAt: DateTime.utc(2026, 11, 25, 18),
            ),
          ],
          hasMore: false,
        ),
      );
}

ProviderContainer _container(
  RecordsRepository repo, {
  RecordsScope scope = const RecordsScope(signedIn: true, babyId: 'b1'),
}) {
  final c = ProviderContainer(
    overrides: [
      recordsRepositoryProvider.overrideWithValue(repo),
      recordsScopeProvider.overrideWithValue(scope),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

// ------------------------------------------------------------------ pruebas --

void main() {
  group('RecordsRules', () {
    test('agrupa por día local respetando el orden', () {
      final items = [
        DateTime(2026, 11, 25, 20),
        DateTime(2026, 11, 25, 9),
        DateTime(2026, 11, 24, 23),
      ];
      final groups = RecordsRules.groupByDay(items, (d) => d);
      expect(groups.map((g) => g.day), [
        DateTime(2026, 11, 25),
        DateTime(2026, 11, 24),
      ]);
      expect(groups.first.items.length, 2);
    });

    test('append no repite filas que ya estaban', () {
      final merged = RecordsRules.append(['a', 'b'], ['b', 'c'], (s) => s);
      expect(merged, ['a', 'b', 'c']);
    });
  });

  group('RecordsRepositoryImpl', () {
    test('mapea las horas, usa el promedio si falta mín/máx y calcula hasMore',
        () async {
      final remote = _FakeRemote(
        hourlyRows: [
          {
            'id': 7,
            'metric': 'temperature',
            'bucket_start': '2026-11-25T18:00:00+00:00',
            'avg_value': 24.3,
            'min_value': 24.0,
            'max_value': 24.9,
            'samples': 360,
          },
          {
            'id': 8,
            'metric': 'temperature',
            'bucket_start': '2026-11-25T17:00:00+00:00',
            'avg_value': 23,
          },
          {'id': 9, 'bucket_start': null, 'avg_value': 1},
        ],
      );
      final r = await RecordsRepositoryImpl(remote).hourly(
        metric: DashboardMetric.temperature,
        babyId: 'b1',
        offset: 50,
        limit: 3,
      );
      final page = r.when(ok: (p) => p, err: (_) => null)!;
      expect(page.items.map((h) => h.id), ['7', '8']);
      expect(page.items.first.max, 24.9);
      expect(page.items.last.min, 23.0);
      expect(page.hasMore, isTrue); // vinieron 3 filas de 3 pedidas
      expect(remote.calls.single, 'hourly:temperature:b1:50:3');
    });

    test('eventos: página incompleta = no hay más', () async {
      final remote = _FakeRemote(
        eventRows: [
          {
            'id': 1,
            'type': 'movement_detected',
            'description': null,
            'occurred_at': '2026-11-25T18:00:00+00:00',
          },
        ],
      );
      final r = await RecordsRepositoryImpl(remote)
          .events(babyId: null, offset: 0, limit: 50);
      final page = r.when(ok: (p) => p, err: (_) => null)!;
      expect(page.items.single.category, ActivityCategory.mattress);
      expect(page.hasMore, isFalse);
    });
  });

  group('HourlyRecordsNotifier', () {
    test('carga 50, luego el resto, y deja de pedir al terminar', () async {
      final repo = _FakeRepo(70);
      final c = _container(repo);
      final provider = hourlyRecordsProvider(DashboardMetric.weight);

      final first = await c.read(provider.future);
      expect(first.items.length, 50);
      expect(first.hasMore, isTrue);

      await c.read(provider.notifier).loadMore();
      final second = c.read(provider).value!;
      expect(second.items.length, 70);
      expect(second.hasMore, isFalse);

      await c.read(provider.notifier).loadMore(); // no pide nada más
      expect(repo.offsets, [0, 50]);
      expect(repo.babies, everyElement('b1'));
    });

    test('si falla la siguiente página se conserva lo cargado', () async {
      final repo = _FakeRepo(120)..failOnOffset = 50;
      final c = _container(repo);
      final provider = hourlyRecordsProvider(DashboardMetric.weight);
      await c.read(provider.future);

      await c.read(provider.notifier).loadMore();
      final s = c.read(provider).value!;
      expect(s.items.length, 50);
      expect(s.moreFailure, isA<NetworkFailure>());
      expect(s.loadingMore, isFalse);
    });

    test('sin sesión no consulta nada', () async {
      final repo = _FakeRepo(10);
      final c = _container(repo, scope: const RecordsScope(signedIn: false));
      final s =
          await c.read(hourlyRecordsProvider(DashboardMetric.weight).future);
      expect(s.items, isEmpty);
      expect(repo.offsets, isEmpty);
    });
  });

  test('EventRecordsNotifier carga los eventos del perfil', () async {
    final c = _container(_FakeRepo(0));
    final s = await c.read(eventRecordsProvider.future);
    expect(s.items.single.type, 'feeding_started');
    expect(s.hasMore, isFalse);
  });
}
