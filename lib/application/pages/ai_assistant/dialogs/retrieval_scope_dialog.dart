import 'package:material_ui/material_ui.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/knowledge/knowledge.dart';
import 'package:folio_agent/domain/search/search.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';

/// Per-conversation scoped RAG retrieval settings dialog.
///
/// Allows pinning a conversation to specific indexed folders, virtual collections,
/// hierarchical tags, file types, retrieval mode (`Hybrid` / `Keyword` / `Semantic`),
/// and max grounded excerpts.
Future<ConversationRetrievalSettings?> showRetrievalScopeDialog(
  BuildContext context, {
  required ConversationRetrievalSettings initialSettings,
  required List<IndexedFolder> folders,
  List<DocumentCollection> collections = const [],
  List<KnowledgeTag> tags = const [],
}) {
  return showDialog<ConversationRetrievalSettings>(
    context: context,
    builder: (_) => _RetrievalScopeDialog(initialSettings: initialSettings, folders: folders, collections: collections, tags: tags),
  );
}

class _RetrievalScopeDialog extends StatefulWidget {
  const _RetrievalScopeDialog({required this.initialSettings, required this.folders, required this.collections, required this.tags});

  final ConversationRetrievalSettings initialSettings;
  final List<IndexedFolder> folders;
  final List<DocumentCollection> collections;
  final List<KnowledgeTag> tags;

  @override
  State<_RetrievalScopeDialog> createState() => _RetrievalScopeDialogState();
}

class _RetrievalScopeDialogState extends State<_RetrievalScopeDialog> {
  static const List<({String ext, String label})> _fileTypeOptions = [
    (ext: 'pdf', label: 'PDF'),
    (ext: 'docx', label: 'DOCX'),
    (ext: 'md', label: 'Markdown'),
    (ext: 'txt', label: 'TXT'),
    (ext: 'csv', label: 'CSV'),
    (ext: 'xlsx', label: 'XLSX'),
    (ext: 'pptx', label: 'PPTX'),
    (ext: 'epub', label: 'EPUB'),
    (ext: 'image', label: 'Images'),
  ];

  static const List<int> _maxChunkOptions = [4, 8, 12, 16];

  late Set<String> _selectedFolderIds;
  late Set<String> _selectedFileTypes;
  late Set<String> _selectedCollectionIds;
  late Set<String> _selectedTagIds;
  late SearchMode _searchMode;
  late int _maxChunks;

  @override
  void initState() {
    super.initState();
    _selectedFolderIds = Set<String>.of(widget.initialSettings.folderIds);
    _selectedFileTypes = Set<String>.of(widget.initialSettings.fileTypes);
    _selectedCollectionIds = Set<String>.of(widget.initialSettings.collectionIds);
    _selectedTagIds = Set<String>.of(widget.initialSettings.tagIds);
    _searchMode = widget.initialSettings.searchMode;
    _maxChunks = widget.initialSettings.maxChunks;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      key: const Key('retrieval_scope_dialog'),
      title: 'Conversation retrieval scope',
      maxWidth: 480,
      actions: [
        ShadButton.ghost(
          key: const Key('retrieval_scope_reset_button'),
          onPressed: () {
            setState(() {
              _selectedFolderIds.clear();
              _selectedFileTypes.clear();
              _selectedCollectionIds.clear();
              _selectedTagIds.clear();
              _searchMode = SearchMode.hybrid;
              _maxChunks = ConversationRetrievalSettings.defaultMaxChunks;
            });
          },
          child: const Text('Reset'),
        ),
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('retrieval_scope_apply_button'),
          onPressed: () => Navigator.of(context).pop(
            ConversationRetrievalSettings(
              folderIds: Set.unmodifiable(_selectedFolderIds),
              fileTypes: Set.unmodifiable(_selectedFileTypes),
              collectionIds: Set.unmodifiable(_selectedCollectionIds),
              tagIds: Set.unmodifiable(_selectedTagIds),
              searchMode: _searchMode,
              maxChunks: _maxChunks,
            ),
          ),
          child: const Text('Apply'),
        ),
      ],
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Scope which local folders and file types the agent searches for this conversation. Leave empty to search all enabled folders.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 16),
            Text('Folders', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            if (widget.folders.isEmpty)
              Text('No indexed folders configured yet.', style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground))
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final folder in widget.folders)
                    InkWell(
                      key: Key('retrieval_scope_folder_${folder.id}'),
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      onTap: () {
                        setState(() {
                          if (!_selectedFolderIds.add(folder.id)) {
                            _selectedFolderIds.remove(folder.id);
                          }
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 4, vertical: 8),
                        child: Row(
                          children: [
                            ShadCheckbox(
                              value: _selectedFolderIds.contains(folder.id),
                              onChanged: (checked) {
                                setState(() {
                                  if (checked) {
                                    _selectedFolderIds.add(folder.id);
                                  } else {
                                    _selectedFolderIds.remove(folder.id);
                                  }
                                });
                              },
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                folder.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                              ),
                            ),
                            Text(
                              '${folder.documentCount} files',
                              style: textTheme.bodySmall!.copyWith(
                                color: colors.mutedForeground,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            if (widget.collections.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Virtual Collections', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final col in widget.collections)
                    _SelectablePill(
                      key: Key('retrieval_scope_collection_${col.id}'),
                      label: '${col.name} (${col.documentCount})',
                      selected: _selectedCollectionIds.contains(col.id),
                      onTap: () {
                        setState(() {
                          if (!_selectedCollectionIds.add(col.id)) {
                            _selectedCollectionIds.remove(col.id);
                          }
                        });
                      },
                    ),
                ],
              ),
            ],
            if (widget.tags.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('Tags', style: AppDialog.fieldLabelStyle(colors)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in widget.tags)
                    _SelectablePill(
                      key: Key('retrieval_scope_tag_${tag.id}'),
                      label: '#${tag.name}',
                      selected: _selectedTagIds.contains(tag.name),
                      onTap: () {
                        setState(() {
                          if (!_selectedTagIds.add(tag.name)) {
                            _selectedTagIds.remove(tag.name);
                          }
                        });
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            Text('File types', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final opt in _fileTypeOptions)
                  _SelectablePill(
                    key: Key('retrieval_scope_type_${opt.ext}'),
                    label: opt.label,
                    selected: _selectedFileTypes.contains(opt.ext),
                    onTap: () {
                      setState(() {
                        if (!_selectedFileTypes.add(opt.ext)) {
                          _selectedFileTypes.remove(opt.ext);
                        }
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Retrieval engine mode', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final mode in SearchMode.values)
                  _SelectablePill(
                    key: Key('retrieval_scope_mode_${mode.storageKey}'),
                    label: mode.label,
                    selected: _searchMode == mode,
                    onTap: () => setState(() => _searchMode = mode),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Max retrieved excerpts per turn', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final count in _maxChunkOptions)
                  _SelectablePill(
                    key: Key('retrieval_scope_max_$count'),
                    label: '$count excerpts',
                    selected: _maxChunks == count,
                    onTap: () => setState(() => _maxChunks = count),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectablePill extends StatelessWidget {
  const _SelectablePill({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: selected ? colors.primary : colors.secondary,
      borderRadius: BorderRadius.circular(AppRadii.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: textTheme.labelMedium!.copyWith(
              color: selected ? colors.primaryForeground : colors.foreground,
              leadingDistribution: TextLeadingDistribution.even,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
