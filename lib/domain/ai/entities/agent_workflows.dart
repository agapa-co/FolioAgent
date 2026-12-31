import 'package:folio_agent/domain/ai/entities/chat_models.dart';
import 'package:folio_agent/domain/ai/entities/conversation_models.dart';

/// High-value guided document workflows surfaced across Home, Documents detail,
/// and AI Assistant.
enum AgentWorkflowKind {
  summarizeDocument,
  summarizeFolder,
  compareDocuments,
  extractStructuredData,
  explainTechnicalDocument,
  exportMarkdownReport;

  String get title => switch (this) {
    AgentWorkflowKind.summarizeDocument => 'Summarize document',
    AgentWorkflowKind.summarizeFolder => 'Summarize folder',
    AgentWorkflowKind.compareDocuments => 'Compare documents',
    AgentWorkflowKind.extractStructuredData => 'Extract structured data',
    AgentWorkflowKind.explainTechnicalDocument => 'Explain technical doc',
    AgentWorkflowKind.exportMarkdownReport => 'Export Markdown report',
  };

  String get subtitle => switch (this) {
    AgentWorkflowKind.summarizeDocument => 'Distill key points, structure, and citations from a single file',
    AgentWorkflowKind.summarizeFolder => 'Synthesize findings across all documents in a folder',
    AgentWorkflowKind.compareDocuments => 'Compare two or more documents and highlight conflicts',
    AgentWorkflowKind.extractStructuredData => 'Extract dates, names, amounts, and identifiers into a table',
    AgentWorkflowKind.explainTechnicalDocument => 'Break down architecture, concepts, and edge cases clearly',
    AgentWorkflowKind.exportMarkdownReport => 'Draft a cited report and save to Markdown (approval-gated)',
  };

  AgentMode get recommendedMode => switch (this) {
    AgentWorkflowKind.summarizeDocument ||
    AgentWorkflowKind.summarizeFolder ||
    AgentWorkflowKind.compareDocuments ||
    AgentWorkflowKind.extractStructuredData ||
    AgentWorkflowKind.exportMarkdownReport => AgentMode.documentOnly,
    AgentWorkflowKind.explainTechnicalDocument => AgentMode.hybrid,
  };
}

/// Ready-to-run guided prompt + conversation scoping payload produced by
/// [AgentWorkflowBuilder] and consumed by `AiAssistantScreen`.
class PendingAgentWorkflow {
  final AgentWorkflowKind kind;
  final String conversationTitle;
  final String prompt;
  final AgentMode recommendedMode;
  final ConversationRetrievalSettings retrievalSettings;
  final bool autoSend;

  const PendingAgentWorkflow({
    required this.kind,
    required this.conversationTitle,
    required this.prompt,
    required this.recommendedMode,
    this.retrievalSettings = const ConversationRetrievalSettings(),
    this.autoSend = true,
  });
}

/// Pure-Dart prompt and retrieval-scope builder for all 6 guided workflows.
abstract final class AgentWorkflowBuilder {
  static PendingAgentWorkflow summarizeDocument({
    required String documentId,
    required String fileName,
    String? folderId,
    bool autoSend = true,
  }) {
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.summarizeDocument,
      conversationTitle: 'Summary · $fileName',
      prompt:
          'Summarize the indexed document "$fileName" (document_id: "$documentId"). '
          'Cover the main purpose, key sections, critical facts, and action items with inline citations [1], [2], etc.',
      recommendedMode: AgentWorkflowKind.summarizeDocument.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: folderId != null ? {folderId} : const {}),
      autoSend: autoSend,
    );
  }

  static PendingAgentWorkflow summarizeFolder({
    required String folderId,
    required String folderName,
    String? focusTopic,
    bool autoSend = true,
  }) {
    final focus = (focusTopic != null && focusTopic.trim().isNotEmpty) ? ' Focus specifically on: ${focusTopic.trim()}.' : '';
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.summarizeFolder,
      conversationTitle: 'Folder summary · $folderName',
      prompt:
          'Summarize all indexed documents in folder "$folderName" (folder_id: "$folderId").$focus '
          'Group findings by theme, mention each relevant file, and attach inline citations [1], [2], etc. for every claim.',
      recommendedMode: AgentWorkflowKind.summarizeFolder.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: {folderId}, maxChunks: 12),
      autoSend: autoSend,
    );
  }

  static PendingAgentWorkflow compareDocuments({
    required List<({String id, String fileName, String? folderId})> documents,
    String? aspect,
    bool autoSend = true,
  }) {
    final labels = [for (final d in documents) '"${d.fileName}" (document_id: "${d.id}")'].join(', ');
    final folderScope = {
      for (final d in documents)
        if (d.folderId != null && d.folderId!.isNotEmpty) d.folderId!,
    };
    final focus = (aspect != null && aspect.trim().isNotEmpty) ? ' Focus comparison on: ${aspect.trim()}.' : '';
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.compareDocuments,
      conversationTitle: documents.length == 2
          ? 'Compare · ${documents[0].fileName} vs ${documents[1].fileName}'
          : 'Compare ${documents.length} documents',
      prompt:
          'Compare these indexed documents using compare_documents: $labels.$focus '
          'Highlight shared requirements, key differences, and any conflicting statements with inline citations [1], [2], etc.',
      recommendedMode: AgentWorkflowKind.compareDocuments.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: folderScope, maxChunks: 12),
      autoSend: autoSend,
    );
  }

  static PendingAgentWorkflow extractStructuredData({
    String? documentId,
    String? fileName,
    String? folderId,
    String? fieldsDescription,
    bool autoSend = true,
  }) {
    final target = (documentId != null && fileName != null)
        ? 'the document "$fileName" (document_id: "$documentId")'
        : 'my indexed documents';
    final fields = (fieldsDescription != null && fieldsDescription.trim().isNotEmpty)
        ? fieldsDescription.trim()
        : 'dates, people/organization names, monetary amounts, version numbers, and technical identifiers';
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.extractStructuredData,
      conversationTitle: fileName != null ? 'Extract data · $fileName' : 'Extract structured data',
      prompt:
          'Extract structured data ($fields) from $target. '
          'Present the extracted items in a clear Markdown table or bullet list with exact values and inline citations [1], [2], etc. '
          'Do not guess missing values.',
      recommendedMode: AgentWorkflowKind.extractStructuredData.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: folderId != null ? {folderId} : const {}, maxChunks: 10),
      autoSend: autoSend,
    );
  }

  static PendingAgentWorkflow explainTechnicalDocument({
    required String documentId,
    required String fileName,
    String? folderId,
    String? question,
    bool autoSend = true,
  }) {
    final extra = (question != null && question.trim().isNotEmpty) ? ' Specifically address: ${question.trim()}.' : '';
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.explainTechnicalDocument,
      conversationTitle: 'Explain · $fileName',
      prompt:
          'Explain the technical content of "$fileName" (document_id: "$documentId") clearly.$extra '
          'Separate facts cited directly from the document [1], [2] from any general background explanations.',
      recommendedMode: AgentWorkflowKind.explainTechnicalDocument.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: folderId != null ? {folderId} : const {}),
      autoSend: autoSend,
    );
  }

  static PendingAgentWorkflow exportMarkdownReport({
    required String topic,
    String? suggestedFilename,
    Set<String> folderIds = const {},
    bool autoSend = true,
  }) {
    final trimmedTopic = topic.trim().isEmpty ? 'Indexed Documents Summary' : topic.trim();
    final safeSlug = trimmedTopic.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    final fileName = (suggestedFilename != null && suggestedFilename.trim().isNotEmpty)
        ? suggestedFilename.trim()
        : '${safeSlug.isEmpty ? 'report' : safeSlug}.md';
    return PendingAgentWorkflow(
      kind: AgentWorkflowKind.exportMarkdownReport,
      conversationTitle: 'Report · $trimmedTopic',
      prompt:
          'Research my indexed documents about "$trimmedTopic", draft a structured Markdown report with inline citations [1], [2], etc., '
          'and call the export_summary tool with suggested_filename "$fileName" so I can review and approve saving the report.',
      recommendedMode: AgentWorkflowKind.exportMarkdownReport.recommendedMode,
      retrievalSettings: ConversationRetrievalSettings(folderIds: folderIds, maxChunks: 12),
      autoSend: autoSend,
    );
  }
}
