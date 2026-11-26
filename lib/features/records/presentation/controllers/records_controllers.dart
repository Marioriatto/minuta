import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/errors/app_failure.dart';
import '../../../../core/errors/result.dart';
import '../../../dashboard/domain/dashboard_models.dart';
import '../../domain/records_models.dart';
import '../../records_providers.dart';

/// Lista paginada: lo cargado, si quedan más y el estado de "cargar más".
@immutable
class RecordsFeedState<T> {
  const RecordsFeedState({
    this.items = const [],
    this.hasMore = false,
    this.loadingMore = false,
    this.moreFailure,
  });

  final List<T> items;
  final bool hasMore;
  final bool loadingMore;

  /// Falló la carga de la siguiente página (la lista ya cargada se conserva).
  final AppFailure? moreFailure;

  RecordsFeedState<T> copyWith({
    List<T>? items,
    bool? hasMore,
    bool? loadingMore,
    AppFailure? moreFailure,
  }) =>
      RecordsFeedState(
        items: items ?? this.items,
        hasMore: hasMore ?? this.hasMore,
        loadingMore: loadingMore ?? this.loadingMore,
        moreFailure: moreFailure,
      );
}

/// Lógica común de paginación (50 en 50, sin repetir filas).
mixin _Paged<T> {
  bool _disposed = false;

  Future<Result<RecordsBatch<T>>> fetch(int offset);
  String idOf(T item);

  Future<RecordsFeedState<T>> firstPage() async {
    final result = await fetch(0);
    return result.when(
      ok: (page) => RecordsFeedState(items: page.items, hasMore: page.hasMore),
      err: (failure) => throw failure,
    );
  }

  Future<void> nextPage(
    RecordsFeedState<T>? current,
    void Function(RecordsFeedState<T>) emit,
  ) async {
    if (current == null || !current.hasMore || current.loadingMore) return;
    emit(current.copyWith(loadingMore: true));
    final result = await fetch(current.items.length);
    if (_disposed) return;
    emit(
      result.when(
        ok: (page) => current.copyWith(
          items: RecordsRules.append(current.items, page.items, idOf),
          hasMore: page.hasMore,
          loadingMore: false,
        ),
        err: (failure) =>
            current.copyWith(loadingMore: false, moreFailure: failure),
      ),
    );
  }
}

/// Peso, temperatura o humedad por hora del perfil activo.
class HourlyRecordsNotifier extends AutoDisposeFamilyAsyncNotifier<
    RecordsFeedState<HourlyRecord>, DashboardMetric> with _Paged<HourlyRecord> {
  late RecordsScope _scope;

  @override
  Future<RecordsFeedState<HourlyRecord>> build(DashboardMetric metric) async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    _scope = ref.watch(recordsScopeProvider);
    if (!_scope.signedIn) return const RecordsFeedState();
    return firstPage();
  }

  @override
  Future<Result<RecordsBatch<HourlyRecord>>> fetch(int offset) =>
      ref.read(recordsRepositoryProvider).hourly(
            metric: arg,
            babyId: _scope.babyId,
            offset: offset,
            limit: RecordsRules.pageSize,
          );

  @override
  String idOf(HourlyRecord item) => item.id;

  Future<void> loadMore() => nextPage(state.value, (s) => state = AsyncData(s));
}

final hourlyRecordsProvider = AsyncNotifierProvider.autoDispose.family<
    HourlyRecordsNotifier,
    RecordsFeedState<HourlyRecord>,
    DashboardMetric>(HourlyRecordsNotifier.new);

/// Eventos del perfil activo.
class EventRecordsNotifier
    extends AutoDisposeAsyncNotifier<RecordsFeedState<ActivityEvent>>
    with _Paged<ActivityEvent> {
  late RecordsScope _scope;

  @override
  Future<RecordsFeedState<ActivityEvent>> build() async {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    _scope = ref.watch(recordsScopeProvider);
    if (!_scope.signedIn) return const RecordsFeedState();
    return firstPage();
  }

  @override
  Future<Result<RecordsBatch<ActivityEvent>>> fetch(int offset) =>
      ref.read(recordsRepositoryProvider).events(
            babyId: _scope.babyId,
            offset: offset,
            limit: RecordsRules.pageSize,
          );

  @override
  String idOf(ActivityEvent item) => item.id;

  Future<void> loadMore() => nextPage(state.value, (s) => state = AsyncData(s));
}

final eventRecordsProvider = AsyncNotifierProvider.autoDispose<
    EventRecordsNotifier,
    RecordsFeedState<ActivityEvent>>(EventRecordsNotifier.new);
