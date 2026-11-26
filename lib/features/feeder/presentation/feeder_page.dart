import 'dart:async';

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
import '../../devices/domain/feeder_settings.dart';
import '../../devices/presentation/controllers/device_actions_controller.dart';
import '../../devices/presentation/widgets/device_menu_button.dart';
import '../../devices/presentation/widgets/device_presentation.dart';

/// Alimentación simplificada (RF-25, APP-006): un botón inclina el biberón con
/// el servo y este vuelve solo a reposo.
class FeederPage extends ConsumerStatefulWidget {
  const FeederPage({required this.deviceId, super.key});

  final String deviceId;

  @override
  ConsumerState<FeederPage> createState() => _FeederPageState();
}

class _FeederPageState extends ConsumerState<FeederPage> {
  /// Mientras corre, el botón muestra "Alimentando…" (estimación, CM-99).
  Timer? _inProgress;

  @override
  void dispose() {
    _inProgress?.cancel();
    super.dispose();
  }

  void _startInProgress(FeederSettings settings) {
    _inProgress?.cancel();
    setState(() {
      _inProgress = Timer(FeederRules.inProgressFor(settings), () {
        if (mounted) setState(() => _inProgress = null);
      });
    });
  }

  Future<void> _confirmAndFeed(
    AppLocalizations l10n,
    Device device,
    FeederSettings settings,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.feederConfirmTitle),
        content: Text(l10n.feederConfirmBody(settings.angle, settings.seconds)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.feederConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(deviceActionsControllerProvider.notifier).feed(device);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.invalidate(deviceActionsControllerProvider);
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
      } else if (next.done == DeviceActionDone.feed) {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.feederStartedMessage)),
        );
        final current = ref.read(deviceByIdProvider(widget.deviceId));
        if (current != null) {
          _startInProgress(FeederSettings.fromConfig(current.config));
        }
      }
    });

    if (device == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.feederTitle)),
        body: Center(
          child: loading
              ? const CircularProgressIndicator.adaptive()
              : Text(l10n.deviceNotFound),
        ),
      );
    }

    final settings = FeederSettings.fromConfig(device.config);
    final online = device.isOnline(now);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.feederTitle),
        actions: [DeviceMenuButton(device: device)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!online) ...[
            MessageBanner(
              message: l10n.feederOfflineNote,
              kind: BannerKind.info,
            ),
            const SizedBox(height: 16),
          ],
          SurfaceCard(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                IconBadge(icon: deviceKindIcon(DeviceKind.feeder), size: 48),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    l10n.feederHelp(settings.angle, settings.seconds),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // Solo con el módulo en línea: el comando caduca a los 2 min.
          PrimaryButton(
            label:
                _inProgress != null ? l10n.feederInProgress : l10n.feederStart,
            icon: Icons.restaurant_outlined,
            busy: ref.watch(deviceActionsControllerProvider).busy,
            onPressed: online && _inProgress == null
                ? () => _confirmAndFeed(l10n, device, settings)
                : null,
          ),
        ],
      ),
    );
  }
}
