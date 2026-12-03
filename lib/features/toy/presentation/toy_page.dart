import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ui/failure_l10n.dart';
import '../../../core/ui/icon_badge.dart';
import '../../../core/ui/message_banner.dart';
import '../../../core/ui/primary_button.dart';
import '../../../core/ui/surface_card.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../devices/devices_providers.dart';
import '../../devices/domain/device.dart';
import '../../devices/domain/toy_settings.dart';
import '../../devices/presentation/controllers/device_actions_controller.dart';
import '../../devices/presentation/widgets/device_menu_button.dart';
import '../../devices/presentation/widgets/device_presentation.dart';

/// Juguete (RF-27, RF-28, JUG-001/002): se elige la duración, se inicia el
/// juego y se ve el resultado del último. El estado (`playing`, aciertos y
/// fallos) llega en vivo por Realtime desde `reported_state`.
class ToyPage extends ConsumerStatefulWidget {
  const ToyPage({required this.deviceId, super.key});

  final String deviceId;

  @override
  ConsumerState<ToyPage> createState() => _ToyPageState();
}

class _ToyPageState extends ConsumerState<ToyPage> {
  int _minutes = ToyRules.defaultMinutes;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(deviceActionsControllerProvider);
    });
  }

  Future<void> _confirmAndPlay(AppLocalizations l10n, Device device) async {
    final minutes = _minutes;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.toyConfirmTitle),
        content: Text(l10n.toyConfirmBody(minutes)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.toyConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref
        .read(deviceActionsControllerProvider.notifier)
        .playToy(device, minutes: minutes);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final device = ref.watch(deviceByIdProvider(widget.deviceId));
    final loading = ref.watch(devicesProvider).isLoading;
    final now = ref.watch(nowProvider).value ?? DateTime.now().toUtc();
    final busy = ref.watch(deviceActionsControllerProvider).busy;

    ref.listen(deviceActionsControllerProvider, (previous, next) {
      final failure = next.failure;
      final text = failure != null
          ? l10n.forFailure(failure)
          : switch (next.done) {
              DeviceActionDone.toyPlay => l10n.toyStartedMessage,
              DeviceActionDone.toyStop => l10n.toyStoppedMessage,
              _ => null,
            };
      if (text != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(text)));
      }
    });

    if (device == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.toyTitle)),
        body: Center(
          child: loading
              ? const CircularProgressIndicator.adaptive()
              : Text(l10n.deviceNotFound),
        ),
      );
    }

    final online = device.isOnline(now);
    final status = ToyStatus.fromReportedState(device.reportedState);
    // Sin conexión, `playing` puede haber quedado viejo: no se muestra.
    final playing = online && status.playing;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.toyTitle),
        actions: [DeviceMenuButton(device: device)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!online) ...[
            MessageBanner(message: l10n.toyOfflineNote, kind: BannerKind.info),
            const SizedBox(height: 16),
          ],
          SurfaceCard(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                IconBadge(icon: deviceKindIcon(DeviceKind.toy), size: 48),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(l10n.toyHelp, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(l10n.toyDurationLabel, style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in ToyRules.durationsMinutes)
                ChoiceChip(
                  label: Text(l10n.toyMinutes(m)),
                  selected: _minutes == m,
                  onSelected:
                      playing ? null : (_) => setState(() => _minutes = m),
                ),
            ],
          ),
          const SizedBox(height: 24),
          // Solo con el módulo en línea: el comando caduca a los 2 min.
          if (playing)
            PrimaryButton(
              label: l10n.toyStop,
              icon: Icons.stop_rounded,
              busy: busy,
              onPressed: () => ref
                  .read(deviceActionsControllerProvider.notifier)
                  .stopToy(device),
            )
          else
            PrimaryButton(
              label: l10n.toyStart,
              icon: Icons.play_arrow_rounded,
              busy: busy,
              onPressed: online ? () => _confirmAndPlay(l10n, device) : null,
            ),
          if (playing) ...[
            const SizedBox(height: 12),
            Center(
              child: Text(
                l10n.toyPlaying,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
          ],
          const SizedBox(height: 24),
          SurfaceCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.toyLastResultTitle,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  status.hasResult
                      ? l10n.toyLastResult(status.lastHits!, status.lastMisses!)
                      : l10n.toyNoResult,
                  style: status.hasResult
                      ? theme.textTheme.headlineSmall
                      : theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
