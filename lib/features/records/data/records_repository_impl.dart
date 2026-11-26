import '../../../core/errors/result.dart';
import '../../../core/errors/run_catching.dart';
import '../../dashboard/domain/dashboard_models.dart';
import '../domain/records_models.dart';
import 'records_remote_source.dart';

class RecordsRepositoryImpl implements RecordsRepository {
  RecordsRepositoryImpl(this._remote);

  final RecordsRemoteSource _remote;

  @override
  Future<Result<RecordsBatch<HourlyRecord>>> hourly({
    required DashboardMetric metric,
    required String? babyId,
    required int offset,
    required int limit,
  }) =>
      runCatching(() async {
        final rows = await _remote.hourly(
          metric: metric.code,
          babyId: babyId,
          offset: offset,
          limit: limit,
        );
        return RecordsBatch(
          [
            for (final row in rows)
              if (_hourly(row, metric) case final r?) r,
          ],
          hasMore: rows.length >= limit,
        );
      });

  @override
  Future<Result<RecordsBatch<ActivityEvent>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  }) =>
      runCatching(() async {
        final rows =
            await _remote.events(babyId: babyId, offset: offset, limit: limit);
        return RecordsBatch(
          [
            for (final row in rows)
              ActivityEvent(
                id: row['id'].toString(),
                type: row['type'] as String,
                description: row['description'] as String?,
                occurredAt:
                    DateTime.parse(row['occurred_at'] as String).toUtc(),
              ),
          ],
          hasMore: rows.length >= limit,
        );
      });

  /// Filas incompletas se ignoran (no rompen la lista).
  static HourlyRecord? _hourly(Map<String, dynamic> row, DashboardMetric m) {
    final start = row['bucket_start'];
    final avg = row['avg_value'];
    if (start is! String || avg is! num) return null;
    final min = row['min_value'];
    final max = row['max_value'];
    return HourlyRecord(
      id: row['id'].toString(),
      metric: m,
      bucketStart: DateTime.parse(start).toUtc(),
      average: avg.toDouble(),
      min: min is num ? min.toDouble() : avg.toDouble(),
      max: max is num ? max.toDouble() : avg.toDouble(),
      samples: (row['samples'] as num?)?.toInt() ?? 0,
    );
  }
}
