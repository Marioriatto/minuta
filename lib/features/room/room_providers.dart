import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_bootstrap.dart';
import 'data/captures_remote_source.dart';
import 'data/captures_repository_impl.dart';
import 'domain/capture.dart';

/// Punto de composición de la feature habitación (única conexión datos ↔ dominio).

final capturesRemoteProvider = Provider<CapturesRemoteSource>(
  (ref) => SupabaseCapturesRemoteSource(ref.watch(supabaseClientProvider)),
);

final capturesRepositoryProvider = Provider<CapturesRepository>(
  (ref) => CapturesRepositoryImpl(ref.watch(capturesRemoteProvider)),
);

/// Galería de un módulo de habitación. Se recarga con `ref.invalidate`.
final capturesProvider =
    FutureProvider.family<List<Capture>, String>((ref, deviceId) async {
  final result = await ref.watch(capturesRepositoryProvider).recent(deviceId);
  return result.when(ok: (list) => list, err: (failure) => throw failure);
});
