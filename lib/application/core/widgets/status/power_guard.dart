import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_power_monitor.dart';
import 'package:folio_agent/providers/system/background_sync_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Asks the user whether to override a low-battery / Power Saver guard.
///
/// Resolves to `true` when the user explicitly chooses to run anyway.
Future<bool> showPowerOverrideDialog(BuildContext context, PowerConstraintException error, {String confirmLabel = 'Run anyway'}) {
  return showConfirmDialog(
    context,
    title: 'Battery saver is active',
    message: error.message,
    confirmLabel: confirmLabel,
    cancelLabel: 'Wait',
  );
}

/// Warning banner shown while indexing is constrained by low battery or OS Power Saver.
///
/// Renders nothing when the host is plugged in or the policy would not pause indexing.
class PowerGuardBanner extends ConsumerWidget {
  const PowerGuardBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(batteryPowerStateProvider).asData?.value;
    final policy = ref.watch(backgroundSyncSettingsProvider.select((s) => s.powerPolicy));
    if (state == null) return const SizedBox.shrink();

    final decision = PowerGuardEvaluator.evaluateIndexing(state: state, policy: policy);
    if (!decision.isBlocked) return const SizedBox.shrink();

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      liveRegion: true,
      label: decision.reason,
      child: DecoratedBox(
        key: const Key('indexing_power_guard_banner'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.battery_alert_rounded, size: AppIconSize.control, color: colors.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  decision.reason ?? 'Indexing is paused to preserve battery.',
                  style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
