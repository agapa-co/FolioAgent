import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/settings/widgets/settings_option_button.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/ai/ocr_providers.dart';
import 'package:folio_agent/providers/search/search_settings_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> Search & OCR`.
List<Widget> buildSearchOcrSettingsSections(BuildContext context, WidgetRef ref, {required VoidCallback onOpenLocalModels}) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final searchConfig = ref.watch(searchSettingsProvider);
  final ocrConfig = ref.watch(ocrSettingsProvider);
  final ocrStatusAsync = ref.watch(ocrEngineStatusProvider);
  final ocrStatus = ocrStatusAsync.asData?.value;
  final activeEmbedding = ref.watch(activeEmbeddingModelProvider).asData?.value;
  final activeReranker = ref.watch(activeRerankerModelProvider).asData?.value;
  final skippedOcrCount = ref.watch(skippedOcrDocumentsCountProvider);

  final selectedLangLabels = ocrConfig.effectiveLanguages.map(OcrLanguageCatalog.displayNameFor).join(', ');
  final semanticPct = (searchConfig.clampedSemanticWeight * 100).round();
  final keywordPct = 100 - semanticPct;

  return [
    SettingsSection(
      header: 'Search',
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.speed_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Performance profile', style: textTheme.bodyLarge)),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                searchConfig.profile.summary,
                key: const Key('settings_profile_summary'),
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (var i = 0; i < SearchPerformanceProfile.values.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: SettingsOptionButton(
                        key: Key('search_profile_${SearchPerformanceProfile.values[i].name}'),
                        label: SearchPerformanceProfile.values[i].label,
                        selected: searchConfig.profile == SearchPerformanceProfile.values[i],
                        onTap: () =>
                            unawaited(ref.read(searchSettingsProvider.notifier).setPerformanceProfile(SearchPerformanceProfile.values[i])),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.tune_rounded, size: AppIconSize.standard, color: colors.foreground),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Hybrid ranking balance', style: textTheme.bodyLarge)),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Keyword $keywordPct% · Semantic $semanticPct%',
                key: const Key('settings_hybrid_weight_label'),
                style: textTheme.labelMedium!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
              const SizedBox(height: 4),
              Text(
                'Adjusts relative blend between exact FTS5 keyword matches and local semantic similarity.',
                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
              ),
              Semantics(
                label: 'Hybrid ranking semantic weight',
                child: Slider(
                  key: const Key('settings_hybrid_weight_slider'),
                  value: searchConfig.clampedSemanticWeight,
                  min: 0.0,
                  max: 1.0,
                  divisions: 20,
                  semanticFormatterCallback: (v) => '${(v * 100).round()}% semantic',
                  activeColor: colors.primary,
                  inactiveColor: colors.secondary,
                  onChanged: (value) => unawaited(ref.read(searchSettingsProvider.notifier).setSemanticWeight(value)),
                ),
              ),
            ],
          ),
        ),
        SettingsTile(
          key: const Key('settings_reranker_tile'),
          icon: Icons.auto_awesome_rounded,
          title: 'Local cross-encoder reranker',
          subtitle: activeReranker != null
              ? 'Active model: ${activeReranker.name}'
              : 'Install an optional reranker in Local Models -> Reranker for High quality precision',
          trailing: ShadSwitch(
            key: const Key('settings_reranker_switch'),
            value: searchConfig.enableReranker,
            onChanged: (value) => unawaited(ref.read(searchSettingsProvider.notifier).setEnableReranker(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(searchSettingsProvider.notifier).setEnableReranker(!searchConfig.enableReranker)),
        ),
        SettingsTile(
          key: const Key('settings_reembed_library_tile'),
          icon: Icons.hub_rounded,
          title: activeEmbedding != null ? 'Embedding model' : 'No active embedding model',
          subtitle: activeEmbedding != null
              ? 'Active: ${activeEmbedding.name} · Manage models or re-embed in Local Models'
              : 'Keyword search stays active offline. Install an ONNX embedding model in Local Models for semantic search.',
          trailing: activeEmbedding == null
              ? ShadButton.secondary(
                  key: const Key('settings_open_models_button'),
                  size: ShadButtonSize.sm,
                  onPressed: () {
                    ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.embedding);
                    onOpenLocalModels();
                  },
                  child: const Text('Models'),
                )
              : null,
          showChevron: activeEmbedding != null,
          onTap: () {
            ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.embedding);
            onOpenLocalModels();
          },
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Offline OCR',
      children: [
        SettingsTile(
          key: const Key('settings_ocr_enabled_tile'),
          icon: Icons.document_scanner_rounded,
          title: 'Enable offline OCR',
          subtitle: 'Extract searchable text from local images and scanned documents with zero cloud transmission',
          trailing: ShadSwitch(
            key: const Key('settings_ocr_enabled_switch'),
            value: ocrConfig.enabled,
            onChanged: (value) => unawaited(ref.read(ocrSettingsProvider.notifier).setEnabled(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(ocrSettingsProvider.notifier).setEnabled(!ocrConfig.enabled)),
        ),
        SettingsTile(
          key: const Key('settings_ocr_scanned_pdf_tile'),
          icon: Icons.picture_as_pdf_rounded,
          title: 'Auto-OCR scanned PDFs',
          subtitle: 'Automatically recognize all PDF pages that lack a selectable text layer during indexing',
          trailing: ShadSwitch(
            key: const Key('settings_ocr_scanned_pdf_switch'),
            value: ocrConfig.autoOcrScannedPdfs,
            enabled: ocrConfig.enabled,
            onChanged: (value) => unawaited(ref.read(ocrSettingsProvider.notifier).setAutoOcrScannedPdfs(value)),
          ),
          showChevron: false,
          onTap: ocrConfig.enabled
              ? () => unawaited(ref.read(ocrSettingsProvider.notifier).setAutoOcrScannedPdfs(!ocrConfig.autoOcrScannedPdfs))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_ocr_embedded_images_tile'),
          icon: Icons.photo_library_rounded,
          title: 'OCR images inside documents',
          subtitle: 'Also extract text from embedded pictures and diagrams inside PDF, Word, PowerPoint, Excel & EPUB files',
          trailing: ShadSwitch(
            key: const Key('settings_ocr_embedded_images_switch'),
            value: ocrConfig.ocrEmbeddedImages,
            enabled: ocrConfig.enabled,
            onChanged: (value) => unawaited(ref.read(ocrSettingsProvider.notifier).setOcrEmbeddedImages(value)),
          ),
          showChevron: false,
          onTap: ocrConfig.enabled
              ? () => unawaited(ref.read(ocrSettingsProvider.notifier).setOcrEmbeddedImages(!ocrConfig.ocrEmbeddedImages))
              : null,
        ),
        SettingsTile(
          key: const Key('settings_ocr_engine_preference_tile'),
          icon: Icons.memory_rounded,
          title: 'Preferred OCR engine',
          subtitle: ocrConfig.enginePreference.displayLabel,
          onTap: () => unawaited(_openOcrEnginePreferenceDialog(context, ref, ocrConfig.enginePreference)),
        ),
        SettingsTile(
          key: const Key('settings_ocr_languages_tile'),
          icon: Icons.translate_rounded,
          title: 'OCR languages',
          subtitle: selectedLangLabels,
          onTap: () => unawaited(_openOcrLanguagesDialog(context, ref, ocrStatus)),
        ),
        SettingsTile(
          key: const Key('settings_ocr_status_tile'),
          icon: Icons.offline_bolt_rounded,
          title: ocrStatus != null && ocrStatus.isAvailable ? 'Active OCR: ${ocrStatus.engineName}' : 'Offline OCR engine',
          subtitle: ocrStatusAsync.when(
            loading: () => 'Checking local offline OCR engine...',
            error: (err, _) => 'Unable to inspect local OCR engine: $err',
            data: (s) => s.statusMessage ?? (s.isAvailable ? 'Ready offline' : 'Unavailable locally'),
          ),
          trailing: ocrStatusAsync.when(
            loading: () => const StatusPill(label: 'Checking', tone: StatusPillTone.neutral),
            error: (_, _) => const StatusPill(label: 'Error', tone: StatusPillTone.destructive),
            data: (s) => StatusPill(
              key: const Key('settings_ocr_status_pill'),
              label: s.runtimeStateLabel,
              tone: !s.isAvailable
                  ? StatusPillTone.warning
                  : (s.isProcessing ? StatusPillTone.primary : StatusPillTone.success),
              filled: s.isAvailable,
            ),
          ),
          showChevron: false,
        ),
        if (skippedOcrCount > 0 && ocrConfig.enabled && (ocrStatus?.isAvailable ?? false))
          SettingsTile(
            key: const Key('settings_requeue_skipped_ocr_tile'),
            icon: Icons.refresh_rounded,
            title: 'Re-index $skippedOcrCount skipped document${skippedOcrCount == 1 ? '' : 's'} with OCR',
            subtitle: 'Previously skipped scanned PDFs and images can now be processed offline',
            trailing: ShadButton(
              key: const Key('settings_requeue_skipped_ocr_button'),
              size: ShadButtonSize.sm,
              onPressed: () => unawaited(_reindexSkippedOcr(ref)),
              child: const Text('Re-index'),
            ),
            showChevron: false,
          ),
        SettingsTile(
          key: const Key('settings_ocr_install_packs_tile'),
          icon: Icons.download_rounded,
          title: 'OCR models & language packs',
          subtitle: 'Download or import VLM, ONNX & Tesseract packs in Local Models',
          onTap: () {
            ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.ocr);
            onOpenLocalModels();
          },
        ),
      ],
    ),
  ];
}

Future<void> _openOcrLanguagesDialog(BuildContext context, WidgetRef ref, OcrEngineStatus? status) async {
  final installed = status?.availableLanguages ?? const <OcrLanguagePack>[];
  final current = ref.read(ocrSettingsProvider).effectiveLanguages;

  final selected = await showDialog<List<String>>(
    context: context,
    builder: (_) => _OcrLanguagePickerDialog(installedLanguages: installed, initialSelectedCodes: current),
  );
  if (selected != null) {
    await ref.read(ocrSettingsProvider.notifier).setLanguages(selected);
  }
}

Future<void> _openOcrEnginePreferenceDialog(BuildContext context, WidgetRef ref, OcrEnginePreference current) async {
  final selected = await showDialog<OcrEnginePreference>(
    context: context,
    builder: (dialogContext) => AppDialog(
      title: 'Preferred offline OCR engine',
      actions: [ShadButton.ghost(size: ShadButtonSize.sm, onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel'))],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Choose whether to prefer Vision-Language GGUF OCR (LightOnOCR, GLM-OCR, dots.ocr, Qwen 3.5, etc.), OCRia-nano ONNX, or platform/Tesseract OCR.',
            style: Theme.of(dialogContext).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final pref in OcrEnginePreference.values)
            InkWell(
              borderRadius: BorderRadius.circular(AppRadii.md),
              onTap: () => Navigator.of(dialogContext).pop(pref),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 12),
                child: Row(
                  children: [
                    Expanded(child: Text(pref.displayLabel, style: Theme.of(dialogContext).textTheme.bodyMedium)),
                    if (pref == current) const Icon(Icons.check_rounded, size: AppIconSize.control),
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
  if (selected != null && selected != current) {
    await ref.read(ocrSettingsProvider.notifier).setEnginePreference(selected);
  }
}

Future<void> _reindexSkippedOcr(WidgetRef ref) async {
  try {
    final count = await ref.read(indexingControllerProvider.notifier).reindexSkippedOcrDocuments();
    if (count > 0) {
      showAppToast('Re-indexed $count previously skipped document${count == 1 ? '' : 's'} with OCR', type: ToastificationType.success);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  }
}

class _OcrLanguagePickerDialog extends StatefulWidget {
  const _OcrLanguagePickerDialog({required this.installedLanguages, required this.initialSelectedCodes});

  final List<OcrLanguagePack> installedLanguages;
  final List<String> initialSelectedCodes;

  @override
  State<_OcrLanguagePickerDialog> createState() => _OcrLanguagePickerDialogState();
}

class _OcrLanguagePickerDialogState extends State<_OcrLanguagePickerDialog> {
  late final Set<String> _selected = Set<String>.of(widget.initialSelectedCodes);
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggle(String code) {
    setState(() {
      if (_selected.contains(code)) {
        if (_selected.length > 1) {
          _selected.remove(code);
        }
      } else {
        _selected.add(code);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    const suggestedCatalog = [
      OcrLanguagePack(code: 'eng', displayName: 'English', isInstalled: false, source: 'Installable in Local Models -> OCR'),
      OcrLanguagePack(code: 'fas', displayName: 'Persian (Farsi)', isInstalled: false, source: 'Installable in Local Models -> OCR'),
      OcrLanguagePack(code: 'ara', displayName: 'Arabic', isInstalled: false, source: 'Installable in Local Models -> OCR'),
      OcrLanguagePack(code: 'deu', displayName: 'German', isInstalled: false, source: 'Installable in Local Models -> OCR'),
      OcrLanguagePack(code: 'fra', displayName: 'French', isInstalled: false, source: 'Installable in Local Models -> OCR'),
      OcrLanguagePack(code: 'spa', displayName: 'Spanish', isInstalled: false, source: 'Installable in Local Models -> OCR'),
    ];
    final installedCodes = {for (final p in widget.installedLanguages) p.code};
    final allPacks = <OcrLanguagePack>[
      ...widget.installedLanguages,
      for (final suggestion in suggestedCatalog)
        if (!installedCodes.contains(suggestion.code)) suggestion,
    ];
    final normalized = _query.trim().toLowerCase();
    final packs = normalized.isEmpty
        ? allPacks
        : [
            for (final pack in allPacks)
              if (pack.displayName.toLowerCase().contains(normalized) || pack.code.toLowerCase().contains(normalized)) pack,
          ];

    return AppDialog(
      title: 'Offline OCR languages',
      maxWidth: 420,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('ocr_languages_save_button'),
          onPressed: () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('Save'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.installedLanguages.isNotEmpty
                ? '${_selected.length} selected · Choose locally installed offline language packs.'
                : 'No local language packs detected yet. Select preferred OCR languages for when a pack is installed.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          if (allPacks.length > 6) ...[
            const SizedBox(height: 8),
            ShadInput(
              key: const Key('ocr_languages_search_input'),
              controller: _searchController,
              placeholder: const Text('Filter languages...'),
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              constraints: const BoxConstraints(minHeight: 40),
              leading: Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Icon(Icons.search_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
          ],
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: packs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final pack = packs[index];
                final checked = _selected.contains(pack.code);
                return Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('ocr_lang_option_${pack.code}'),
                    onTap: () => _toggle(pack.code),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 8),
                      child: Row(
                        children: [
                          ShadCheckbox(value: checked, onChanged: (_) => _toggle(pack.code)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(pack.displayName, style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
                                if (pack.source != null)
                                  Text(
                                    '${pack.code} · ${pack.source}',
                                    style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusPill(
                            label: pack.isInstalled ? 'Installed' : 'Not installed',
                            tone: pack.isInstalled ? StatusPillTone.success : StatusPillTone.neutral,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
