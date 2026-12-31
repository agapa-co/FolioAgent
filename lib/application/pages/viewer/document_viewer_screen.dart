import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/viewer/formats/audio_transcript_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/code_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/csv_table_viewer.dart';
import 'package:folio_agent/application/pages/viewer/formats/docx_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/email_web_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/epub_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/image_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/pdf_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/pptx_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/spreadsheet_viewer_screen.dart';
import 'package:folio_agent/application/pages/viewer/formats/text_markdown_viewer.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/search/entities/document_navigation_target.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/documents_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/viewer/viewer_providers.dart';
import 'package:folio_agent/services/indexing/folder_discovery_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

/// Unified internal document viewer screen.
///
/// Always reads directly from the original file via [IFileSystemAdapter] and
/// displays an explicit Ink recovery flow (including moved/renamed file hints
/// and Android SAF permission re-grant) whenever the original file is missing,
/// moved, or has had OS read permissions revoked.
class DocumentViewerScreen extends ConsumerWidget {
  const DocumentViewerScreen({
    super.key,
    required this.documentId,
    this.initialTarget,
    this.embedded = false,
    this.onCloseEmbedded,
    this.onExpandEmbedded,
    this.initialFindQuery,
    this.onFindQueryChanged,
    this.syncScrollFraction,
    this.syncScrollEnabled = false,
    this.onDocumentLoaded,
  });

  final String documentId;
  final DocumentNavigationTarget? initialTarget;

  /// When `true`, renders inside a desktop split-pane preview with
  /// a compact header offering "Open full screen" and "Close preview" controls.
  final bool embedded;
  final VoidCallback? onCloseEmbedded;
  final VoidCallback? onExpandEmbedded;
  final String? initialFindQuery;
  final ValueChanged<String>? onFindQueryChanged;
  final ValueNotifier<double>? syncScrollFraction;
  final bool syncScrollEnabled;
  final ValueChanged<IndexedDocument>? onDocumentLoaded;

  Future<void> _openExternally(WidgetRef ref, IndexedDocument document) async {
    try {
      await ref.read(documentOpenerProvider).openExternally(document.locator, mimeType: document.mimeType);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _rescanParentFolder(WidgetRef ref, IndexedDocument document) async {
    try {
      await ref.read(foldersControllerProvider.notifier).rescanFolder(document.folderId);
      ref.invalidate(documentAvailabilityProvider(document.locator));
      ref.invalidate(documentViewerDataProvider(document.id));
      showAppToast('Rescanned folder', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _regrantFolderAccess(WidgetRef ref, IndexedDocument document) async {
    try {
      final result = await ref.read(foldersControllerProvider.notifier).regrantFolderAccess(document.folderId);
      if (result == null) return;
      ref.invalidate(documentAvailabilityProvider(document.locator));
      ref.invalidate(documentViewerDataProvider(document.id));
      showAppToast('Folder access restored', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _relinkMovedFile(BuildContext context, WidgetRef ref, IndexedDocument document, MovedFileHint hint) async {
    try {
      if (hint.existingDocumentId != null && hint.existingDocumentId != document.id) {
        if (!context.mounted) return;
        context.replace('/viewer/${Uri.encodeComponent(hint.existingDocumentId!)}', extra: initialTarget);
        return;
      }
      await ref.read(folderDiscoveryServiceProvider).relinkMovedDocument(document, hint);
      ref.invalidate(documentAvailabilityProvider(document.locator));
      ref.invalidate(documentAvailabilityProvider(hint.locator));
      ref.invalidate(documentViewerDataProvider(document.id));
      showAppToast('Relinked to "${hint.fileName}"', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  Future<void> _removeFromIndex(BuildContext context, WidgetRef ref, IndexedDocument document) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Remove document from index?',
      message:
          'Removes "${document.fileName}" and its extracted chunks from FolioAgent\'s local index. No files on your device are deleted.',
      confirmLabel: 'Remove',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await ref.read(documentRepositoryProvider).deleteDocumentsByIds([document.id]);
    showAppToast('Removed "${document.fileName}" from index');
    if (context.mounted) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/documents');
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final stateAsync = ref.watch(documentViewerDataProvider(documentId));
    if (onDocumentLoaded != null) {
      ref.listen<AsyncValue<ViewerLoadState>>(documentViewerDataProvider(documentId), (_, next) {
        if (!next.hasValue) return;
        final loadedDoc = switch (next.requireValue) {
          ViewerLoadedPdf(document: final d) => d,
          ViewerLoadedDocx(document: final d) => d,
          ViewerLoadedXlsx(document: final d) => d,
          ViewerLoadedPptx(document: final d) => d,
          ViewerLoadedEpub(document: final d) => d,
          ViewerLoadedWebEmail(document: final d) => d,
          ViewerLoadedAudio(document: final d) => d,
          ViewerLoadedImage(document: final d) => d,
          ViewerLoadedCode(document: final d) => d,
          ViewerLoadedText(document: final d) => d,
          ViewerLoadedCsv(document: final d) => d,
          ViewerSourceUnavailable(document: final d) => d,
          ViewerUnsupportedFormat(document: final d) => d,
          ViewerDocumentNotFound() => null,
        };
        if (loadedDoc != null) {
          onDocumentLoaded!(loadedDoc);
        }
      });
    }
    // Capture repository reference during build so child viewers can safely persist
    // reading state from dispose() without calling ref.read on a deactivated element.
    final readingStateRepo = ref.read(readingStateRepositoryProvider);
    void saveReadingState(DocumentReadingState readingState) {
      unawaited(readingStateRepo.saveReadingState(readingState).catchError((_) {}));
    }

    final viewerBody = stateAsync.when(
      loading: () => Scaffold(
        backgroundColor: colors.background,
        appBar: AppBar(
          backgroundColor: colors.background,
          title: Text('Loading document...', style: textTheme.titleMedium),
        ),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => Scaffold(
        backgroundColor: colors.ground,
        appBar: AppBar(
          backgroundColor: colors.ground,
          title: Text('Document viewer', style: textTheme.titleMedium),
        ),
        body: CenteredPageBody(
          child: EmptyState(icon: Icons.error_outline_rounded, title: 'Could not open document', subtitle: error.toString()),
        ),
      ),
      data: (state) => switch (state) {
        ViewerLoadedPdf() => PdfViewerScreen(
          document: state.document,
          folderName: state.folderName,
          filePath: state.filePath,
          pdfBytes: state.pdfBytes,
          ocrBlocksByPage: state.ocrBlocksByPage,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedDocx() => DocxViewerScreen(
          document: state.document,
          folderName: state.folderName,
          model: state.model,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedXlsx() => SpreadsheetViewerScreen(
          document: state.document,
          folderName: state.folderName,
          workbook: state.workbook,
          encoding: 'ooxml-utf-8',
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedPptx() => PptxViewerScreen(
          document: state.document,
          folderName: state.folderName,
          model: state.model,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedEpub() => EpubViewerScreen(
          document: state.document,
          folderName: state.folderName,
          book: state.book,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedWebEmail() => EmailWebViewerScreen(
          document: state.document,
          folderName: state.folderName,
          model: state.model,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedAudio() => AudioTranscriptViewerScreen(
          document: state.document,
          folderName: state.folderName,
          durationMs: state.durationMs,
          waveformPeaks: state.waveformPeaks,
          segments: state.segments,
          initialTarget: initialTarget,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedImage() => ImageViewerScreen(
          document: state.document,
          folderName: state.folderName,
          imageBytes: state.imageBytes,
          imageFormat: state.imageFormat,
          imageWidth: state.imageWidth,
          imageHeight: state.imageHeight,
          ocrBlocks: state.ocrBlocks,
          initialTarget: initialTarget,
          onReindex: () async {
            await ref.read(indexingControllerProvider.notifier).reindexDocument(state.document.id);
            ref.invalidate(documentViewerDataProvider(state.document.id));
            showAppToast('Updated offline OCR text', type: ToastificationType.success);
          },
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedCode() => CodeViewerScreen(
          document: state.document,
          folderName: state.folderName,
          rawText: state.rawText,
          encoding: state.encoding,
          language: state.language,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          initialFindQuery: initialFindQuery,
          onFindQueryChanged: onFindQueryChanged,
          syncScrollFraction: syncScrollFraction,
          syncScrollEnabled: syncScrollEnabled,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedText() => TextMarkdownViewer(
          document: state.document,
          folderName: state.folderName,
          rawText: state.rawText,
          encoding: state.encoding,
          isMarkdown: state.isMarkdown,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          initialFindQuery: initialFindQuery,
          onFindQueryChanged: onFindQueryChanged,
          syncScrollFraction: syncScrollFraction,
          syncScrollEnabled: syncScrollEnabled,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerLoadedCsv() => CsvTableViewer(
          document: state.document,
          folderName: state.folderName,
          table: state.table,
          encoding: state.encoding,
          initialTarget: initialTarget,
          initialReadingState: state.readingState,
          onReadingStateChanged: saveReadingState,
          onOpenExternally: () => unawaited(_openExternally(ref, state.document)),
        ),
        ViewerSourceUnavailable() => _SourceUnavailableScreen(
          state: state,
          onRescan: () => unawaited(_rescanParentFolder(ref, state.document)),
          onRelocate: () => unawaited(_regrantFolderAccess(ref, state.document)),
          onRelinkMoved: state.movedHint == null ? null : () => unawaited(_relinkMovedFile(context, ref, state.document, state.movedHint!)),
          onRemove: () => unawaited(_removeFromIndex(context, ref, state.document)),
        ),
        ViewerUnsupportedFormat() => Scaffold(
          backgroundColor: colors.ground,
          appBar: AppBar(
            backgroundColor: colors.ground,
            title: Text(state.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          body: CenteredPageBody(
            child: EmptyState(
              key: const Key('viewer_unsupported_format'),
              icon: Icons.insert_drive_file_rounded,
              title: 'Open in system app',
              subtitle: state.message,
              action: ShadButton(
                leading: const Icon(Icons.open_in_new_rounded, size: AppIconSize.control),
                onPressed: () => unawaited(_openExternally(ref, state.document)),
                child: const Text('Open externally'),
              ),
            ),
          ),
        ),
        ViewerDocumentNotFound() => Scaffold(
          backgroundColor: colors.ground,
          appBar: AppBar(
            backgroundColor: colors.ground,
            title: Text('Document not found', style: textTheme.titleMedium),
          ),
          body: CenteredPageBody(
            child: EmptyState(
              key: const Key('viewer_not_found'),
              icon: Icons.description_rounded,
              title: 'Document no longer indexed',
              subtitle: 'This file was removed from your FolioAgent library.',
              action: ShadButton.secondary(
                onPressed: () {
                  if (onCloseEmbedded != null) {
                    onCloseEmbedded!();
                  } else if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/documents');
                  }
                },
                child: const Text('Back to Documents'),
              ),
            ),
          ),
        ),
      },
    );

    if (!embedded) return viewerBody;

    return Column(
      key: const Key('embedded_document_viewer_pane'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: colors.ground,
          padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
          child: Row(
            children: [
              Icon(Icons.visibility_rounded, size: AppIconSize.control, color: colors.mutedForeground),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Live Document Preview',
                  style: textTheme.titleSmall!.copyWith(color: colors.mutedForeground),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (onExpandEmbedded != null)
                IconButton(
                  key: const Key('embedded_viewer_expand_button'),
                  tooltip: 'Open full screen',
                  icon: const Icon(Icons.open_in_full_rounded, size: AppIconSize.control),
                  onPressed: onExpandEmbedded,
                ),
              if (onCloseEmbedded != null)
                IconButton(
                  key: const Key('embedded_viewer_close_button'),
                  tooltip: 'Close preview',
                  icon: const Icon(Icons.close_rounded, size: AppIconSize.control),
                  onPressed: onCloseEmbedded,
                ),
            ],
          ),
        ),
        Expanded(child: viewerBody),
      ],
    );
  }
}

class _SourceUnavailableScreen extends StatelessWidget {
  const _SourceUnavailableScreen({
    required this.state,
    required this.onRescan,
    required this.onRelocate,
    this.onRelinkMoved,
    required this.onRemove,
  });

  final ViewerSourceUnavailable state;
  final VoidCallback onRescan;
  final VoidCallback onRelocate;
  final VoidCallback? onRelinkMoved;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final (String title, IconData icon, String badge) = switch (state.status) {
      FileAvailabilityStatus.permissionRevoked => ('Folder permission revoked', Icons.lock_rounded, 'Permission revoked'),
      FileAvailabilityStatus.missing => ('Original file missing', Icons.link_off_rounded, 'File missing'),
      _ => ('Original file unavailable', Icons.error_outline_rounded, 'Access error'),
    };

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Text(state.document.fileName, style: textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: CenteredPageBody(
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 32),
          children: [
            if (state.movedHint != null && onRelinkMoved != null) ...[
              DecoratedBox(
                key: const Key('viewer_moved_file_hint'),
                decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
                child: Padding(
                  padding: const EdgeInsetsDirectional.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.drive_file_move_rounded, size: AppIconSize.standard, color: colors.success),
                          const SizedBox(width: 12),
                          Expanded(child: Text('Moved or renamed file found', style: textTheme.titleMedium)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'An identical file (matching SHA-256 content hash) was detected at a new location:',
                        style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsetsDirectional.all(12),
                        decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
                        child: SelectableText(
                          state.movedHint!.relativePath,
                          style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                        ),
                      ),
                      const SizedBox(height: 16),
                      ShadButton(
                        key: const Key('viewer_relink_moved_button'),
                        size: ShadButtonSize.sm,
                        leading: const Icon(Icons.link_rounded, size: AppIconSize.control),
                        onPressed: onRelinkMoved,
                        child: const Text('Relink & open'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            DecoratedBox(
              key: const Key('viewer_source_unavailable'),
              decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(icon, size: AppIconSize.standard, color: colors.destructive),
                        const SizedBox(width: 12),
                        Expanded(child: Text(title, style: textTheme.titleLarge)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    StatusPill(label: badge, tone: StatusPillTone.destructive, filled: true),
                    const SizedBox(height: 12),
                    Text(state.message, style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
                    const SizedBox(height: 8),
                    Text(
                      'FolioAgent only opens verified original files and never silently presents cached text as the original document.',
                      style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                    ),
                    const SizedBox(height: 16),
                    Text('Stored location (${state.folderName})', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsetsDirectional.all(12),
                      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.sm)),
                      child: SelectableText(
                        state.document.locator.displayPath,
                        style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ShadButton(
                          key: const Key('viewer_recover_rescan'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.sync_rounded, size: AppIconSize.control),
                          onPressed: onRescan,
                          child: const Text('Rescan folder'),
                        ),
                        ShadButton.secondary(
                          key: const Key('viewer_recover_relocate'),
                          size: ShadButtonSize.sm,
                          leading: const Icon(Icons.folder_open_rounded, size: AppIconSize.control),
                          onPressed: onRelocate,
                          child: const Text('Re-grant access'),
                        ),
                        ShadButton.ghost(
                          key: const Key('viewer_recover_remove'),
                          size: ShadButtonSize.sm,
                          foregroundColor: colors.destructive,
                          leading: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                          onPressed: onRemove,
                          child: const Text('Remove from index'),
                        ),
                      ],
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
