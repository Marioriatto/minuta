import 'package:colchon_minuta/core/errors/app_failure.dart';
import 'package:colchon_minuta/features/room/data/captures_remote_source.dart';
import 'package:colchon_minuta/features/room/data/captures_repository_impl.dart';
import 'package:colchon_minuta/features/room/domain/capture.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeCapturesRemote implements CapturesRemoteSource {
  _FakeCapturesRemote(this.rows, {this.urls, this.error});

  final List<Map<String, dynamic>> rows;
  final Map<String, String>? urls;
  final Object? error;
  final signedFor = <List<String>>[];
  int? lastLimit;

  @override
  Future<List<Map<String, dynamic>>> fetchRecent(
    String deviceId,
    int limit,
  ) async {
    lastLimit = limit;
    if (error != null) throw error!;
    return rows;
  }

  @override
  Future<Map<String, String>> signedUrls(
    List<String> paths,
    int expiresIn,
  ) async {
    signedFor.add(paths);
    return urls ?? {for (final p in paths) p: 'https://signed/$p'};
  }
}

Map<String, dynamic> _row(String id, String path, {int size = 1000}) => {
      'id': id,
      'storage_path': path,
      'size_bytes': size,
      'created_at': '2026-11-25T18:00:00.000+00:00',
    };

void main() {
  test('mapea las filas y pide las URLs firmadas en una sola llamada',
      () async {
    final remote = _FakeCapturesRemote([
      _row('c2', 'u/r1/2.jpg', size: 2048),
      _row('c1', 'u/r1/1.jpg'),
    ]);
    final result = await CapturesRepositoryImpl(remote).recent('r1');
    final list = result.when(ok: (l) => l, err: (_) => <Capture>[]);

    expect(list.map((c) => c.id), ['c2', 'c1']);
    expect(list.first.imageUrl, 'https://signed/u/r1/2.jpg');
    expect(list.first.sizeBytes, 2048);
    expect(list.first.createdAt, DateTime.utc(2026, 11, 25, 18));
    expect(remote.signedFor, [
      ['u/r1/2.jpg', 'u/r1/1.jpg'],
    ]);
    expect(remote.lastLimit, 30);
  });

  test('omite las fotos cuyo archivo ya no tiene URL', () async {
    final remote = _FakeCapturesRemote(
      [_row('c2', 'u/r1/2.jpg'), _row('c1', 'u/r1/1.jpg')],
      urls: {'u/r1/1.jpg': 'https://signed/1'},
    );
    final result = await CapturesRepositoryImpl(remote).recent('r1');
    expect(
      result.when(ok: (l) => l.map((c) => c.id).toList(), err: (_) => null),
      ['c1'],
    );
  });

  test('sin fotos devuelve una lista vacía', () async {
    final remote = _FakeCapturesRemote(const []);
    final result = await CapturesRepositoryImpl(remote).recent('r1');
    expect(result.when(ok: (l) => l, err: (_) => null), isEmpty);
  });

  test('un error de red se traduce a AppFailure', () async {
    final remote = _FakeCapturesRemote(
      const [],
      error: const NetworkFailure(),
    );
    final result = await CapturesRepositoryImpl(remote).recent('r1');
    expect(result.when(ok: (_) => null, err: (f) => f), isA<NetworkFailure>());
  });
}
