import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/app_routes.dart';
import '../../../../core/ui/failure_l10n.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/device.dart';
import '../controllers/device_admin_controller.dart';
import 'device_presentation.dart';

enum _MenuAction { reset, unclaim }

/// Menú ⋮ de la barra de cada módulo: "Restablecer valores de fábrica" (solo
/// tipos con configuración) y "Desvincular". Ambas piden confirmación.
class DeviceMenuButton extends ConsumerWidget {
  const DeviceMenuButton({required this.device, super.key});

  final Device device;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);

    ref.listen(deviceAdminControllerProvider, (previous, next) {
      final messenger = ScaffoldMessenger.of(context);
      final failure = next.failure;
      if (failure != null) {
        messenger
            .showSnackBar(SnackBar(content: Text(l10n.forFailure(failure))));
      } else if (next.done == DeviceAdminDone.reset) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.deviceResetDone)));
      } else if (next.done == DeviceAdminDone.unclaimed) {
        messenger.showSnackBar(SnackBar(content: Text(l10n.deviceUnclaimDone)));
        final router = GoRouter.of(context);
        ref.read(deviceAdminControllerProvider.notifier).forget(device.id);
        router.go(AppRoutes.accessories);
      }
    });

    final busy = ref.watch(deviceAdminControllerProvider).busy;
    return PopupMenuButton<_MenuAction>(
      tooltip: l10n.deviceMenuTooltip,
      enabled: !busy,
      onSelected: (action) => _onSelected(context, ref, l10n, action),
      itemBuilder: (_) => [
        if (device.kind.hasFactoryReset)
          PopupMenuItem(
            value: _MenuAction.reset,
            child: Text(l10n.deviceResetMenu),
          ),
        PopupMenuItem(
          value: _MenuAction.unclaim,
          child: Text(l10n.deviceUnclaimMenu),
        ),
      ],
    );
  }

  Future<void> _onSelected(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    _MenuAction action,
  ) async {
    final name = device.name ?? l10n.deviceKindLabel(device.kind);
    final controller = ref.read(deviceAdminControllerProvider.notifier);
    switch (action) {
      case _MenuAction.reset:
        final ok = await _confirm(
          context,
          title: l10n.deviceResetTitle,
          body: l10n.deviceResetBody(name),
          confirm: l10n.deviceResetConfirm,
          cancel: l10n.commonCancel,
        );
        if (ok) await controller.resetConfig(device);
      case _MenuAction.unclaim:
        final ok = await _confirm(
          context,
          title: l10n.deviceUnclaimTitle(name),
          body: l10n.deviceUnclaimBody,
          confirm: l10n.deviceUnclaimConfirm,
          cancel: l10n.commonCancel,
          destructive: true,
        );
        if (ok) await controller.unclaim(device);
    }
  }

  static Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String body,
    required String confirm,
    required String cancel,
    bool destructive = false,
  }) async {
    final scheme = Theme.of(context).colorScheme;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(cancel),
          ),
          TextButton(
            style: destructive
                ? TextButton.styleFrom(foregroundColor: scheme.error)
                : null,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(confirm),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}
