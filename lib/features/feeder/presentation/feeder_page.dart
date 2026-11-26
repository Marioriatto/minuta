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
            label: l10n.feederStart,
            icon: Icons.restaurant_outlined,
            busy: ref.watch(deviceActionsControllerProvider).busy,
            onPressed: online
                ? () => ref
                    .read(deviceActionsControllerProvider.notifier)
                    .feed(device)
                : null,
          ),
        ],
      ),
    );
  }
}
