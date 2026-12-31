import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/components/horizontal_pill_strip.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/library/widgets/document_diff_view.dart';
import 'package:folio_agent/domain/documents/documents.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/library/duplicates_providers.dart';
import 'package:folio_agent/providers/library/folders_notifier.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';

const int _kGroupPageSize = 40;
const int _kCollapsedMemberLimit = 3;

const BorderRadius _kSegmentTopRadius = BorderRadius.vertical(top: Radius.circular(AppRadii.xl), bottom: Radius.circular(AppRadii.xs));
const BorderRadius _kSegmentMiddleRadius = BorderRadius.all(Radius.circular(AppRadii.xs));
const BorderRadius _kSegmentBottomRadius = BorderRadius.vertical(top: Radius.circular(AppRadii.xs), bottom: Radius.circular(AppRadii.xl));

/// Dedicated Duplicate & Near-Duplicate File Manager (`/library/duplicates`).
///
/// Finds exact binary duplicates, identical-text copies, lexical near-duplicates
/// (e.g. PDFs with a few changed words), and optional embedding-based semantic
/// matches. Uses row-level sliver virtualization, auto-pagination, collapsed
/// large-group previews, and lightweight stateless row widgets so thousands of
/// duplicate groups scroll smoothly without frame drops.
class DuplicatesScreen extends ConsumerStatefulWidget {
  const DuplicatesScreen({super.key});

  @override
  ConsumerState<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends ConsumerState<DuplicatesScreen> {
  final ScrollController _scrollController = ScrollController();

  String? _comparedGroupId;
  int _visibleGroupLimit = _kGroupPageSize;
  final Set<String> _expandedGroupIds = <String>{};
  int _expandedVersion = 0;

  // Memoized flat row index so scroll ticks & unrelated rebuilds do zero O(N) work.
  DateTime? _lastScannedAt;
  DuplicateFilterKind? _lastFilterKind;
  List<DuplicateGroup>? _cachedGroups;
  int _cachedVisibleLimit = 0;
  int _cachedExpandedVersion = -1;
  String? _cachedComparedGroupId;
  List<_DuplicateRowItem> _flatItems = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = ref.read(duplicatesControllerProvider);
      if (state.result == null && !state.isScanning) {
        unawaited(_startScan());
      }
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<_DuplicateRowItem> _resolveFlatItems({required List<DuplicateGroup> groups, required String? activeComparedGroupId}) {
    final effectiveLimit = math.min(_visibleGroupLimit, groups.length);
    if (identical(_cachedGroups, groups) &&
        _cachedVisibleLimit == effectiveLimit &&
        _cachedExpandedVersion == _expandedVersion &&
        _cachedComparedGroupId == activeComparedGroupId) {
      return _flatItems;
    }

    final items = <_DuplicateRowItem>[];
    for (var gi = 0; gi < effectiveLimit; gi++) {
      final group = groups[gi];
      final isCompared = group.id == activeComparedGroupId;
      final isExpanded = _expandedGroupIds.contains(group.id);
      final totalMembers = group.members.length;
      final hasOverflow = totalMembers > _kCollapsedMemberLimit;
      final visibleMembers = (isExpanded || !hasOverflow) ? totalMembers : _kCollapsedMemberLimit;

      items.add(_GroupHeaderRowItem(group: group, isFirst: gi == 0, isCompared: isCompared));
      for (var mi = 0; mi < visibleMembers; mi++) {
        items.add(
          _GroupMemberRowItem(
            group: group,
            member: group.members[mi],
            isLastInCard: !hasOverflow && mi == visibleMembers - 1,
            isCompared: isCompared,
          ),
        );
      }
      if (hasOverflow) {
        items.add(
          _GroupToggleRowItem(group: group, hiddenCount: totalMembers - visibleMembers, isExpanded: isExpanded, isCompared: isCompared),
        );
      }
    }

    _cachedGroups = groups;
    _cachedVisibleLimit = effectiveLimit;
    _cachedExpandedVersion = _expandedVersion;
    _cachedComparedGroupId = activeComparedGroupId;
    _flatItems = items;
    return items;
  }

  void _loadMoreGroups(int totalGroups) {
    if (_visibleGroupLimit >= totalGroups) return;
    setState(() {
      _visibleGroupLimit = math.min(_visibleGroupLimit + _kGroupPageSize, totalGroups);
    });
  }

  void _toggleGroupMembersExpanded(String groupId) {
    setState(() {
      if (!_expandedGroupIds.remove(groupId)) {
        _expandedGroupIds.add(groupId);
      }
      _expandedVersion += 1;
    });
  }

  Future<void> _startScan() async {
    try {
      await ref.read(duplicatesControllerProvider.notifier).startScan();
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Duplicate scan failed: $e', type: ToastificationType.error);
    }
  }

  Future<void> _excludeDocument(IndexedDocument doc) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Exclude file from index?',
      message:
          'Removes "${doc.fileName}" from FolioAgent\'s search index, chunks, and embeddings, and adds an exact path exclusion rule so future scans skip it. The file on your device will not be deleted.',
      confirmLabel: 'Exclude from index',
      destructive: false,
    );
    if (!confirmed || !mounted) return;

    try {
      await ref.read(duplicatesControllerProvider.notifier).excludeFromIndex(doc);
      showAppToast('Excluded "${doc.fileName}" from app index', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not exclude "${doc.fileName}": $e', type: ToastificationType.error);
    }
  }

  Future<void> _deleteDocumentFromDevice(IndexedDocument doc) async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete file from device?',
      message:
          'Permanently deletes "${doc.fileName}" (${formatByteSize(doc.fileSize)}) from device storage (${doc.relativePath}) and removes it from your search index and embeddings. This action cannot be undone.',
      confirmLabel: 'Delete permanently',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    try {
      await ref.read(duplicatesControllerProvider.notifier).deleteFromDevice(doc);
      showAppToast('Deleted "${doc.fileName}" from device', type: ToastificationType.success);
    } on StorageAccessException catch (e) {
      if (e.writePermissionRequired && mounted) {
        final grantNow = await showConfirmDialog(
          context,
          title: 'Folder write permission needed',
          message:
              '${e.message}\n\nYou can re-select the folder to grant write permission, or choose "Exclude from index" to remove it only from FolioAgent.',
          confirmLabel: 'Grant folder permission',
          destructive: false,
        );
        if (grantNow && mounted) {
          try {
            final rescan = await ref.read(foldersControllerProvider.notifier).regrantFolderAccess(doc.folderId);
            if (rescan != null && mounted) {
              showAppToast('Folder permission updated. Try deleting the file again.', type: ToastificationType.success);
            }
          } on UserFacingException catch (re) {
            showAppToast(re.message, type: ToastificationType.error);
          }
        }
        return;
      }
      showAppToast(e.message, type: ToastificationType.error);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      showAppToast('Could not delete "${doc.fileName}": $e', type: ToastificationType.error);
    }
  }

  Future<void> _openCompareForGroup(DuplicateGroup group) async {
    final canSplit = MediaQuery.sizeOf(context).width >= 960;
    if (canSplit) {
      setState(() => _comparedGroupId = group.id);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return Consumer(
          builder: (ctx, sheetRef, _) {
            final liveGroup = sheetRef.watch(duplicatesControllerProvider.select((s) => s.groupById(group.id)));
            final busyIds = sheetRef.watch(duplicatesControllerProvider.select((s) => s.busyDocumentIds));
            if (liveGroup == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (Navigator.of(sheetCtx).canPop()) {
                  Navigator.of(sheetCtx).pop();
                }
              });
              return const SizedBox.shrink();
            }
            return SizedBox(
              height: MediaQuery.sizeOf(ctx).height * 0.88,
              child: DocumentDiffView(
                group: liveGroup,
                busyDocumentIds: busyIds,
                onExcludeDocument: _excludeDocument,
                onDeleteDocument: _deleteDocumentFromDevice,
                onClose: () => Navigator.of(sheetCtx).pop(),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _revealInExplorer(IndexedDocument doc) async {
    final opener = ref.read(documentOpenerProvider);
    if (!opener.supportsRevealInExplorer) return;
    try {
      await opener.revealInExplorer(doc.locator);
    } on UserFacingException catch (e) {
      showAppToast(e.message, type: ToastificationType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // Granular watch excludes `progress` so scan progress ticks only rebuild `_LiveScanProgressBanner`.
    final slice = ref.watch(
      duplicatesControllerProvider.select(
        (s) => (
          isScanning: s.isScanning,
          result: s.result,
          filterKind: s.filterKind,
          sensitivity: s.sensitivity,
          includeSemanticSimilarity: s.includeSemanticSimilarity,
          errorMessage: s.errorMessage,
          busyDocumentIds: s.busyDocumentIds,
        ),
      ),
    );
    final supportsRevealInExplorer = ref.watch(documentOpenerProvider.select((o) => o.supportsRevealInExplorer));

    final result = slice.result;
    final filteredGroups = result == null
        ? const <DuplicateGroup>[]
        : switch (slice.filterKind) {
            DuplicateFilterKind.all => result.groups,
            DuplicateFilterKind.exact => result.exactGroups,
            DuplicateFilterKind.near => result.nearGroups,
            DuplicateFilterKind.semantic => result.semanticGroups,
          };

    // Reset pagination only on a brand-new scan or filter change — preserve scroll
    // window & expanded groups when the user removes a single file in place.
    final scannedAt = result?.scannedAt;
    if (scannedAt != _lastScannedAt) {
      _lastScannedAt = scannedAt;
      _lastFilterKind = slice.filterKind;
      _visibleGroupLimit = _kGroupPageSize;
      _expandedGroupIds.clear();
      _expandedVersion += 1;
    } else if (_lastFilterKind != slice.filterKind) {
      _lastFilterKind = slice.filterKind;
      _visibleGroupLimit = _kGroupPageSize;
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final canSplit = screenWidth >= 960;

    final DuplicateGroup? activeComparedGroup = (canSplit && _comparedGroupId != null && result != null)
        ? result.groupById(_comparedGroupId!)
        : null;
    final activeComparedId = activeComparedGroup?.id;
    final effectiveListWidth = (canSplit && activeComparedGroup != null) ? 460.0 : screenWidth;
    final isCompactWidth = effectiveListWidth < 560;

    final visibleGroupCount = math.min(_visibleGroupLimit, filteredGroups.length);
    final hasMoreGroups = visibleGroupCount < filteredGroups.length;
    final flatItems = filteredGroups.isEmpty
        ? const <_DuplicateRowItem>[]
        : _resolveFlatItems(groups: filteredGroups, activeComparedGroupId: activeComparedId);
    final now = DateTime.now();

    final listColumn = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (hasMoreGroups && notification is ScrollUpdateNotification && notification.metrics.extentAfter < 600) {
          _loadMoreGroups(filteredGroups.length);
        }
        return false;
      },
      child: CustomScrollView(
        controller: _scrollController,
        slivers: [
          SliverToBoxAdapter(child: _DuplicatesControlsCard(onRequestRescan: _startScan)),
          const SliverToBoxAdapter(child: _LiveScanProgressBanner()),
          if (result != null)
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
                    child: _ScanSummaryStrip(result: result),
                  ),
                  const SizedBox(height: 8),
                  HorizontalPillStrip(
                    children: [
                      _FilterChipPill(
                        key: const Key('duplicates_filter_all'),
                        label: 'All (${result.groups.length})',
                        selected: slice.filterKind == DuplicateFilterKind.all,
                        onTap: () => ref.read(duplicatesControllerProvider.notifier).setFilterKind(DuplicateFilterKind.all),
                      ),
                      _FilterChipPill(
                        key: const Key('duplicates_filter_exact'),
                        label: 'Exact (${result.totalExactGroups})',
                        selected: slice.filterKind == DuplicateFilterKind.exact,
                        onTap: () => ref.read(duplicatesControllerProvider.notifier).setFilterKind(DuplicateFilterKind.exact),
                      ),
                      _FilterChipPill(
                        key: const Key('duplicates_filter_near'),
                        label: 'Near-duplicates (${result.nearDuplicateGroupCount})',
                        selected: slice.filterKind == DuplicateFilterKind.near,
                        onTap: () => ref.read(duplicatesControllerProvider.notifier).setFilterKind(DuplicateFilterKind.near),
                      ),
                      if (result.semanticGroupCount > 0 || slice.includeSemanticSimilarity)
                        _FilterChipPill(
                          key: const Key('duplicates_filter_semantic'),
                          label: 'Semantic (${result.semanticGroupCount})',
                          selected: slice.filterKind == DuplicateFilterKind.semantic,
                          onTap: () => ref.read(duplicatesControllerProvider.notifier).setFilterKind(DuplicateFilterKind.semantic),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 8)),
          ..._buildResultsSlivers(
            context,
            isScanning: slice.isScanning,
            errorMessage: slice.errorMessage,
            sensitivity: slice.sensitivity,
            result: result,
            filteredGroups: filteredGroups,
            flatItems: flatItems,
            visibleGroupCount: visibleGroupCount,
            hasMoreGroups: hasMoreGroups,
            busyDocumentIds: slice.busyDocumentIds,
            supportsRevealInExplorer: supportsRevealInExplorer,
            isCompactWidth: isCompactWidth,
            now: now,
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        leading: IconButton(
          key: const Key('duplicates_back_button'),
          tooltip: 'Back to Library',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/library');
            }
          },
        ),
        title: Text('Find Duplicates', style: textTheme.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 16),
            child: slice.isScanning
                ? ShadButton.secondary(
                    key: const Key('duplicates_cancel_scan_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.stop_rounded, size: AppIconSize.control),
                    onPressed: () => ref.read(duplicatesControllerProvider.notifier).cancelScan(),
                    child: const Text('Cancel'),
                  )
                : ShadButton(
                    key: const Key('duplicates_scan_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.find_replace_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_startScan()),
                    child: Text(result == null ? 'Scan library' : 'Rescan'),
                  ),
          ),
        ],
      ),
      body: canSplit && activeComparedGroup != null
          ? SplitPaneLayout(
              splitterKey: const Key('duplicates_split_pane_handle'),
              masterWidth: 460,
              minMasterWidth: 340,
              maxMasterWidth: 640,
              minDetailWidth: 420,
              masterBackgroundColor: colors.ground,
              detailBackgroundColor: colors.background,
              master: listColumn,
              detail: DocumentDiffView(
                group: activeComparedGroup,
                busyDocumentIds: slice.busyDocumentIds,
                onExcludeDocument: _excludeDocument,
                onDeleteDocument: _deleteDocumentFromDevice,
                onClose: () => setState(() => _comparedGroupId = null),
              ),
            )
          : listColumn,
    );
  }

  List<Widget> _buildResultsSlivers(
    BuildContext context, {
    required bool isScanning,
    required String? errorMessage,
    required DuplicateSensitivity sensitivity,
    required DuplicateScanResult? result,
    required List<DuplicateGroup> filteredGroups,
    required List<_DuplicateRowItem> flatItems,
    required int visibleGroupCount,
    required bool hasMoreGroups,
    required Set<String> busyDocumentIds,
    required bool supportsRevealInExplorer,
    required bool isCompactWidth,
    required DateTime now,
  }) {
    if (isScanning && result == null) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(vertical: 64),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        ),
      ];
    }

    if (errorMessage != null && result == null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(vertical: 32),
            child: EmptyState(
              icon: Icons.error_outline_rounded,
              title: 'Duplicate scan failed',
              subtitle: errorMessage,
              action: ShadButton(onPressed: () => unawaited(_startScan()), child: const Text('Try again')),
            ),
          ),
        ),
      ];
    }

    if (result == null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(vertical: 32),
            child: EmptyState(
              key: const Key('duplicates_initial_empty_state'),
              icon: Icons.file_copy_rounded,
              title: 'Find duplicate and similar files',
              subtitle:
                  'Detect byte-for-byte duplicates, identical extracted text, and near-duplicate documents where only a few words changed.',
              action: ShadButton(onPressed: () => unawaited(_startScan()), child: const Text('Scan library')),
            ),
          ),
        ),
      ];
    }

    if (filteredGroups.isEmpty) {
      final hasOtherGroups = result.groups.isNotEmpty;
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(vertical: 32),
            child: EmptyState(
              key: const Key('duplicates_none_found_state'),
              icon: Icons.check_circle_outline_rounded,
              title: hasOtherGroups ? 'No duplicates in this filter' : 'No duplicates found',
              subtitle: hasOtherGroups
                  ? 'Switch back to "All" to view the other duplicate categories found in this scan.'
                  : 'Scanned ${result.totalScannedFiles} files using ${sensitivity.label} matching and found no duplicates.',
              action: hasOtherGroups
                  ? ShadButton.secondary(
                      onPressed: () => ref.read(duplicatesControllerProvider.notifier).setFilterKind(DuplicateFilterKind.all),
                      child: const Text('Show all'),
                    )
                  : null,
            ),
          ),
        ),
      ];
    }

    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return [
      SliverPadding(
        padding: EdgeInsetsDirectional.fromSTEB(16, 4, 16, hasMoreGroups ? 8 : 24),
        sliver: SliverList.builder(
          key: const Key('duplicates_groups_list'),
          itemCount: flatItems.length,
          addAutomaticKeepAlives: false,
          itemBuilder: (context, index) {
            final item = flatItems[index];
            return switch (item) {
              _GroupHeaderRowItem() => _DuplicateGroupHeaderTile(
                group: item.group,
                isFirst: item.isFirst,
                isCompared: item.isCompared,
                isCompactWidth: isCompactWidth,
                onCompare: () => unawaited(_openCompareForGroup(item.group)),
              ),
              _GroupMemberRowItem() => _DuplicateMemberTile(
                member: item.member,
                isLastInCard: item.isLastInCard,
                isBusy: busyDocumentIds.isNotEmpty && busyDocumentIds.contains(item.member.document.id),
                supportsRevealInExplorer: supportsRevealInExplorer,
                now: now,
                onOpen: () => context.push('/viewer/${Uri.encodeComponent(item.member.document.id)}'),
                onReveal: () => unawaited(_revealInExplorer(item.member.document)),
                onExclude: () => unawaited(_excludeDocument(item.member.document)),
                onDelete: () => unawaited(_deleteDocumentFromDevice(item.member.document)),
              ),
              _GroupToggleRowItem() => _DuplicateGroupToggleTile(
                groupId: item.group.id,
                hiddenCount: item.hiddenCount,
                isExpanded: item.isExpanded,
                onToggle: () => _toggleGroupMembersExpanded(item.group.id),
              ),
            };
          },
        ),
      ),
      if (hasMoreGroups)
        SliverPadding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 24),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Showing $visibleGroupCount of ${filteredGroups.length} groups',
                      style: textTheme.bodySmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 12),
                    ShadButton.secondary(
                      key: const Key('duplicates_load_more_button'),
                      size: ShadButtonSize.sm,
                      onPressed: () => _loadMoreGroups(filteredGroups.length),
                      child: const Text('Load more'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
    ];
  }
}

sealed class _DuplicateRowItem {
  const _DuplicateRowItem();
}

final class _GroupHeaderRowItem extends _DuplicateRowItem {
  const _GroupHeaderRowItem({required this.group, required this.isFirst, required this.isCompared});

  final DuplicateGroup group;
  final bool isFirst;
  final bool isCompared;
}

final class _GroupMemberRowItem extends _DuplicateRowItem {
  const _GroupMemberRowItem({required this.group, required this.member, required this.isLastInCard, required this.isCompared});

  final DuplicateGroup group;
  final DuplicateMember member;
  final bool isLastInCard;
  final bool isCompared;
}

final class _GroupToggleRowItem extends _DuplicateRowItem {
  const _GroupToggleRowItem({required this.group, required this.hiddenCount, required this.isExpanded, required this.isCompared});

  final DuplicateGroup group;
  final int hiddenCount;
  final bool isExpanded;
  final bool isCompared;
}

/// Isolated controls card so folder/model stream updates never rebuild the results sliver.
class _DuplicatesControlsCard extends ConsumerWidget {
  const _DuplicatesControlsCard({required this.onRequestRescan});

  final Future<void> Function() onRequestRescan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final folders = ref.watch(indexedFoldersStreamProvider).asData?.value ?? const <IndexedFolder>[];
    final hasEmbeddingModel = ref.watch(activeEmbeddingModelProvider.select((v) => v.asData?.value != null));
    final controls = ref.watch(
      duplicatesControllerProvider.select(
        (s) => (
          sensitivity: s.sensitivity,
          folderIdFilter: s.folderIdFilter,
          includeSemanticSimilarity: s.includeSemanticSimilarity,
          isScanning: s.isScanning,
          hasResult: s.result != null,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.xl)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Near-duplicate sensitivity', style: textTheme.labelMedium!.copyWith(color: colors.mutedForeground)),
                      for (final preset in DuplicateSensitivity.values)
                        _FilterChipPill(
                          key: Key('duplicates_sensitivity_${preset.name}'),
                          label: preset.label,
                          selected: controls.sensitivity == preset,
                          onTap: () {
                            ref.read(duplicatesControllerProvider.notifier).setSensitivity(preset);
                            if (controls.hasResult && !controls.isScanning) {
                              unawaited(onRequestRescan());
                            }
                          },
                        ),
                    ],
                  ),
                  if (folders.length > 1)
                    SizedBox(
                      width: 220,
                      child: DropdownButtonHideUnderline(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
                            child: DropdownButton<String?>(
                              key: const Key('duplicates_folder_scope_dropdown'),
                              isExpanded: true,
                              isDense: true,
                              value: controls.folderIdFilter,
                              items: [
                                DropdownMenuItem<String?>(value: null, child: Text('All folders', style: textTheme.bodySmall)),
                                for (final folder in folders)
                                  DropdownMenuItem<String?>(
                                    value: folder.id,
                                    child: Text(
                                      folder.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodySmall,
                                    ),
                                  ),
                              ],
                              onChanged: (next) {
                                ref.read(duplicatesControllerProvider.notifier).setFolderFilter(next);
                                if (controls.hasResult && !controls.isScanning) {
                                  unawaited(onRequestRescan());
                                }
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (hasEmbeddingModel) ...[
                const SizedBox(height: 8),
                InkWell(
                  key: const Key('duplicates_semantic_toggle_row'),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  onTap: () {
                    final next = !controls.includeSemanticSimilarity;
                    ref.read(duplicatesControllerProvider.notifier).setIncludeSemanticSimilarity(next);
                    if (controls.hasResult && !controls.isScanning) {
                      unawaited(onRequestRescan());
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsetsDirectional.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        ShadSwitch(
                          key: const Key('duplicates_semantic_switch'),
                          value: controls.includeSemanticSimilarity,
                          onChanged: (next) {
                            ref.read(duplicatesControllerProvider.notifier).setIncludeSemanticSimilarity(next);
                            if (controls.hasResult && !controls.isScanning) {
                              unawaited(onRequestRescan());
                            }
                          },
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Include semantic similarity', style: textTheme.labelLarge!.copyWith(color: colors.foreground)),
                              Text(
                                'Uses your active embedding model to also surface paraphrased or re-OCR\'d copies.',
                                style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Isolated scan progress banner so frequent progress updates never rebuild the results list.
class _LiveScanProgressBanner extends ConsumerWidget {
  const _LiveScanProgressBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slice = ref.watch(duplicatesControllerProvider.select((s) => (isScanning: s.isScanning, progress: s.progress)));
    if (!slice.isScanning || slice.progress == null) {
      return const SizedBox.shrink();
    }

    final progress = slice.progress!;
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 0),
      child: DecoratedBox(
        key: const Key('duplicates_progress_banner'),
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(AppRadii.lg)),
        child: Padding(
          padding: const EdgeInsetsDirectional.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const SizedBox.square(dimension: AppIconSize.inline, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      progress.stageMessage,
                      style: textTheme.labelMedium!.copyWith(color: colors.foreground),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ShadButton.ghost(
                    size: ShadButtonSize.sm,
                    onPressed: () => ref.read(duplicatesControllerProvider.notifier).cancelScan(),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: progress.fraction),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanSummaryStrip extends StatelessWidget {
  const _ScanSummaryStrip({required this.result});

  final DuplicateScanResult result;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return DecoratedBox(
      key: const Key('duplicates_summary_strip'),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
        child: Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${result.groups.length} ${result.groups.length == 1 ? 'group' : 'groups'} from ${result.totalScannedFiles} files',
              style: textTheme.labelLarge!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
            if (result.totalReclaimableBytes > 0)
              StatusPill(
                label: 'Up to ${formatByteSize(result.totalReclaimableBytes)} reclaimable',
                icon: Icons.cleaning_services_rounded,
                tone: StatusPillTone.success,
              ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight virtualized header segment for a duplicate group.
class _DuplicateGroupHeaderTile extends StatelessWidget {
  const _DuplicateGroupHeaderTile({
    required this.group,
    required this.isFirst,
    required this.isCompared,
    required this.isCompactWidth,
    required this.onCompare,
  });

  final DuplicateGroup group;
  final bool isFirst;
  final bool isCompared;
  final bool isCompactWidth;
  final VoidCallback onCompare;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final (Color badgeBg, Color badgeFg) = switch (group.matchKind) {
      DuplicateMatchKind.exactBinary => (colors.background, colors.destructive),
      DuplicateMatchKind.exactText => (colors.background, colors.warning),
      DuplicateMatchKind.nearDuplicate => (colors.background, colors.warning),
      DuplicateMatchKind.semanticSimilar => (colors.secondary, colors.mutedForeground),
    };

    final matchLabel = group.matchKind.isExact
        ? group.matchKind.displayLabel
        : '${group.matchKind.displayLabel} · ${group.similarityPercent}%';
    final statsLabel = group.reclaimableBytes > 0
        ? '${group.members.length} files · Save ${formatByteSize(group.reclaimableBytes)}'
        : '${group.members.length} files';

    final badge = DecoratedBox(
      decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 4),
        child: Text(
          matchLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelMedium!.copyWith(color: badgeFg, fontFeatures: const [FontFeature.tabularFigures()]),
        ),
      ),
    );

    final compareAction = _LightActionPill(
      key: Key('compare_group_button_${group.id}'),
      icon: Icons.compare_arrows_rounded,
      label: 'Compare differences',
      tooltip: 'Compare differences between files in this group',
      onTap: onCompare,
    );

    return Padding(
      key: Key('duplicate_group_card_${group.id}'),
      padding: EdgeInsetsDirectional.only(top: isFirst ? 0 : 12, bottom: 2),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isCompared ? colors.accent : colors.card,
          borderRadius: _kSegmentTopRadius,
          border: isCompared ? Border.all(color: colors.primary, width: 1.5) : null,
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
          child: isCompactWidth
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Align(alignment: AlignmentDirectional.centerStart, child: badge),
                        ),
                        const SizedBox(width: 8),
                        compareAction,
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      statsLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall!.copyWith(
                        color: colors.mutedForeground,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    badge,
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        statsLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelMedium!.copyWith(
                          color: colors.mutedForeground,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    compareAction,
                  ],
                ),
        ),
      ),
    );
  }
}

/// Ultra-lightweight virtualized row for a single file inside a duplicate group.
///
/// Uses a single-pass layout with zero `ShadButton`s, zero `LayoutBuilder`s,
/// zero `ClipRRect`s, and zero nested `Wrap`s for smooth scrolling on large sets.
class _DuplicateMemberTile extends StatelessWidget {
  const _DuplicateMemberTile({
    required this.member,
    required this.isLastInCard,
    required this.isBusy,
    required this.supportsRevealInExplorer,
    required this.now,
    required this.onOpen,
    required this.onReveal,
    required this.onExclude,
    required this.onDelete,
  });

  final DuplicateMember member;
  final bool isLastInCard;
  final bool isBusy;
  final bool supportsRevealInExplorer;
  final DateTime now;
  final VoidCallback onOpen;
  final VoidCallback onReveal;
  final VoidCallback onExclude;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final doc = member.document;

    final metaLine =
        '${formatByteSize(doc.fileSize)} · ${formatTimestamp(doc.lastModified, now: now)}'
        '${member.wordCount > 0 ? ' · ${member.wordCount} words' : ''}'
        '${member.pageCount != null ? ' · ${member.pageCount} pages' : ''}';

    final radius = isLastInCard ? _kSegmentBottomRadius : _kSegmentMiddleRadius;

    return Padding(
      key: Key('duplicate_member_row_${doc.id}'),
      padding: EdgeInsetsDirectional.only(bottom: isLastInCard ? 0 : 2),
      child: DecoratedBox(
        decoration: BoxDecoration(color: colors.card, borderRadius: radius),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onOpen,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.only(top: 2),
                      child: Icon(
                        iconForDocumentFormat(doc.fileName, doc.mimeType),
                        size: AppIconSize.control,
                        color: colors.mutedForeground,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  doc.fileName,
                                  style: textTheme.titleSmall!.copyWith(color: colors.foreground),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (member.isRecommendedKeep) ...[
                                const SizedBox(width: 8),
                                Tooltip(
                                  message: member.keepReason ?? 'Suggested to keep',
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(color: colors.background, borderRadius: BorderRadius.circular(AppRadii.pill)),
                                    child: Padding(
                                      padding: const EdgeInsetsDirectional.symmetric(horizontal: 8, vertical: 2),
                                      child: Text('Keep', style: textTheme.labelSmall!.copyWith(color: colors.success)),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${member.folderName} · ${doc.relativePath}',
                            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            metaLine,
                            style: textTheme.labelSmall!.copyWith(
                              color: colors.mutedForeground,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _LightIconAction(
                    key: Key('duplicate_open_${doc.id}'),
                    icon: Icons.open_in_new_rounded,
                    tooltip: 'Open file',
                    onTap: onOpen,
                  ),
                  if (supportsRevealInExplorer) ...[
                    const SizedBox(width: 4),
                    _LightIconAction(icon: Icons.folder_open_rounded, tooltip: 'Show in folder', onTap: onReveal),
                  ],
                  const Spacer(),
                  _LightActionPill(
                    key: Key('duplicate_exclude_${doc.id}'),
                    icon: Icons.visibility_off_rounded,
                    label: 'Exclude',
                    tooltip: 'Exclude from app index',
                    enabled: !isBusy,
                    onTap: onExclude,
                  ),
                  const SizedBox(width: 8),
                  _LightActionPill(
                    key: Key('duplicate_delete_${doc.id}'),
                    icon: Icons.delete_forever_rounded,
                    label: 'Delete',
                    tooltip: 'Delete from device',
                    destructive: true,
                    enabled: !isBusy,
                    onTap: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Expand/collapse footer for groups with more than [_kCollapsedMemberLimit] files.
class _DuplicateGroupToggleTile extends StatelessWidget {
  const _DuplicateGroupToggleTile({required this.groupId, required this.hiddenCount, required this.isExpanded, required this.onToggle});

  final String groupId;
  final int hiddenCount;
  final bool isExpanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      child: GestureDetector(
        key: Key('duplicate_group_toggle_$groupId'),
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        child: DecoratedBox(
          decoration: BoxDecoration(color: colors.card, borderRadius: _kSegmentBottomRadius),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: AppIconSize.inline, color: colors.primary),
                const SizedBox(width: 4),
                Text(
                  isExpanded ? 'Show fewer files' : 'Show $hiddenCount more ${hiddenCount == 1 ? 'file' : 'files'}',
                  style: textTheme.labelMedium!.copyWith(color: colors.primary, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Zero-clip, stateless compact pill button used inside virtualized duplicate rows.
class _LightActionPill extends StatelessWidget {
  const _LightActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.destructive = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool destructive;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final bg = destructive ? colors.destructive : colors.secondary;
    final fg = destructive ? colors.destructiveForeground : colors.foreground;

    Widget content = DecoratedBox(
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadii.pill)),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppIconSize.inline, color: fg),
            const SizedBox(width: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelMedium!.copyWith(color: fg, leadingDistribution: TextLeadingDistribution.even),
            ),
          ],
        ),
      ),
    );

    if (!enabled) {
      content = Opacity(opacity: ShadTheme.of(context).disabledOpacity, child: content);
    }

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: enabled ? onTap : null, child: content),
        ),
      ),
    );
  }
}

/// Zero-clip, stateless compact icon button used inside virtualized duplicate rows.
class _LightIconAction extends StatelessWidget {
  const _LightIconAction({super.key, required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: DecoratedBox(
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.pill)),
              child: Padding(
                padding: const EdgeInsetsDirectional.all(8),
                child: Icon(icon, size: AppIconSize.inline, color: colors.foreground),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  const _FilterChipPill({super.key, required this.label, required this.selected, required this.onTap});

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
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
