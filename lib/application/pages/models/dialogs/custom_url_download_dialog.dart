import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Dialog for downloading a custom GGUF Chat LLM from any user-specified HTTP(S)
/// URL with resumable downloads, optional SHA-256 verification, and GGUF header
/// inspection.
class CustomUrlDownloadDialog extends StatefulWidget {
  const CustomUrlDownloadDialog({super.key});

  @override
  State<CustomUrlDownloadDialog> createState() => _CustomUrlDownloadDialogState();
}

class _CustomUrlDownloadDialogState extends State<CustomUrlDownloadDialog> {
  final _urlController = TextEditingController();
  final _nameController = TextEditingController();
  final _shaController = TextEditingController();
  final _licenseController = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    _shaController.dispose();
    _licenseController.dispose();
    super.dispose();
  }

  void _submit() {
    final rawUrl = _urlController.text.trim();
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http') || uri.host.trim().isEmpty) {
      setState(() => _validationError = 'Enter a valid http:// or https:// direct .gguf or .litertlm file URL.');
      return;
    }
    if (uri.userInfo.isNotEmpty) {
      setState(() => _validationError = 'URL must not contain embedded credentials.');
      return;
    }
    final sha = _shaController.text.trim();
    if (sha.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha)) {
      setState(() => _validationError = 'SHA-256 checksum must be a 64-character hexadecimal string.');
      return;
    }

    Navigator.of(context).pop(
      CustomUrlGgufDownloadRequest(
        displayName: _nameController.text.trim(),
        downloadUrl: rawUrl,
        expectedSha256: sha.isEmpty ? null : sha.toLowerCase(),
        license: _licenseController.text.trim().isEmpty ? null : _licenseController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Download local LLM from URL',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('custom_url_submit_button'), onPressed: _submit, child: const Text('Download')),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Downloads support HTTP Range pause & resume, mandatory SHA-256 verification when provided, and GGUF / LiteRT-LM header validation before registration.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 16),
            Text('Direct .gguf or .litertlm URL', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_input'),
              controller: _urlController,
              placeholder: const Text('https://huggingface.co/.../model.gguf or .litertlm'),
              onChanged: (_) {
                if (_validationError != null) setState(() => _validationError = null);
              },
            ),
            const SizedBox(height: 12),
            Text('Display name (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_name_input'),
              controller: _nameController,
              placeholder: const Text('Derived automatically from filename if blank'),
            ),
            const SizedBox(height: 12),
            Text('Published SHA-256 checksum (recommended)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_sha_input'),
              controller: _shaController,
              placeholder: const Text('64-character hex digest'),
              onChanged: (_) {
                if (_validationError != null) setState(() => _validationError = null);
              },
            ),
            const SizedBox(height: 12),
            Text('License (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_license_input'),
              controller: _licenseController,
              placeholder: const Text('e.g. Apache-2.0, MIT'),
            ),
            if (_validationError != null) ...[
              const SizedBox(height: 12),
              Text(_validationError!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
            ],
          ],
        ),
      ),
    );
  }
}
