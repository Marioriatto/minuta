import '../../../core/errors/result.dart';
import '../../../core/errors/run_catching.dart';
import '../domain/capture.dart';
import 'captures_remote_source.dart';

class CapturesRepositoryImpl implements CapturesRepository {
  CapturesRepositoryImpl(this._remote);

  final CapturesRemoteSource _remote;

  /// Las URLs duran 1 h: de sobra para mirar la galería. Al recargar se piden
  /// nuevas.
  static const urlSeconds = 3600;

  @override
  Future<Result<List<Capture>>> recent(String deviceId, {int limit = 30}) =>
      runCatching(() async {
        final rows = await _remote.fetchRecent(deviceId, limit);
        final paths = [for (final r in rows) r['storage_path'] as String];
        final urls = await _remote.signedUrls(paths, urlSeconds);
        return [
          for (final r in rows)
            // Si el archivo ya no existe (limpieza pendiente) no hay URL: se omite.
            if (urls[r['storage_path']] case final url?)
              Capture(
                id: r['id'] as String,
                createdAt: DateTime.parse(r['created_at'] as String),
                sizeBytes: (r['size_bytes'] as num?)?.toInt() ?? 0,
                imageUrl: url,
              ),
        ];
      });
}
