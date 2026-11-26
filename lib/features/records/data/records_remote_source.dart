import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Lectura cruda de `readings_hourly` y `events` (RLS: solo las del usuario).
abstract interface class RecordsRemoteSource {
  Future<List<Map<String, dynamic>>> hourly({
    required String metric,
    required String? babyId,
    required int offset,
    required int limit,
  });

  Future<List<Map<String, dynamic>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  });
}

class SupabaseRecordsRemoteSource implements RecordsRemoteSource {
  SupabaseRecordsRemoteSource(this._client);

  final sb.SupabaseClient _client;

  @override
  Future<List<Map<String, dynamic>>> hourly({
    required String metric,
    required String? babyId,
    required int offset,
    required int limit,
  }) async {
    var query = _client
        .from('readings_hourly')
        .select('id, metric, bucket_start, avg_value, min_value, max_value, '
            'samples')
        .eq('metric', metric);
    if (babyId != null) query = query.eq('baby_id', babyId);
    final rows = await query
        .order('bucket_start', ascending: false)
        .range(offset, offset + limit - 1);
    return List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<List<Map<String, dynamic>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  }) async {
    var query =
        _client.from('events').select('id, type, description, occurred_at');
    // Mismo criterio que la actividad de Inicio.
    query = babyId == null
        ? query.isFilter('baby_id', null)
        : query.or('baby_id.eq.$babyId,baby_id.is.null');
    final rows = await query
        .order('occurred_at', ascending: false)
        .range(offset, offset + limit - 1);
    return List<Map<String, dynamic>>.from(rows);
  }
}
