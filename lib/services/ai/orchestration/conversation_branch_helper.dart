import 'package:folio_agent/domain/ai/ai.dart';

/// Sibling-branch switcher info attached to a visible message in an active branch.
class MessageBranchInfo {
  /// Ordered list of sibling message IDs sharing the same fork parent.
  final List<String> siblingMessageIds;

  /// 0-based index of the currently active sibling.
  final int activeIndex;

  const MessageBranchInfo({required this.siblingMessageIds, required this.activeIndex});

  int get totalBranches => siblingMessageIds.length;
  bool get hasMultipleBranches => siblingMessageIds.length > 1;
  bool get canGoPrevious => activeIndex > 0;
  bool get canGoNext => activeIndex < siblingMessageIds.length - 1;
  String? get previousSiblingId => canGoPrevious ? siblingMessageIds[activeIndex - 1] : null;
  String? get nextSiblingId => canGoNext ? siblingMessageIds[activeIndex + 1] : null;
  String get compactLabel => '${activeIndex + 1} / $totalBranches';
}

/// Pure-Dart conversation branching resolver and Markdown chat exporter.
abstract final class ConversationBranchHelper {
  static const String rootParentKey = '__root__';

  /// Resolves the linear active thread path from a potentially branched flat message list.
  ///
  /// - Legacy linear conversations (where every message has `parentMessageId == null`)
  /// are returned verbatim in sequence order.
  /// - Branched conversations follow [selectedChildByParent] (defaulting to the latest
  /// sibling at each fork) and return per-message [MessageBranchInfo] for `< 1 / N >` UI.
  static ({List<AgentMessage> activeMessages, Map<String, MessageBranchInfo> branchInfoByMessageId}) resolveActiveBranch(
    List<AgentMessage> allMessages, {
    Map<String, String> selectedChildByParent = const {},
  }) {
    if (allMessages.isEmpty) {
      return (activeMessages: const [], branchInfoByMessageId: const {});
    }

    final hasExplicitTree = allMessages.any((m) => m.parentMessageId != null && m.parentMessageId!.isNotEmpty);
    if (!hasExplicitTree) {
      return (activeMessages: allMessages, branchInfoByMessageId: const {});
    }

    // Build parent -> ordered children map. Messages without parentMessageId attach
    // either to root (if first or explicitly root-forked) or to the immediately preceding
    // linear message when mixing legacy messages with newly branched edits.
    final byId = {for (final m in allMessages) m.id: m};
    final childrenByParent = <String, List<AgentMessage>>{};
    String? lastLinearId;

    for (final msg in allMessages) {
      final rawParent = msg.parentMessageId;
      final String parentKey;
      if (rawParent == rootParentKey) {
        parentKey = rootParentKey;
      } else if (rawParent != null && rawParent.isNotEmpty && byId.containsKey(rawParent)) {
        parentKey = rawParent;
      } else if (lastLinearId == null) {
        parentKey = rootParentKey;
      } else {
        parentKey = lastLinearId;
      }
      (childrenByParent[parentKey] ??= <AgentMessage>[]).add(msg);
      if (rawParent == null || rawParent.isEmpty) {
        lastLinearId = msg.id;
      }
    }

    final active = <AgentMessage>[];
    final infoById = <String, MessageBranchInfo>{};
    final visited = <String>{};
    var currentParent = rootParentKey;

    while (true) {
      final children = childrenByParent[currentParent];
      if (children == null || children.isEmpty) break;
      final preferredId = selectedChildByParent[currentParent];
      var activeIdx = children.length - 1;
      if (preferredId != null) {
        final found = children.indexWhere((c) => c.id == preferredId);
        if (found >= 0) activeIdx = found;
      }
      final chosen = children[activeIdx];
      if (!visited.add(chosen.id)) break;

      active.add(chosen);
      if (children.length > 1) {
        infoById[chosen.id] = MessageBranchInfo(siblingMessageIds: [for (final c in children) c.id], activeIndex: activeIdx);
      }
      currentParent = chosen.id;
    }

    return (activeMessages: active, branchInfoByMessageId: infoById);
  }

  /// Exports a conversation branch to clean Markdown preserving inline `[N]` citations
  /// and a deduplicated numbered source bibliography.
  static String exportBranchToMarkdown({
    required AgentConversation conversation,
    required List<AgentMessage> messages,
    DateTime? exportedAt,
  }) {
    final ts = (exportedAt ?? DateTime.now()).toUtc().toIso8601String();
    final buf = StringBuffer()
      ..writeln('# ${conversation.title}')
      ..writeln()
      ..writeln('- **Mode:** ${conversation.agentMode.displayName}')
      ..writeln('- **Exported:** $ts')
      ..writeln()
      ..writeln('---')
      ..writeln();

    final bibliography = <String, ({int index, AgentCitation citation})>{};
    var nextBibIndex = 1;

    for (final msg in messages) {
      final roleHeading = switch (msg.role) {
        ChatMessageRole.user => '## User',
        ChatMessageRole.assistant => '## Assistant',
        ChatMessageRole.system => '## System',
        ChatMessageRole.tool => '## Tool',
      };
      buf
        ..writeln(roleHeading)
        ..writeln()
        ..writeln(msg.content.trim())
        ..writeln();

      if (msg.citations.isNotEmpty) {
        buf.writeln('**Sources cited:**');
        for (final c in msg.citations) {
          final key = '${c.documentId}|${c.chunkId}';
          final entry = bibliography.putIfAbsent(key, () => (index: nextBibIndex++, citation: c));
          buf.writeln(
            '- [${c.citationOrder}] [${c.displayFileName}](folio://viewer/${Uri.encodeComponent(c.documentId)}) (${c.locationLabel}) — Ref #${entry.index}',
          );
        }
        buf.writeln();
      }
    }

    if (bibliography.isNotEmpty) {
      buf
        ..writeln('---')
        ..writeln()
        ..writeln('## Source Bibliography')
        ..writeln();
      final ordered = bibliography.values.toList()..sort((a, b) => a.index.compareTo(b.index));
      for (final item in ordered) {
        final c = item.citation;
        buf.writeln(
          '${item.index}. **${c.displayFileName}** (${c.locationLabel}) — [Open in FolioAgent](folio://viewer/${Uri.encodeComponent(c.documentId)})',
        );
      }
    }

    return buf.toString();
  }
}
