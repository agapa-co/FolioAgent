import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Guided high-value document workflow picker.
///
/// Supports: Summarize document, Summarize folder, Compare 2+ documents,
/// Extract structured data, Explain technical document, and Export Markdown report.
Future<PendingAgentWorkflow?> showGuidedWorkflowDialog(
  BuildContext context, {
  required AgentWorkflowKind kind,
  required List<IndexedFolder> folders,
  required List<IndexedDocument> documents,
  IndexedDocument? preselectedDocument,
}) {
  return showDialog<PendingAgentWorkflow>(
    context: context,
    builder: (_) => _GuidedWorkflowDialog(kind: kind, folders: folders, documents: documents, preselectedDocument: preselectedDocument),
  );
}

class _GuidedWorkflowDialog extends StatefulWidget {
  const _GuidedWorkflowDialog({required this.kind, required this.folders, required this.documents, this.preselectedDocument});

  final AgentWorkflowKind kind;
  final List<IndexedFolder> folders;
  final List<IndexedDocument> documents;
  final IndexedDocument? preselectedDocument;

  @override
  State<_GuidedWorkflowDialog> createState() => _GuidedWorkflowDialogState();
}

class _GuidedWorkflowDialogState extends State<_GuidedWorkflowDialog> {
  final TextEditingController _topicController = TextEditingController();
  final TextEditingController _filenameController = TextEditingController();

  String? _selectedDocumentId;
  String? _selectedFolderId;
  final Set<String> _compareDocIds = {};

  @override
  void initState() {
    super.initState();
    final indexed = _indexedDocs;
    if (widget.preselectedDocument != null) {
      _selectedDocumentId = widget.preselectedDocument!.id;
      _compareDocIds.add(widget.preselectedDocument!.id);
      if (indexed.length >= 2) {
        for (final doc in indexed) {
          if (doc.id != widget.preselectedDocument!.id) {
            _compareDocIds.add(doc.id);
            break;
          }
        }
      }
    } else if (indexed.isNotEmpty) {
      _selectedDocumentId = indexed.first.id;
      if (widget.kind == AgentWorkflowKind.compareDocuments) {
        for (final doc in indexed.take(2)) {
          _compareDocIds.add(doc.id);
        }
      }
    }
    if (widget.folders.isNotEmpty) {
      _selectedFolderId = widget.folders.first.id;
    }
    if (widget.kind == AgentWorkflowKind.extractStructuredData) {
      _topicController.text = 'dates, names, monetary amounts, and technical identifiers';
    }
  }

  @override
  void dispose() {
    _topicController.dispose();
    _filenameController.dispose();
    super.dispose();
  }

  List<IndexedDocument> get _indexedDocs {
    final ready = [
      for (final d in widget.documents)
        if (d.extractionStatus == ExtractionStatus.indexed) d,
    ];
    return ready.isNotEmpty ? ready : widget.documents;
  }

  bool get _canSubmit {
    return switch (widget.kind) {
      AgentWorkflowKind.summarizeDocument || AgentWorkflowKind.explainTechnicalDocument => _selectedDocumentId != null,
      AgentWorkflowKind.summarizeFolder => _selectedFolderId != null,
      AgentWorkflowKind.compareDocuments => _compareDocIds.length >= 2,
      AgentWorkflowKind.extractStructuredData => true,
      AgentWorkflowKind.exportMarkdownReport => _topicController.text.trim().isNotEmpty,
    };
  }

  void _submit() {
    final docs = _indexedDocs;
    PendingAgentWorkflow? workflow;

    switch (widget.kind) {
      case AgentWorkflowKind.summarizeDocument:
        final doc = _findDoc(docs, _selectedDocumentId);
        if (doc == null) return;
        workflow = AgentWorkflowBuilder.summarizeDocument(documentId: doc.id, fileName: doc.fileName, folderId: doc.folderId);
      case AgentWorkflowKind.summarizeFolder:
        final folder = _findFolder(_selectedFolderId);
        if (folder == null) return;
        workflow = AgentWorkflowBuilder.summarizeFolder(
          folderId: folder.id,
          folderName: folder.displayName,
          focusTopic: _topicController.text.trim(),
        );
      case AgentWorkflowKind.compareDocuments:
        final chosen = [
          for (final d in docs)
            if (_compareDocIds.contains(d.id)) (id: d.id, fileName: d.fileName, folderId: d.folderId),
        ];
        if (chosen.length < 2) return;
        workflow = AgentWorkflowBuilder.compareDocuments(documents: chosen, aspect: _topicController.text.trim());
      case AgentWorkflowKind.extractStructuredData:
        final doc = _findDoc(docs, _selectedDocumentId);
        workflow = AgentWorkflowBuilder.extractStructuredData(
          documentId: doc?.id,
          fileName: doc?.fileName,
          folderId: doc?.folderId,
          fieldsDescription: _topicController.text.trim(),
        );
      case AgentWorkflowKind.explainTechnicalDocument:
        final doc = _findDoc(docs, _selectedDocumentId);
        if (doc == null) return;
        workflow = AgentWorkflowBuilder.explainTechnicalDocument(
          documentId: doc.id,
          fileName: doc.fileName,
          folderId: doc.folderId,
          question: _topicController.text.trim(),
        );
      case AgentWorkflowKind.exportMarkdownReport:
        workflow = AgentWorkflowBuilder.exportMarkdownReport(
          topic: _topicController.text.trim(),
          suggestedFilename: _filenameController.text.trim(),
          folderIds: _selectedFolderId != null ? {_selectedFolderId!} : const {},
        );
    }

    Navigator.of(context).pop(workflow);
  }

  IndexedDocument? _findDoc(List<IndexedDocument> docs, String? id) {
    if (id == null) return null;
    for (final d in docs) {
      if (d.id == id) return d;
    }
    return null;
  }

  IndexedFolder? _findFolder(String? id) {
    if (id == null) return null;
    for (final f in widget.folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final docs = _indexedDocs;

    return AppDialog(
      key: Key('guided_workflow_dialog_${widget.kind.name}'),
      title: widget.kind.title,
      maxWidth: 480,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('guided_workflow_run_button'),
          enabled: _canSubmit,
          leading: const Icon(Icons.auto_awesome_rounded, size: AppIconSize.control),
          onPressed: _submit,
          child: const Text('Run workflow'),
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.kind.subtitle, style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground)),
            const SizedBox(height: 16),
            if (widget.kind == AgentWorkflowKind.summarizeDocument ||
                widget.kind == AgentWorkflowKind.explainTechnicalDocument ||
                widget.kind == AgentWorkflowKind.extractStructuredData) ...[
              Text(
                widget.kind == AgentWorkflowKind.extractStructuredData ? 'Target document (optional)' : 'Document',
                style: AppDialog.fieldLabelStyle(colors),
              ),
              const SizedBox(height: 8),
              if (docs.isEmpty)
                Text('No indexed documents yet. Add and index a folder first.', style: textTheme.bodySmall!.copyWith(color: colors.warning))
              else
                ShadSelect<String>(
                  key: const Key('guided_workflow_doc_select'),
                  initialValue: _selectedDocumentId ?? '',
                  onChanged: (val) => setState(() => _selectedDocumentId = (val == null || val.isEmpty) ? null : val),
                  selectedOptionBuilder: (_, id) {
                    if (id.isEmpty) {
                      return Text('All indexed documents', style: textTheme.bodyMedium!.copyWith(color: colors.foreground));
                    }
                    final d = _findDoc(docs, id);
                    return Text(
                      d?.fileName ?? 'Select document',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                    );
                  },
                  options: [
                    if (widget.kind == AgentWorkflowKind.extractStructuredData)
                      const ShadOption(value: '', child: Text('All indexed documents')),
                    for (final d in docs.take(50)) ShadOption(value: d.id, child: Text(d.fileName)),
                  ],
                ),
            ],
            if (widget.kind == AgentWorkflowKind.summarizeFolder) ...[
              Text('Indexed folder', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              if (widget.folders.isEmpty)
                Text('No indexed folders yet.', style: textTheme.bodySmall!.copyWith(color: colors.warning))
              else
                ShadSelect<String>(
                  key: const Key('guided_workflow_folder_select'),
                  initialValue: _selectedFolderId,
                  onChanged: (val) => setState(() => _selectedFolderId = val),
                  selectedOptionBuilder: (_, id) {
                    final f = _findFolder(id);
                    return Text(
                      f?.displayName ?? 'Select folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                    );
                  },
                  options: [
                    for (final f in widget.folders) ShadOption(value: f.id, child: Text('${f.displayName} (${f.documentCount} files)')),
                  ],
                ),
            ],
            if (widget.kind == AgentWorkflowKind.compareDocuments) ...[
              Text('Select 2 to 6 documents to compare', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              if (docs.length < 2)
                Text(
                  'At least 2 indexed documents are required for comparison.',
                  style: textTheme.bodySmall!.copyWith(color: colors.warning),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final doc in docs.take(30))
                        InkWell(
                          key: Key('compare_doc_checkbox_${doc.id}'),
                          borderRadius: BorderRadius.circular(AppRadii.sm),
                          onTap: () {
                            setState(() {
                              if (_compareDocIds.contains(doc.id)) {
                                _compareDocIds.remove(doc.id);
                              } else if (_compareDocIds.length < 6) {
                                _compareDocIds.add(doc.id);
                              }
                            });
                          },
                          child: Padding(
                            padding: const EdgeInsetsDirectional.symmetric(horizontal: 4, vertical: 8),
                            child: Row(
                              children: [
                                ShadCheckbox(
                                  value: _compareDocIds.contains(doc.id),
                                  onChanged: (checked) {
                                    setState(() {
                                      if (checked && _compareDocIds.length < 6) {
                                        _compareDocIds.add(doc.id);
                                      } else {
                                        _compareDocIds.remove(doc.id);
                                      }
                                    });
                                  },
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    doc.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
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
            ],
            if (widget.kind == AgentWorkflowKind.summarizeFolder ||
                widget.kind == AgentWorkflowKind.compareDocuments ||
                widget.kind == AgentWorkflowKind.extractStructuredData ||
                widget.kind == AgentWorkflowKind.explainTechnicalDocument ||
                widget.kind == AgentWorkflowKind.exportMarkdownReport) ...[
              const SizedBox(height: 12),
              Text(switch (widget.kind) {
                AgentWorkflowKind.extractStructuredData => 'Fields to extract',
                AgentWorkflowKind.exportMarkdownReport => 'Report topic',
                AgentWorkflowKind.compareDocuments => 'Focus aspect (optional)',
                AgentWorkflowKind.explainTechnicalDocument => 'Specific question (optional)',
                _ => 'Focus topic (optional)',
              }, style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              ShadInput(
                key: const Key('guided_workflow_topic_input'),
                controller: _topicController,
                onChanged: (_) => setState(() {}),
                placeholder: Text(
                  widget.kind == AgentWorkflowKind.exportMarkdownReport
                      ? 'e.g. MQTT broker configuration & security'
                      : 'Optional focus or criteria...',
                ),
              ),
            ],
            if (widget.kind == AgentWorkflowKind.exportMarkdownReport) ...[
              const SizedBox(height: 12),
              Text('Suggested Markdown filename (optional)', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              ShadInput(
                key: const Key('guided_workflow_filename_input'),
                controller: _filenameController,
                placeholder: const Text('e.g. mqtt_report.md'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
