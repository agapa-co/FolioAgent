import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/platform/i_file_picker.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Dialog for importing a local `.gguf` or `.litertlm` Chat LLM from device or
/// external storage via Android SAF or desktop file picker.
class ImportLocalGgufDialog extends StatefulWidget {
  const ImportLocalGgufDialog({super.key, required this.filePicker, this.onImportZip});

  final IFilePicker filePicker;
  final VoidCallback? onImportZip;

  @override
  State<ImportLocalGgufDialog> createState() => _ImportLocalGgufDialogState();
}

class _ImportLocalGgufDialogState extends State<ImportLocalGgufDialog> {
  final _nameController = TextEditingController();
  final _shaController = TextEditingController();
  final _licenseController = TextEditingController();

  PickedFile? _pickedFile;
  bool _setAsActive = true;
  bool _isPicking = false;
  String? _pickError;

  @override
  void dispose() {
    _nameController.dispose();
    _shaController.dispose();
    _licenseController.dispose();
    super.dispose();
  }

  Future<void> _pickGgufFile() async {
    if (_isPicking) return;
    setState(() {
      _isPicking = true;
      _pickError = null;
    });
    try {
      final picked = await widget.filePicker.pickFile(
        dialogTitle: 'Select local Chat LLM (.gguf or .litertlm)',
        allowedTypes: const [
          FileTypeFilter(label: 'Chat LLMs (GGUF, LiteRT-LM)', extensions: ['gguf', 'litertlm']),
        ],
      );
      if (!mounted) return;
      setState(() {
        if (picked != null) {
          _pickedFile = picked;
          if (_nameController.text.trim().isEmpty) {
            _nameController.text = picked.displayName.replaceAll(RegExp(r'\.(gguf|litertlm)$', caseSensitive: false), '');
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pickError = 'Could not select model file: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _isPicking = false);
      }
    }
  }

  void _submit() {
    final file = _pickedFile;
    if (file == null) return;
    Navigator.of(context).pop(
      LocalGgufImportRequest(
        displayName: _nameController.text.trim(),
        ggufLocator: file.locator,
        fileName: file.displayName,
        expectedSha256: _shaController.text.trim().isEmpty ? null : _shaController.text.trim(),
        license: _licenseController.text.trim().isEmpty ? null : _licenseController.text.trim(),
        setAsActive: _setAsActive,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Import local Chat LLM',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('import_gguf_submit_button'),
          enabled: _pickedFile != null,
          onPressed: _submit,
          child: const Text('Import'),
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Select a .gguf or .litertlm file from local or external storage. FolioAgent inspects the model header and links the file directly in place without making a copy, saving your device storage.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            if (widget.onImportZip != null) ...[
              const SizedBox(height: 12),
              ShadButton.outline(
                key: const Key('import_gguf_from_zip_button'),
                width: double.infinity,
                leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
                onPressed: widget.onImportZip,
                child: const Text('Import exported .zip bundle instead'),
              ),
            ],
            const SizedBox(height: 16),
            Text('Model file (.gguf or .litertlm)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadButton.secondary(
              key: const Key('import_pick_gguf_button'),
              width: double.infinity,
              enabled: !_isPicking,
              leading: _isPicking
                  ? const SizedBox.square(dimension: AppIconSize.control, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(_pickGgufFile()),
              child: Text(
                _isPicking
                    ? 'Selecting model file...'
                    : (_pickedFile == null
                          ? 'Choose .gguf or .litertlm file'
                          : '${_pickedFile!.displayName}${_pickedFile!.sizeBytes != null ? ' (${formatByteSize(_pickedFile!.sizeBytes!)})' : ''}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (_pickError != null) ...[
              const SizedBox(height: 8),
              Text(_pickError!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
            ],
            const SizedBox(height: 12),
            Text('Display name', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_gguf_name_input'),
              controller: _nameController,
              placeholder: const Text('e.g. Llama 3.2 3B Q4_K_M'),
            ),
            const SizedBox(height: 12),
            Text('Expected SHA-256 checksum (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_gguf_sha_input'),
              controller: _shaController,
              placeholder: const Text('64-character hex digest for verification'),
            ),
            const SizedBox(height: 12),
            Text('License (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_gguf_license_input'),
              controller: _licenseController,
              placeholder: const Text('e.g. Apache-2.0, MIT'),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () => setState(() => _setAsActive = !_setAsActive),
              borderRadius: BorderRadius.circular(AppRadii.md),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                child: Row(
                  children: [
                    ShadCheckbox(value: _setAsActive, onChanged: (v) => setState(() => _setAsActive = v)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Set as default on-device Chat LLM after import',
                        style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
