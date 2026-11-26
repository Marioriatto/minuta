import 'package:supabase_flutter/supabase_flutter.dart' as sb;

/// Acceso crudo a `captures` y al bucket privado `captures` de Storage.
abstract interface class CapturesRemoteSource {
  /// Filas de `captures` del módulo (RLS: solo las del usuario).
  Future<List<Map<String, dynamic>>> fetchRecent(String deviceId, int limit);

  /// URL firmada por ruta de Storage, válida [expiresIn] segundos. La política
  /// `captures_owner_read` solo deja firmar las rutas del propio usuario.
  Future<Map<String, String>> signedUrls(List<String> paths, int expiresIn);
}

class SupabaseCapturesRemoteSource implements CapturesRemoteSource {
  SupabaseCapturesRemoteSource(this._client);

  final sb.SupabaseClient _client;
  static const bucket = 'captures';

  @override
  Future<List<Map<String, dynamic>>> fetchRecent(
    String deviceId,
    int limit,
  ) async {
    final rows = await _client
        .from('captures')
        .select('id, storage_path, size_bytes, created_at')
        .eq('device_id', deviceId)
        .order('created_at', ascending: false)
        .limit(limit);
    return List<Map<String, dynamic>>.from(rows);
  }

  @override
  Future<Map<String, String>> signedUrls(
    List<String> paths,
    int expiresIn,
  ) async {
    if (paths.isEmpty) return const {};
    final results = await _client.storage
        .from(bucket)
        .createSignedUrlsResult(paths, expiresIn);
    // Las rutas cuyo archivo ya no existe no vienen como éxito: se omiten.
    return {
      for (final s in results.whereType<sb.SignedUrlSuccess>())
        s.path: s.signedUrl,
    };
  }
}
