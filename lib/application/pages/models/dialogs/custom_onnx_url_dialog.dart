import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/models/model_role.dart';
import 'package:folio_agent/services/models/managers/embedding_model_manager.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

enum _CustomOnnxPreset { e5Multilingual, miniLmMultilingual, custom }

/// Dialog for downloading a custom ONNX Embedding or Reranker model + companion
/// tokenizer (`tokenizer.json`) from user-specified HTTP(S) URLs.
class CustomUrlOnnxDownloadDialog extends StatefulWidget {
  const CustomUrlOnnxDownloadDialog({super.key, required this.initialRole});

  final ModelRole initialRole;

  @override
  State<CustomUrlOnnxDownloadDialog> createState() => _CustomUrlOnnxDownloadDialogState();
}

class _CustomUrlOnnxDownloadDialogState extends State<CustomUrlOnnxDownloadDialog> {
  final _modelUrlController = TextEditingController();
  final _tokenizerUrlController = TextEditingController();
  final _nameController = TextEditingController();
  final _shaController = TextEditingController();

  late ModelRole _role = widget.initialRole == ModelRole.reranker ? ModelRole.reranker : ModelRole.embedding;
  _CustomOnnxPreset _preset = _CustomOnnxPreset.e5Multilingual;
  String? _error;

  @override
  void dispose() {
    _modelUrlController.dispose();
    _tokenizerUrlController.dispose();
    _nameController.dispose();
    _shaController.dispose();
    super.dispose();
  }

  bool _isValidHttpUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null && (uri.scheme == 'https' || uri.scheme == 'http') && uri.host.trim().isNotEmpty && uri.userInfo.isEmpty;
  }

  void _submit() {
    final modelUrl = _modelUrlController.text.trim();
    final tokenizerUrl = _tokenizerUrlController.text.trim();
    if (!_isValidHttpUrl(modelUrl)) {
      setState(() => _error = 'Enter a valid http:// or https:// direct .onnx model URL.');
      return;
    }
    if (!_isValidHttpUrl(tokenizerUrl)) {
      setState(() => _error = 'Enter a valid http:// or https:// direct tokenizer.json URL.');
      return;
    }
    final sha = _shaController.text.trim();
    if (sha.isNotEmpty && !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(sha)) {
      setState(() => _error = 'SHA-256 checksum must be a 64-character hexadecimal string.');
      return;
    }

    final arch = switch (_preset) {
      _CustomOnnxPreset.e5Multilingual => 'xlm-roberta-e5',
      _CustomOnnxPreset.miniLmMultilingual => 'bert-minilm',
      _CustomOnnxPreset.custom => 'onnx-transformer',
    };

    Navigator.of(context).pop(
      CustomUrlOnnxDownloadRequest(
        displayName: _nameController.text.trim(),
        role: _role,
        modelUrl: modelUrl,
        tokenizerUrl: tokenizerUrl,
        architecture: arch,
        queryPrefix: _role == ModelRole.embedding && _preset == _CustomOnnxPreset.e5Multilingual ? 'query: ' : null,
        passagePrefix: _role == ModelRole.embedding && _preset == _CustomOnnxPreset.e5Multilingual ? 'passage: ' : null,
        maxSequenceLength: _preset == _CustomOnnxPreset.miniLmMultilingual ? 128 : 512,
        expectedSha256: sha.isEmpty ? null : sha.toLowerCase(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      title: 'Download ONNX model from URL',
      maxWidth: 460,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(key: const Key('custom_url_onnx_submit_button'), onPressed: _submit, child: const Text('Download')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Download any Hugging Face ONNX embedding or reranker model alongside its tokenizer.json with resumable transfer and optional SHA-256 verification.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _OnnxUrlPill(
                  key: const Key('custom_url_onnx_role_embedding'),
                  label: 'Embedding',
                  selected: _role == ModelRole.embedding,
                  onTap: () => setState(() => _role = ModelRole.embedding),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _OnnxUrlPill(
                  key: const Key('custom_url_onnx_role_reranker'),
                  label: 'Reranker',
                  selected: _role == ModelRole.reranker,
                  onTap: () => setState(() => _role = ModelRole.reranker),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Direct .onnx model URL', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_onnx_model_input'),
            controller: _modelUrlController,
            placeholder: const Text('https://huggingface.co/.../onnx/model_quantized.onnx'),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          Text('Direct tokenizer.json URL', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_onnx_tokenizer_input'),
            controller: _tokenizerUrlController,
            placeholder: const Text('https://huggingface.co/.../tokenizer.json'),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          Text('Display name (optional)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_onnx_name_input'),
            controller: _nameController,
            placeholder: const Text('Derived automatically from filename if blank'),
          ),
          if (_role == ModelRole.embedding) ...[
            const SizedBox(height: 12),
            Text('Prompt & pooling preset', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _OnnxUrlPill(
                  label: 'Multilingual E5',
                  selected: _preset == _CustomOnnxPreset.e5Multilingual,
                  onTap: () => setState(() => _preset = _CustomOnnxPreset.e5Multilingual),
                ),
                _OnnxUrlPill(
                  label: 'MiniLM',
                  selected: _preset == _CustomOnnxPreset.miniLmMultilingual,
                  onTap: () => setState(() => _preset = _CustomOnnxPreset.miniLmMultilingual),
                ),
                _OnnxUrlPill(
                  label: 'Custom',
                  selected: _preset == _CustomOnnxPreset.custom,
                  onTap: () => setState(() => _preset = _CustomOnnxPreset.custom),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text('Expected SHA-256 checksum (optional)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('custom_url_onnx_sha_input'),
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

class _OnnxUrlPill extends StatelessWidget {
  const _OnnxUrlPill({super.key, required this.label, required this.selected, required this.onTap});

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
