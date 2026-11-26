import '../../../core/errors/result.dart';
import '../../dashboard/domain/dashboard_models.dart';

/// Registros del bebé (RF-10, APP-005): historial por tipo, por páginas.

/// Promedio, mínimo y máximo de una métrica en una hora (`readings_hourly`).
class HourlyRecord {
  const HourlyRecord({
    required this.id,
    required this.metric,
    required this.bucketStart,
    required this.average,
    required this.min,
    required this.max,
    required this.samples,
  });

  final String id;
  final DashboardMetric metric;
  final DateTime bucketStart;
  final double average;
  final double min;
  final double max;
  final int samples;
}

/// Una página de resultados. [hasMore] es falso cuando la página vino incompleta.
class RecordsBatch<T> {
  const RecordsBatch(this.items, {required this.hasMore});
  final List<T> items;
  final bool hasMore;
}

abstract interface class RecordsRepository {
  /// Horas de [metric], de la más nueva a la más vieja, saltando [offset] filas.
  /// Con [babyId] solo las del perfil activo.
  Future<Result<RecordsBatch<HourlyRecord>>> hourly({
    required DashboardMetric metric,
    required String? babyId,
    required int offset,
    required int limit,
  });

  /// Eventos del perfil activo (y los que no tienen bebé, como en Inicio).
  Future<Result<RecordsBatch<ActivityEvent>>> events({
    required String? babyId,
    required int offset,
    required int limit,
  });
}

/// Un día con sus filas, para los encabezados "Hoy", "Ayer", "23 nov".
class DayGroup<T> {
  const DayGroup(this.day, this.items);

  /// Medianoche local del día.
  final DateTime day;
  final List<T> items;
}

abstract final class RecordsRules {
  static const pageSize = 50;

  /// Agrupa por día local respetando el orden de entrada (ya viene del más
  /// nuevo al más viejo).
  static List<DayGroup<T>> groupByDay<T>(
    Iterable<T> items,
    DateTime Function(T) at,
  ) {
    final groups = <DayGroup<T>>[];
    for (final item in items) {
      final local = at(item).toLocal();
      final day = DateTime(local.year, local.month, local.day);
      if (groups.isEmpty || groups.last.day != day) {
        groups.add(DayGroup(day, [item]));
      } else {
        groups.last.items.add(item);
      }
    }
    return groups;
  }

  /// Une una página nueva a lo ya cargado sin repetir filas: si llegaron datos
  /// nuevos entre una página y otra, la paginación por posición puede repetir.
  static List<T> append<T>(
    List<T> current,
    List<T> page,
    String Function(T) id,
  ) {
    final seen = {for (final c in current) id(c)};
    return [...current, ...page.where((p) => seen.add(id(p)))];
  }
}
