import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/supabase/supabase_bootstrap.dart';
import '../auth/auth_providers.dart';
import '../babies/babies_providers.dart';
import 'data/records_remote_source.dart';
import 'data/records_repository_impl.dart';
import 'domain/records_models.dart';

/// Punto de composición de la feature (única conexión datos ↔ dominio).

final recordsRemoteProvider = Provider<RecordsRemoteSource>(
  (ref) => SupabaseRecordsRemoteSource(ref.watch(supabaseClientProvider)),
);

final recordsRepositoryProvider = Provider<RecordsRepository>(
  (ref) => RecordsRepositoryImpl(ref.watch(recordsRemoteProvider)),
);

/// De quién son los registros: sin sesión no se consulta nada; al cambiar de
/// usuario o de bebé activo las listas empiezan de nuevo.
class RecordsScope {
  const RecordsScope({required this.signedIn, this.babyId});
  final bool signedIn;
  final String? babyId;

  @override
  bool operator ==(Object other) =>
      other is RecordsScope &&
      other.signedIn == signedIn &&
      other.babyId == babyId;

  @override
  int get hashCode => Object.hash(signedIn, babyId);
}

final recordsScopeProvider = Provider<RecordsScope>((ref) {
  final userId =
      ref.watch(authSnapshotProvider.select((s) => s.value?.user?.id));
  return RecordsScope(
    signedIn: userId != null,
    babyId: ref.watch(activeBabyProvider.select((b) => b?.id)),
  );
});
