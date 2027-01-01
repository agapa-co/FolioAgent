import 'dart:async';

import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/platform/i_file_picker.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Result returned by [ImportOcrModelDialog] for either a Tesseract `.traineddata`
/// pack or a Vision-Language GGUF (`model.gguf` + `mmproj.gguf`) OCR model.
sealed class OcrModelImportResult {
  const OcrModelImportResult();
}

final class TrainedDataOcrImportResult extends OcrModelImportResult {
  final DocumentLocator locator;
  final String fileName;
  final String? languageCodeOverride;

  const TrainedDataOcrImportResult({required this.locator, required this.fileName, this.languageCodeOverride});
}

final class VlmGgufOcrImportResult extends OcrModelImportResult {
  final LocalVlmOcrImportRequest request;

  const VlmGgufOcrImportResult(this.request);
}

/// Result returned by [CustomUrlOcrDownloadDialog].
sealed class CustomUrlOcrDownloadResult {
  const CustomUrlOcrDownloadResult();
}

final class CustomUrlTrainedDataResult extends CustomUrlOcrDownloadResult {
  final String url;
  final String? languageCodeOverride;
  final String? displayName;
  final String? expectedSha256;

  const CustomUrlTrainedDataResult({required this.url, this.languageCodeOverride, this.displayName, this.expectedSha256});
}

final class CustomUrlVlmOcrResult extends CustomUrlOcrDownloadResult {
  final CustomUrlVlmOcrDownloadRequest request;

  const CustomUrlVlmOcrResult(this.request);
}

enum _OcrCustomKind { vlmGguf, traineddata }

/// Dialog allowing users to import a local offline OCR model — either a
/// Vision-Language GGUF bundle (`model.gguf` + `mmproj.gguf`) or a Tesseract
/// `.traineddata` language pack.
class ImportOcrModelDialog extends StatefulWidget {
  const ImportOcrModelDialog({
    super.key,
    required this.filePicker,
    this.initialVlmModel,
    this.initialVlmMmproj,
    this.preferVlm = false,
    this.onImportZip,
  });

  final IFilePicker filePicker;
  final PickedFile? initialVlmModel;
  final PickedFile? initialVlmMmproj;
  final bool preferVlm;
  final VoidCallback? onImportZip;

  @override
  State<ImportOcrModelDialog> createState() => _ImportOcrModelDialogState();
}

class _ImportOcrModelDialogState extends State<ImportOcrModelDialog> {
  final _nameController = TextEditingController();
  final _langCodeController = TextEditingController();
  final _shaController = TextEditingController();

  late _OcrCustomKind _kind = (widget.preferVlm || widget.initialVlmModel != null) ? _OcrCustomKind.vlmGguf : _OcrCustomKind.traineddata;
  PickedFile? _trainedDataFile;
  PickedFile? _vlmModelFile;
  PickedFile? _vlmMmprojFile;
  bool _setAsActive = true;
  bool _isPicking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _vlmModelFile = widget.initialVlmModel;
    _vlmMmprojFile = widget.initialVlmMmproj;
    if (_vlmModelFile != null) {
      _nameController.text = _vlmModelFile!.displayName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _langCodeController.dispose();
    _shaController.dispose();
    super.dispose();
  }

  Future<void> _pickFile({required String title, required List<String> extensions, required ValueChanged<PickedFile> onPicked}) async {
    if (_isPicking) return;
    setState(() {
      _isPicking = true;
      _error = null;
    });
    try {
      final picked = await widget.filePicker.pickFile(
        dialogTitle: title,
        allowedTypes: [FileTypeFilter(label: title, extensions: extensions)],
      );
      if (!mounted) return;
      if (picked != null) {
        setState(() => onPicked(picked));
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not select file: $e');
    } finally {
      if (mounted) setState(() => _isPicking = false);
    }
  }

  bool get _canSubmit => _kind == _OcrCustomKind.traineddata ? _trainedDataFile != null : (_vlmModelFile != null && _vlmMmprojFile != null);

  void _submit() {
    if (!_canSubmit) return;
    if (_kind == _OcrCustomKind.traineddata) {
      final file = _trainedDataFile!;
      final code = _langCodeController.text.trim();
      Navigator.of(context).pop(
        TrainedDataOcrImportResult(locator: file.locator, fileName: file.displayName, languageCodeOverride: code.isEmpty ? null : code),
      );
      return;
    }

    final model = _vlmModelFile!;
    final mmproj = _vlmMmprojFile!;
    final sha = _shaController.text.trim();
    if (sha.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha)) {
      setState(() => _error = 'SHA-256 checksum must be a 64-character hexadecimal string.');
      return;
    }
    Navigator.of(context).pop(
      VlmGgufOcrImportResult(
        LocalVlmOcrImportRequest(
          displayName: _nameController.text.trim(),
          modelLocator: model.locator,
          modelFileName: model.displayName,
          mmprojLocator: mmproj.locator,
          mmprojFileName: mmproj.displayName,
          expectedSha256: sha.isEmpty ? null : sha.toLowerCase(),
          setAsActive: _setAsActive,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Import local OCR model',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('import_ocr_submit_button'), enabled: _canSubmit, onPressed: _submit, child: const Text('Import')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Add your own offline OCR model — either a Tesseract .traineddata language pack or a Vision-Language GGUF model paired with its mmproj projector.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          if (widget.onImportZip != null) ...[
            const SizedBox(height: 12),
            ShadButton.outline(
              key: const Key('import_ocr_from_zip_button'),
              width: double.infinity,
              leading: const Icon(Icons.folder_zip_rounded, size: AppIconSize.control),
              onPressed: widget.onImportZip,
              child: const Text('Import exported .zip bundle instead'),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _KindTogglePill(
                  key: const Key('import_ocr_kind_vlm'),
                  label: 'Vision LLM (.gguf)',
                  selected: _kind == _OcrCustomKind.vlmGguf,
                  onTap: () => setState(() {
                    _kind = _OcrCustomKind.vlmGguf;
                    _error = null;
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KindTogglePill(
                  key: const Key('import_ocr_kind_traineddata'),
                  label: 'Tesseract (.traineddata)',
                  selected: _kind == _OcrCustomKind.traineddata,
                  onTap: () => setState(() {
                    _kind = _OcrCustomKind.traineddata;
                    _error = null;
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_kind == _OcrCustomKind.traineddata) ...[
            Text('Tesseract pack (.traineddata)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadButton.secondary(
              key: const Key('import_ocr_pick_traineddata_button'),
              width: double.infinity,
              enabled: !_isPicking,
              leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(
                _pickFile(
                  title: 'Tesseract OCR pack (.traineddata)',
                  extensions: const ['traineddata'],
                  onPicked: (f) => _trainedDataFile = f,
                ),
              ),
              child: Text(
                _trainedDataFile == null
                    ? 'Choose .traineddata file'
                    : '${_trainedDataFile!.displayName}${_trainedDataFile!.sizeBytes != null ? ' (${formatByteSize(_trainedDataFile!.sizeBytes!)})' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 12),
            Text('ISO-639-3 language code (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_ocr_lang_code_input'),
              controller: _langCodeController,
              placeholder: const Text('e.g. fas, eng, ara (inferred from filename if blank)'),
            ),
          ] else ...[
            Text('Display name', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_ocr_vlm_name_input'),
              controller: _nameController,
              placeholder: const Text('e.g. PaddleOCR-VL 1.8 (Q8_0)'),
            ),
            const SizedBox(height: 12),
            Text('Model weights (.gguf)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadButton.secondary(
              key: const Key('import_ocr_pick_vlm_model_button'),
              width: double.infinity,
              enabled: !_isPicking,
              leading: const Icon(Icons.upload_file_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(
                _pickFile(
                  title: 'Vision-Language OCR model (.gguf)',
                  extensions: const ['gguf'],
                  onPicked: (f) {
                    _vlmModelFile = f;
                    if (_nameController.text.trim().isEmpty) {
                      _nameController.text = f.displayName.replaceAll(RegExp(r'\.gguf$', caseSensitive: false), '');
                    }
                  },
                ),
              ),
              child: Text(
                _vlmModelFile == null
                    ? 'Choose model .gguf file'
                    : '${_vlmModelFile!.displayName}${_vlmModelFile!.sizeBytes != null ? ' (${formatByteSize(_vlmModelFile!.sizeBytes!)})' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 12),
            Text('Visual projector (mmproj .gguf)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadButton.secondary(
              key: const Key('import_ocr_pick_vlm_mmproj_button'),
              width: double.infinity,
              enabled: !_isPicking,
              leading: const Icon(Icons.visibility_rounded, size: AppIconSize.control),
              onPressed: () => unawaited(
                _pickFile(title: 'Vision projector (mmproj .gguf)', extensions: const ['gguf'], onPicked: (f) => _vlmMmprojFile = f),
              ),
              child: Text(
                _vlmMmprojFile == null
                    ? 'Choose mmproj .gguf file'
                    : '${_vlmMmprojFile!.displayName}${_vlmMmprojFile!.sizeBytes != null ? ' (${formatByteSize(_vlmMmprojFile!.sizeBytes!)})' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 12),
            Text('Expected model SHA-256 (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('import_ocr_vlm_sha_input'),
              controller: _shaController,
              placeholder: const Text('64-character hex digest'),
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
                        'Activate as preferred Vision OCR model after import',
                        style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
          ],
        ],
      ),
    );
  }
}

/// Dialog allowing users to download a custom OCR model from HTTP(S) URLs —
/// either a Vision-Language GGUF model + `mmproj` projector or a Tesseract `.traineddata` pack.
class CustomUrlOcrDownloadDialog extends StatefulWidget {
  const CustomUrlOcrDownloadDialog({super.key});

  @override
  State<CustomUrlOcrDownloadDialog> createState() => _CustomUrlOcrDownloadDialogState();
}

class _CustomUrlOcrDownloadDialogState extends State<CustomUrlOcrDownloadDialog> {
  final _urlController = TextEditingController();
  final _mmprojUrlController = TextEditingController();
  final _nameController = TextEditingController();
  final _langCodeController = TextEditingController();
  final _shaController = TextEditingController();

  _OcrCustomKind _kind = _OcrCustomKind.vlmGguf;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _mmprojUrlController.dispose();
    _nameController.dispose();
    _langCodeController.dispose();
    _shaController.dispose();
    super.dispose();
  }

  bool _isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.trim().isNotEmpty && uri.userInfo.isEmpty;
  }

  void _submit() {
    final mainUrl = _urlController.text.trim();
    if (!_isValidHttpUrl(mainUrl)) {
      setState(() => _error = 'Enter a valid http:// or https:// direct file URL (without embedded credentials).');
      return;
    }
    final sha = _shaController.text.trim();
    if (sha.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha)) {
      setState(() => _error = 'SHA-256 checksum must be a 64-character hexadecimal string.');
      return;
    }

    if (_kind == _OcrCustomKind.traineddata) {
      final code = _langCodeController.text.trim();
      final name = _nameController.text.trim();
      Navigator.of(context).pop(
        CustomUrlTrainedDataResult(
          url: mainUrl,
          languageCodeOverride: code.isEmpty ? null : code,
          displayName: name.isEmpty ? null : name,
          expectedSha256: sha.isEmpty ? null : sha.toLowerCase(),
        ),
      );
      return;
    }

    final mmprojUrl = _mmprojUrlController.text.trim();
    if (!_isValidHttpUrl(mmprojUrl)) {
      setState(() => _error = 'Enter a valid http:// or https:// mmproj .gguf projector URL.');
      return;
    }

    Navigator.of(context).pop(
      CustomUrlVlmOcrResult(
        CustomUrlVlmOcrDownloadRequest(
          displayName: _nameController.text.trim(),
          modelUrl: mainUrl,
          mmprojUrl: mmprojUrl,
          expectedModelSha256: sha.isEmpty ? null : sha.toLowerCase(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Download OCR model from URL',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('custom_url_ocr_submit_button'), onPressed: _submit, child: const Text('Download')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Download any custom Vision-Language GGUF OCR model (+ mmproj) or Tesseract .traineddata pack directly from Hugging Face or another direct URL.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _KindTogglePill(
                  key: const Key('custom_url_ocr_kind_vlm'),
                  label: 'Vision LLM (.gguf)',
                  selected: _kind == _OcrCustomKind.vlmGguf,
                  onTap: () => setState(() {
                    _kind = _OcrCustomKind.vlmGguf;
                    _error = null;
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _KindTogglePill(
                  key: const Key('custom_url_ocr_kind_traineddata'),
                  label: 'Tesseract (.traineddata)',
                  selected: _kind == _OcrCustomKind.traineddata,
                  onTap: () => setState(() {
                    _kind = _OcrCustomKind.traineddata;
                    _error = null;
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            _kind == _OcrCustomKind.vlmGguf ? 'Direct model .gguf URL' : 'Direct .traineddata URL',
            style: AppDialog.fieldLabelStyle(colors),
          ),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_ocr_main_input'),
            controller: _urlController,
            placeholder: Text(
              _kind == _OcrCustomKind.vlmGguf
                  ? 'https://huggingface.co/.../PaddleOCR-VL-1.8-GGUF.gguf'
                  : 'https://raw.githubusercontent.com/.../fas.traineddata',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_kind == _OcrCustomKind.vlmGguf) ...[
            const SizedBox(height: 12),
            Text('Direct projector mmproj .gguf URL', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_ocr_mmproj_input'),
              controller: _mmprojUrlController,
              placeholder: const Text('https://huggingface.co/.../PaddleOCR-VL-1.8-GGUF-mmproj.gguf'),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
          ] else ...[
            const SizedBox(height: 12),
            Text('ISO-639-3 language code (optional)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('custom_url_ocr_lang_input'),
              controller: _langCodeController,
              placeholder: const Text('e.g. fas, eng, ara'),
            ),
          ],
          const SizedBox(height: 12),
          Text('Display name (optional)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_ocr_name_input'),
            controller: _nameController,
            placeholder: const Text('Derived automatically from filename if blank'),
          ),
          const SizedBox(height: 12),
          Text('Expected SHA-256 checksum (optional)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_ocr_sha_input'),
            controller: _shaController,
            placeholder: const Text('64-character hex digest'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: textTheme.bodySmall!.copyWith(color: colors.destructive)),
          ],
        ],
      ),
    );
  }
}

class _KindTogglePill extends StatelessWidget {
  const _KindTogglePill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.primary : colors.secondary,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium!.copyWith(
                    color: selected ? colors.primaryForeground : colors.foreground,
                    leadingDistribution: TextLeadingDistribution.even,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
