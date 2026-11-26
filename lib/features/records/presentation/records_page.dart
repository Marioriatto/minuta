import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/ui/failure_l10n.dart';
import '../../../core/ui/icon_badge.dart';
import '../../../core/ui/state_view.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../dashboard/domain/dashboard_models.dart';
import '../../dashboard/presentation/widgets/activity_formatters.dart';
import '../domain/records_models.dart';
import 'controllers/records_controllers.dart';

/// Pestaña Registros (RF-10, APP-005): historial del perfil activo por tipo,
/// agrupado por día y cargado de 50 en 50 al llegar al final.
class RecordsPage extends StatelessWidget {
  const RecordsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l10n.navRecords),
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: l10n.recordsTabWeight),
              Tab(text: l10n.recordsTabTemperature),
              Tab(text: l10n.recordsTabHumidity),
              Tab(text: l10n.recordsTabEvents),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _HourlyTab(DashboardMetric.weight),
            _HourlyTab(DashboardMetric.temperature),
            _HourlyTab(DashboardMetric.humidity),
            _EventsTab(),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- por hora --

class _HourlyTab extends ConsumerWidget {
  const _HourlyTab(this.metric);
  final DashboardMetric metric;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final provider = hourlyRecordsProvider(metric);
    final empty = switch (metric) {
      DashboardMetric.weight => l10n.recordsEmptyWeight,
      DashboardMetric.temperature => l10n.recordsEmptyTemperature,
      DashboardMetric.humidity => l10n.recordsEmptyHumidity,
    };
    return _Feed<HourlyRecord>(
      value: ref.watch(provider),
      hint: l10n.recordsHourlyHint,
      emptyMessage: empty,
      at: (r) => r.bucketStart,
      onRefresh: () => ref.refresh(provider.future),
      onLoadMore: () => ref.read(provider.notifier).loadMore(),
      row: (context, r) => _HourlyRow(record: r),
    );
  }
}

/// Unidad y decimales de cada métrica (peso en kg con 2 decimales).
String formatMetric(DashboardMetric metric, double value) {
  final decimals = metric == DashboardMetric.weight ? 2 : 1;
  final unit = switch (metric) {
    DashboardMetric.weight => 'kg',
    DashboardMetric.temperature => '°C',
    DashboardMetric.humidity => '%',
  };
  return '${value.toStringAsFixed(decimals).replaceAll('.', ',')} $unit';
}

class _HourlyRow extends StatelessWidget {
  const _HourlyRow({required this.record});
  final HourlyRecord record;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hour = DateFormat.Hm(Localizations.localeOf(context).toString())
        .format(record.bucketStart.toLocal());
    return ListTile(
      leading: SizedBox(
        width: 52,
        child: Text(
          hour,
          style: theme.textTheme.titleSmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      title: Text(
        formatMetric(record.metric, record.average),
        style: const TextStyle(
          fontWeight: FontWeight.w800,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      subtitle: Text(
        l10n.recordsMinMax(
          formatMetric(record.metric, record.min),
          formatMetric(record.metric, record.max),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- eventos --

class _EventsTab extends ConsumerWidget {
  const _EventsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return _Feed<ActivityEvent>(
      value: ref.watch(eventRecordsProvider),
      hint: l10n.recordsEventsHint,
      emptyMessage: l10n.recordsEmptyEvents,
      at: (e) => e.occurredAt,
      onRefresh: () => ref.refresh(eventRecordsProvider.future),
      onLoadMore: () => ref.read(eventRecordsProvider.notifier).loadMore(),
      row: (context, e) => _EventRow(event: e),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({required this.event});
  final ActivityEvent event;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hour = DateFormat.Hm(Localizations.localeOf(context).toString())
        .format(event.occurredAt.toLocal());
    return ListTile(
      leading: IconBadge(icon: activityIcon(event.category), size: 40),
      title: Text(activityLabel(l10n, event)),
      trailing: Text(
        hour,
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
      ),
    );
  }
}

// ------------------------------------------------- lista paginada genérica --

class _Feed<T> extends StatelessWidget {
  const _Feed({
    required this.value,
    required this.hint,
    required this.emptyMessage,
    required this.at,
    required this.onRefresh,
    required this.onLoadMore,
    required this.row,
  });

  final AsyncValue<RecordsFeedState<T>> value;
  final String hint;
  final String emptyMessage;
  final DateTime Function(T) at;
  final Future<Object?> Function() onRefresh;
  final VoidCallback onLoadMore;
  final Widget Function(BuildContext, T) row;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: () => onRefresh().catchError((Object _) => null),
      child: StateView<RecordsFeedState<T>>(
        value: value,
        isEmpty: (s) => s.items.isEmpty,
        emptyMessage: emptyMessage,
        onRetry: () => onRefresh().catchError((Object _) => null),
        builder: (context, state) => _FeedList<T>(
          state: state,
          hint: hint,
          at: at,
          onLoadMore: onLoadMore,
          row: row,
        ),
      ),
    );
  }
}

/// Elemento plano de la lista: encabezado de día o fila.
sealed class _Entry<T> {}

class _Header<T> extends _Entry<T> {
  _Header(this.day);
  final DateTime day;
}

class _Row<T> extends _Entry<T> {
  _Row(this.item);
  final T item;
}

class _FeedList<T> extends StatelessWidget {
  const _FeedList({
    required this.state,
    required this.hint,
    required this.at,
    required this.onLoadMore,
    required this.row,
  });

  final RecordsFeedState<T> state;
  final String hint;
  final DateTime Function(T) at;
  final VoidCallback onLoadMore;
  final Widget Function(BuildContext, T) row;

  /// Al acercarse a 400 px del final se pide la siguiente página.
  static const _prefetchPx = 400.0;

  String _dayLabel(AppLocalizations l10n, String locale, DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (day == today) return l10n.recordsToday;
    if (day == today.subtract(const Duration(days: 1))) {
      return l10n.recordsYesterday;
    }
    final text = DateFormat('EEEE d MMM', locale).format(day);
    return text[0].toUpperCase() + text.substring(1);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final locale = Localizations.localeOf(context).toString();
    final entries = <_Entry<T>>[
      for (final group in RecordsRules.groupByDay(state.items, at)) ...[
        _Header<T>(group.day),
        for (final item in group.items) _Row<T>(item),
      ],
    ];

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < _prefetchPx &&
            state.hasMore &&
            !state.loadingMore &&
            state.moreFailure == null) {
          onLoadMore();
        }
        return false;
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: entries.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                hint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            );
          }
          if (i == entries.length + 1) return _footer(context, l10n);
          return switch (entries[i - 1]) {
            _Header<T>(:final day) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                child: Text(
                  _dayLabel(l10n, locale, day),
                  style: theme.textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
              ),
            _Row<T>(:final item) => row(context, item),
          };
        },
      ),
    );
  }

  Widget _footer(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final Widget child;
    if (state.loadingMore) {
      child = const CircularProgressIndicator.adaptive();
    } else if (state.moreFailure != null) {
      child = Column(
        children: [
          Text(
            '${l10n.recordsLoadMoreFailed} '
            '${l10n.forFailure(state.moreFailure!)}',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: onLoadMore,
            child: Text(l10n.recordsLoadMore),
          ),
        ],
      );
    } else if (state.hasMore) {
      child =
          TextButton(onPressed: onLoadMore, child: Text(l10n.recordsLoadMore));
    } else {
      child = Text(
        l10n.recordsEnd,
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Center(child: child),
    );
  }
}
