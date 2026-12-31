import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Shows the mandatory Ink privacy consent dialog before enabling or invoking
/// any external AI API endpoint.
///
/// Returns a recorded [ProviderConsentRecord] bound to [endpoint] if the user
/// explicitly acknowledges and confirms; returns `null` if cancelled.
Future<ProviderConsentRecord?> showExternalProviderConsentDialog(
  BuildContext context, {
  required String providerName,
  required String endpoint,
}) {
  final normalized = EndpointValidator.normalizeEndpoint(endpoint, defaultHttps: true) ?? endpoint.trim();
  return showDialog<ProviderConsentRecord>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ExternalProviderConsentDialog(providerName: providerName, normalizedEndpoint: normalized),
  );
}

/// Shows an explicit confirmation dialog before flipping the global
/// "Allow external AI providers" privacy switch on.
Future<bool> showEnableExternalAiGlobalDialog(BuildContext context) async {
  final approved = await showDialog<bool>(context: context, builder: (_) => const _EnableExternalAiGlobalDialog());
  return approved ?? false;
}

/// Shows a mandatory per-request consent dialog before sending any image(s)
/// to an external vision API, displaying exact image count, pixel resolution,
/// and destination host.
Future<bool> showExternalVisionConsentDialog(
  BuildContext context, {
  required String providerName,
  required String endpoint,
  required List<ChatImageAttachment> images,
}) async {
  if (images.isEmpty) return true;
  final uri = Uri.tryParse(endpoint.trim());
  final host = (uri != null && uri.host.isNotEmpty) ? uri.host : endpoint.trim();
  final approved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) {
      final colors = ShadTheme.of(ctx).colorScheme;
      final textTheme = Theme.of(ctx).textTheme;
      return AppDialog(
        key: const Key('external_vision_consent_dialog'),
        title: 'Send images to external vision API?',
        maxWidth: 460,
        actions: [
          ShadButton.ghost(
            key: const Key('external_vision_consent_cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ShadButton(
            key: const Key('external_vision_consent_confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Send images'),
          ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StatusPill(
              label: '${images.length} ${images.length == 1 ? 'image' : 'images'} → $host',
              icon: Icons.image_rounded,
              tone: StatusPillTone.warning,
              filled: true,
            ),
            const SizedBox(height: 12),
            Text(
              'Sending visual attachments to "$providerName" transmits the exact image data listed below to $host:',
              style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final img in images)
                    Text(
                      '• ${img.label} (${img.resolutionLabel}, ${(img.bytes.length / 1024).toStringAsFixed(1)} KB)',
                      style: textTheme.bodySmall!.copyWith(fontFamily: 'monospace'),
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
  return approved ?? false;
}

class _ExternalProviderConsentDialog extends StatefulWidget {
  const _ExternalProviderConsentDialog({required this.providerName, required this.normalizedEndpoint});

  final String providerName;
  final String normalizedEndpoint;

  @override
  State<_ExternalProviderConsentDialog> createState() => _ExternalProviderConsentDialogState();
}

class _ExternalProviderConsentDialogState extends State<_ExternalProviderConsentDialog> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Allow external AI endpoint?',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(
          key: const Key('external_consent_cancel_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ShadButton(
          key: const Key('external_consent_confirm_button'),
          enabled: _acknowledged,
          onPressed: () {
            Navigator.of(
              context,
            ).pop(ProviderConsentRecord(consentedAt: DateTime.now().toUtc(), consentedEndpoint: widget.normalizedEndpoint));
          },
          child: const Text('Allow endpoint'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StatusPill(
            label: 'External cloud processing',
            icon: Icons.cloud_upload_rounded,
            tone: StatusPillTone.warning,
            filled: true,
          ),
          const SizedBox(height: 16),
          Text(
            'Enabling "${widget.providerName}" will transmit your chat prompts and minimal selected document excerpts to the external endpoint below:',
            style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
            child: SelectableText(
              widget.normalizedEndpoint,
              key: const Key('external_consent_endpoint_text'),
              style: textTheme.bodySmall!.copyWith(fontFamily: 'monospace', color: colors.foreground),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '• Full documents are never silently uploaded.\n'
            '• Local indexing, FTS5 search, and local ONNX semantic search continue working offline.\n'
            '• You can disable all external providers immediately at any time from Settings.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 16),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadii.md),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const Key('external_consent_checkbox_row'),
              onTap: () => setState(() => _acknowledged = !_acknowledged),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(vertical: 8, horizontal: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(top: 2),
                      child: ShadCheckbox(
                        key: const Key('external_consent_checkbox'),
                        value: _acknowledged,
                        onChanged: (v) => setState(() => _acknowledged = v),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'I understand that prompts and minimal selected excerpts will leave this device when using this external provider.',
                        style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EnableExternalAiGlobalDialog extends StatelessWidget {
  const _EnableExternalAiGlobalDialog();

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Allow external AI providers?',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(
          key: const Key('global_external_ai_cancel_button'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep local only'),
        ),
        ShadButton(
          key: const Key('global_external_ai_confirm_button'),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Allow external AI'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const StatusPill(label: 'Opt-in privacy setting', icon: Icons.shield_rounded, tone: StatusPillTone.warning, filled: true),
          const SizedBox(height: 16),
          Text(
            'By default, FolioAgent keeps every document and prompt strictly on your device. Enabling this setting allows you to configure external API providers (such as OpenAI-compatible or Anthropic-compatible endpoints).',
            style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
          ),
          const SizedBox(height: 12),
          Text(
            'Each external endpoint still requires explicit per-endpoint consent before it can be enabled, and turning this switch off immediately disables all external providers.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
        ],
      ),
    );
  }
}
