import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/common/donation_config.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/system/update_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> Support & Donate`.
List<Widget> buildSupportSettingsSections(BuildContext context, WidgetRef ref) {
  return const [_SupportIntroSection(), SizedBox(height: 24), _CryptoWalletsSection(), SizedBox(height: 24), _CommunityHelpSection()];
}

class _SupportIntroSection extends StatelessWidget {
  const _SupportIntroSection();

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SettingsSection(
      header: 'Support FolioAgent',
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
                    child: Center(
                      child: Icon(Icons.favorite_rounded, size: AppIconSize.standard, color: colors.primary),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Keep FolioAgent free & offline-first', style: textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'FolioAgent is open-source, private by default, and free of ads or tracking. '
                          'If it saves you time across your documents, consider supporting ongoing development.',
                          style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusPill(label: '100% Offline', icon: Icons.shield_rounded, tone: StatusPillTone.success),
                  StatusPill(label: 'Zero Telemetry', icon: Icons.visibility_off_rounded),
                  StatusPill(label: 'Open Source', icon: Icons.code_rounded),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CryptoWalletsSection extends StatelessWidget {
  const _CryptoWalletsSection();

  @override
  Widget build(BuildContext context) {
    return SettingsSection(
      header: 'Donate with crypto',
      children: [
        for (final wallet in DonationConfig.cryptoWallets) _CryptoWalletRow(key: Key('support_wallet_${wallet.id}'), wallet: wallet),
      ],
    );
  }
}

class _CryptoWalletRow extends StatefulWidget {
  const _CryptoWalletRow({super.key, required this.wallet});

  final CryptoDonationWallet wallet;

  @override
  State<_CryptoWalletRow> createState() => _CryptoWalletRowState();
}

class _CryptoWalletRowState extends State<_CryptoWalletRow> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _copyAddress() {
    unawaited(Clipboard.setData(ClipboardData(text: widget.wallet.address)));
    _resetTimer?.cancel();
    setState(() => _copied = true);
    showAppToast('Copied ${widget.wallet.name} (${widget.wallet.symbol}) address', type: ToastificationType.success);
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final wallet = widget.wallet;

    return Padding(
      padding: const EdgeInsetsDirectional.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(wallet.name, style: textTheme.titleSmall),
                    StatusPill(label: wallet.symbol, tone: StatusPillTone.primary),
                    Text(wallet.network, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ShadButton.outline(
                key: Key('support_copy_${wallet.id}'),
                size: ShadButtonSize.sm,
                leading: Icon(_copied ? Icons.check_rounded : Icons.content_copy_rounded, size: AppIconSize.inline),
                onPressed: _copyAddress,
                child: Text(_copied ? 'Copied' : 'Copy'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.background,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: colors.border),
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                wallet.address,
                style: textTheme.bodySmall!.copyWith(
                  color: colors.foreground,
                  fontFamily: 'monospace',
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          if (wallet.note != null && wallet.note!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(wallet.note!, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
          ],
        ],
      ),
    );
  }
}

class _CommunityHelpSection extends ConsumerWidget {
  const _CommunityHelpSection();

  Future<void> _openExternal(WidgetRef ref, String url, String label) async {
    try {
      await ref.read(updateInstallerProvider).openExternalUrl(url);
    } on UserFacingException catch (e) {
      unawaited(Clipboard.setData(ClipboardData(text: url)));
      showAppToast('${e.message} $label link copied to clipboard.', type: ToastificationType.warning);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsSection(
      header: 'Other ways to help',
      children: [
        SettingsTile(
          key: const Key('support_github_star_tile'),
          icon: Icons.star_outline_rounded,
          title: 'Star FolioAgent on GitHub',
          subtitle: 'Helps others discover the project · ${DonationConfig.repositoryUrl}',
          onTap: () => unawaited(_openExternal(ref, DonationConfig.repositoryUrl, 'GitHub')),
        ),
        SettingsTile(
          key: const Key('support_github_issues_tile'),
          icon: Icons.bug_report_rounded,
          title: 'Report a bug or request a feature',
          subtitle: 'Share feedback, translations, or pull requests on GitHub',
          onTap: () => unawaited(_openExternal(ref, DonationConfig.issuesUrl, 'GitHub Issues')),
        ),
      ],
    );
  }
}
