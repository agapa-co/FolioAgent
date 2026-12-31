import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/layout/split_pane_layout.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/viewer/document_viewer_screen.dart';
import 'package:folio_agent/domain/documents/entities/knowledge_graph.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/services/knowledge/knowledge_graph_service.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Interactive 2D Ink Knowledge Graph Canvas.
///
/// Renders deterministic local connections (explicit references, shared entities/tags,
/// and semantic similarity) with zoom/pan, cluster filter, 1–3 hop ego-graph focus,
/// and click-to-preview in a live `SplitPaneLayout`.
class KnowledgeGraphScreen extends ConsumerStatefulWidget {
  const KnowledgeGraphScreen({super.key});

  @override
  ConsumerState<KnowledgeGraphScreen> createState() => _KnowledgeGraphScreenState();
}

class _KnowledgeGraphScreenState extends ConsumerState<KnowledgeGraphScreen> {
  KnowledgeGraphData? _graph;
  bool _loading = true;
  String? _selectedNodeId;
  String? _filterFolderId;
  int _egoHops = 2;
  bool _egoOnly = false;
  double _minCosine = 0.72;

  @override
  void initState() {
    super.initState();
    unawaited(_rebuildGraph());
  }

  Future<void> _rebuildGraph() async {
    setState(() => _loading = true);
    final svc = KnowledgeGraphService(
      documentRepository: ref.read(documentRepositoryProvider),
      folderRepository: ref.read(folderRepositoryProvider),
      knowledgeRepository: ref.read(knowledgeRepositoryProvider),
      embeddingRepository: ref.read(embeddingRepositoryProvider),
      rustEngine: ref.read(rustEngineServiceProvider),
    );
    final activeEmb = ref.read(activeEmbeddingModelProvider).asData?.value?.id;
    final data = await svc.buildGraph(activeEmbeddingModelId: activeEmb, minCosine: _minCosine);
    if (!mounted) return;
    setState(() {
      _graph = data;
      _loading = false;
    });
  }

  KnowledgeGraphData _visibleGraph() {
    final base = _graph ?? const KnowledgeGraphData();
    var current = base;
    if (_filterFolderId != null) {
      final keepIds = {
        for (final n in current.nodes)
          if (n.folderId == _filterFolderId) n.documentId,
      };
      current = KnowledgeGraphData(
        nodes: [
          for (final n in current.nodes)
            if (keepIds.contains(n.documentId)) n,
        ],
        edges: [
          for (final e in current.edges)
            if (keepIds.contains(e.sourceDocumentId) && keepIds.contains(e.targetDocumentId)) e,
        ],
        buildDurationMs: current.buildDurationMs,
      );
    }
    if (_egoOnly && _selectedNodeId != null) {
      current = current.egoGraph(_selectedNodeId!, maxHops: _egoHops);
    }
    return current;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final width = MediaQuery.sizeOf(context).width;
    final visible = _visibleGraph();
    final folders = {for (final n in (_graph?.nodes ?? const <KnowledgeGraphNode>[])) n.folderId: n.folderName};

    final canvasBody = _loading
        ? const Center(child: CircularProgressIndicator())
        : visible.nodes.isEmpty
        ? const EmptyState(
            icon: Icons.hub_rounded,
            title: 'No graph nodes yet',
            subtitle: 'Index local folders to visualize references, shared entities, tags, and semantic links offline.',
          )
        : _ForceGraphCanvas(graph: visible, selectedNodeId: _selectedNodeId, onSelectNode: (id) => setState(() => _selectedNodeId = id));

    final mainContent = (_selectedNodeId != null && width >= 960)
        ? SplitPaneLayout(
            masterWidth: width * 0.58,
            minMasterWidth: 360,
            maxMasterWidth: width - 360,
            minDetailWidth: 340,
            masterBackgroundColor: colors.ground,
            detailBackgroundColor: colors.background,
            master: canvasBody,
            detail: DocumentViewerScreen(
              key: ValueKey('graph_preview_$_selectedNodeId'),
              documentId: _selectedNodeId!,
              embedded: true,
              onCloseEmbedded: () => setState(() => _selectedNodeId = null),
              onExpandEmbedded: () => context.push('/viewer/${Uri.encodeComponent(_selectedNodeId!)}'),
            ),
          )
        : canvasBody;

    return Scaffold(
      key: const Key('knowledge_graph_screen'),
      backgroundColor: colors.ground,
      appBar: AppBar(
        backgroundColor: colors.ground,
        title: Text('Knowledge Graph', style: textTheme.titleLarge),
        actions: [
          if (_graph != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: Center(
                child: StatusPill(
                  label: '${visible.nodes.length} docs · ${visible.edges.length} links · ${_graph!.buildDurationMs}ms',
                  tone: StatusPillTone.neutral,
                ),
              ),
            ),
          IconButton(tooltip: 'Rebuild graph', icon: const Icon(Icons.refresh_rounded), onPressed: () => unawaited(_rebuildGraph())),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                  onTap: () => setState(() => _filterFolderId = null),
                  child: StatusPill(
                    label: 'All folders',
                    tone: _filterFolderId == null ? StatusPillTone.primary : StatusPillTone.neutral,
                    filled: _filterFolderId == null,
                  ),
                ),
                for (final entry in folders.entries)
                  InkWell(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    onTap: () => setState(() => _filterFolderId = entry.key),
                    child: StatusPill(
                      label: entry.value,
                      tone: _filterFolderId == entry.key ? StatusPillTone.primary : StatusPillTone.neutral,
                      filled: _filterFolderId == entry.key,
                    ),
                  ),
                if (_selectedNodeId != null) ...[
                  ShadButton.secondary(
                    size: ShadButtonSize.sm,
                    onPressed: () => setState(() => _egoOnly = !_egoOnly),
                    child: Text(_egoOnly ? 'Show full graph' : '$_egoHops-hop ego focus'),
                  ),
                  if (_egoOnly)
                    for (final h in const [1, 2, 3])
                      InkWell(
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        onTap: () => setState(() => _egoHops = h),
                        child: StatusPill(
                          label: '${h}h',
                          tone: _egoHops == h ? StatusPillTone.primary : StatusPillTone.neutral,
                          filled: _egoHops == h,
                        ),
                      ),
                ],
                ShadButton.ghost(
                  size: ShadButtonSize.sm,
                  onPressed: () {
                    setState(() => _minCosine = _minCosine >= 0.85 ? 0.65 : (_minCosine + 0.08));
                    unawaited(_rebuildGraph());
                  },
                  child: Text('Cosine ≥ ${_minCosine.toStringAsFixed(2)}'),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: colors.border),
          Expanded(child: mainContent),
        ],
      ),
    );
  }
}

class _ForceGraphCanvas extends StatelessWidget {
  const _ForceGraphCanvas({required this.graph, required this.selectedNodeId, required this.onSelectNode});

  final KnowledgeGraphData graph;
  final String? selectedNodeId;
  final ValueChanged<String> onSelectNode;

  Map<String, Offset> _computeLayout(Size size) {
    final nodes = graph.nodes;
    final n = nodes.length;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) * 0.36;
    final positions = <String, Offset>{};
    for (var i = 0; i < n; i++) {
      final angle = (2 * math.pi * i) / math.max(1, n);
      positions[nodes[i].documentId] = Offset(center.dx + radius * math.cos(angle), center.dy + radius * math.sin(angle));
    }

    // 24 deterministic Fruchterman-Reingold spring iterations for clean cluster separation
    if (n > 1 && n <= 200) {
      final k = math.sqrt((size.width * size.height) / n) * 0.45;
      for (var iter = 0; iter < 24; iter++) {
        final disp = {for (final node in nodes) node.documentId: Offset.zero};
        for (var i = 0; i < n; i++) {
          final idA = nodes[i].documentId;
          final posA = positions[idA]!;
          for (var j = i + 1; j < n; j++) {
            final idB = nodes[j].documentId;
            final delta = posA - positions[idB]!;
            final dist = math.max(12.0, delta.distance);
            final repulse = (k * k) / dist;
            final force = (delta / dist) * repulse * 0.08;
            disp[idA] = disp[idA]! + force;
            disp[idB] = disp[idB]! - force;
          }
        }
        for (final e in graph.edges) {
          final pA = positions[e.sourceDocumentId];
          final pB = positions[e.targetDocumentId];
          if (pA == null || pB == null) continue;
          final delta = pA - pB;
          final dist = math.max(12.0, delta.distance);
          final attract = (dist * dist) / k * 0.04 * e.weight;
          final force = (delta / dist) * attract;
          disp[e.sourceDocumentId] = disp[e.sourceDocumentId]! - force;
          disp[e.targetDocumentId] = disp[e.targetDocumentId]! + force;
        }
        for (final node in nodes) {
          final id = node.documentId;
          final d = disp[id]!;
          final step = d.distance > 30 ? (d / d.distance) * 30 : d;
          final next = positions[id]! + step;
          positions[id] = Offset(next.dx.clamp(48.0, size.width - 48.0), next.dy.clamp(48.0, size.height - 48.0));
        }
      }
    }
    return positions;
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return InteractiveViewer(
      minScale: 0.4,
      maxScale: 3.0,
      boundaryMargin: const EdgeInsets.all(120), // ink:allow InteractiveViewer requires EdgeInsets
      child: LayoutBuilder(
        builder: (context, constraints) {
          final canvasSize = Size(math.max(640, constraints.maxWidth), math.max(480, constraints.maxHeight));
          final positions = _computeLayout(canvasSize);

          return SizedBox(
            width: canvasSize.width,
            height: canvasSize.height,
            child: Stack(
              children: [
                CustomPaint(
                  size: canvasSize,
                  painter: _GraphEdgePainter(graph: graph, positions: positions, selectedNodeId: selectedNodeId, colors: colors),
                ),
                for (final node in graph.nodes)
                  if (positions[node.documentId] != null)
                    Positioned(
                      left: positions[node.documentId]!.dx - 64,
                      top: positions[node.documentId]!.dy - 18,
                      child: InkWell(
                        key: Key('graph_node_${node.documentId}'),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                        onTap: () => onSelectNode(node.documentId),
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 140),
                          padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: selectedNodeId == node.documentId ? colors.primary : colors.card,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            border: Border.all(color: selectedNodeId == node.documentId ? colors.primary : colors.border),
                          ),
                          child: Text(
                            node.fileName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelSmall!.copyWith(
                              color: selectedNodeId == node.documentId ? colors.primaryForeground : colors.foreground,
                            ),
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _GraphEdgePainter extends CustomPainter {
  const _GraphEdgePainter({required this.graph, required this.positions, required this.selectedNodeId, required this.colors});

  final KnowledgeGraphData graph;
  final Map<String, Offset> positions;
  final String? selectedNodeId;
  final ShadColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in graph.edges) {
      final a = positions[edge.sourceDocumentId];
      final b = positions[edge.targetDocumentId];
      if (a == null || b == null) continue;
      final isHighlighted = selectedNodeId != null && (edge.sourceDocumentId == selectedNodeId || edge.targetDocumentId == selectedNodeId);
      final paint = Paint()
        ..color = isHighlighted ? colors.primary : colors.border
        ..strokeWidth = isHighlighted ? 2.0 : 1.0
        ..style = PaintingStyle.stroke;
      canvas.drawLine(a, b, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GraphEdgePainter oldDelegate) => oldDelegate.graph != graph || oldDelegate.selectedNodeId != selectedNodeId;
}
