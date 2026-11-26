import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/ui/failure_l10n.dart';
import '../../../core/ui/message_banner.dart';
import '../../../core/ui/primary_button.dart';
import '../../../core/ui/state_view.dart';
import '../../../core/ui/surface_card.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../devices/devices_providers.dart';
import '../../devices/presentation/controllers/device_actions_controller.dart';
import '../../devices/presentation/widgets/device_menu_button.dart';
import '../domain/capture.dart';
import '../room_providers.dart';

/// Habitación simplificada (RF-32): foto bajo demanda con la cámara de la PC
/// del puente y galería de las fotos recientes.
class RoomPage extends ConsumerStatefulWidget {
  const RoomPage({required this.deviceId, super.key});

  final String deviceId;

  @override
  ConsumerState<RoomPage> createState() => _RoomPageState();
}

class _RoomPageState extends ConsumerState<RoomPage> {
  /// Tiempo típico hasta que la foto está subida: poll (~3 s) + cámara + subida.
  static const _photoDelay = Duration(seconds: 8);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(deviceActionsControllerProvider);
    });
  }

  Future<void> _refresh() async {
    ref.invalidate(capturesProvider(widget.deviceId));
    await ref.read(capturesProvider(widget.deviceId).future).catchError(
          (Object _) => const <Capture>[],
        );
  }

  void _refreshLater() {
    Future<void>.delayed(_photoDelay, () {
      if (mounted) ref.invalidate(capturesProvider(widget.deviceId));
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final device = ref.watch(deviceByIdProvider(widget.deviceId));
    final loading = ref.watch(devicesProvider).isLoading;
    final now = ref.watch(nowProvider).value ?? DateTime.now().toUtc();

    ref.listen(deviceActionsControllerProvider, (previous, next) {
      final messenger = ScaffoldMessenger.of(context);
      final failure = next.failure;
      if (failure != null) {
        messenger
            .showSnackBar(SnackBar(content: Text(l10n.forFailure(failure))));
      } else if (next.done == DeviceActionDone.snapshot) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.roomPhotoRequested)),
        );
        _refreshLater();
      }
    });

    if (device == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.roomTitle)),
        body: Center(
          child: loading
              ? const CircularProgressIndicator.adaptive()
              : Text(l10n.deviceNotFound),
        ),
      );
    }

    final online = device.isOnline(now);
    final captures = ref.watch(capturesProvider(widget.deviceId));
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.roomTitle),
        actions: [
          IconButton(
            tooltip: l10n.roomRefresh,
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refresh,
          ),
          DeviceMenuButton(device: device),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24),
          children: [
            if (!online) ...[
              MessageBanner(
                message: l10n.roomOfflineNote,
                kind: BannerKind.info,
              ),
              const SizedBox(height: 16),
            ],
            Text(l10n.roomHelp, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 16),
            // Solo con el puente en línea: el comando caduca a los 2 min.
            PrimaryButton(
              label: l10n.roomTakePhoto,
              icon: Icons.photo_camera_outlined,
              busy: ref.watch(deviceActionsControllerProvider).busy,
              onPressed: online
                  ? () => ref
                      .read(deviceActionsControllerProvider.notifier)
                      .snapshot(device)
                  : null,
            ),
            const SizedBox(height: 28),
            Text(
              l10n.roomGalleryTitle,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              l10n.roomGalleryHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            StateView<List<Capture>>(
              value: captures,
              isEmpty: (list) => list.isEmpty,
              emptyMessage: l10n.roomGalleryEmpty,
              onRetry: _refresh,
              builder: (context, list) => _Gallery(captures: list),
            ),
          ],
        ),
      ),
    );
  }
}

class _Gallery extends StatelessWidget {
  const _Gallery({required this.captures});

  final List<Capture> captures;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    final format = DateFormat('d MMM · HH:mm', locale);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: captures.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 220,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.95,
      ),
      itemBuilder: (context, i) {
        final c = captures[i];
        final when = format.format(c.createdAt.toLocal());
        return SurfaceCard(
          child: InkWell(
            onTap: () => _openPhoto(context, c, when),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _Photo(url: c.imageUrl, fit: BoxFit.cover)),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Text(
                    when,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openPhoto(BuildContext context, Capture c, String when) {
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                child: _Photo(url: c.imageUrl, fit: BoxFit.contain),
              ),
            ),
            ListTile(
              title: Text(when),
              trailing: IconButton(
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.url, required this.fit});

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Image.network(
      url,
      fit: fit,
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : ColoredBox(
              color: scheme.surfaceContainerHighest,
              child: const Center(child: CircularProgressIndicator.adaptive()),
            ),
      errorBuilder: (context, _, __) => ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Center(
          child: Tooltip(
            message: l10n.roomPhotoUnavailable,
            child: Icon(
              Icons.broken_image_outlined,
              color: scheme.onSurfaceVariant,
              semanticLabel: l10n.roomPhotoUnavailable,
            ),
          ),
        ),
      ),
    );
  }
}
