import 'dart:convert';

import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/ai/agent/tools/tool_execution_context.dart';

/// Handles permission-gated Markdown (`export_summary`) and structured CSV/JSON
/// (`export_structured_data`) exports.
class ExportToolsHandler {
  static const int maxExportBytes = 1024 * 1024; // 1 MiB safety bound

  final ToolExecutionContext context;

  const ExportToolsHandler(this.context);

  /// Validates export payload bounds and filename safety prior to requesting
  /// user approval.
  static void validateExportArguments(Map<String, Object?> args) {
    final content = (args['content'] ?? '').toString().trim();
    if (content.isEmpty) {
      throw const UserFacingException('Cannot export an empty summary.');
    }
    if (content.length > maxExportBytes) {
      throw const ToolPermissionDeniedException('Export payload exceeds the 1 MB safety limit.', toolName: 'export_summary');
    }
    final rawFilename = args['suggested_filename']?.toString();
    if (rawFilename != null && rawFilename.trim().isNotEmpty) {
      ToolExecutionContext.validateSafeExportFilename(rawFilename);
    }
  }

  /// Validates structured CSV/JSON export arguments, schema well-formedness, and
  /// traversal-free basename prior to requesting user approval.
  static ({String format, String safeFilename, String normalizedContent}) validateStructuredExportArguments(Map<String, Object?> args) {
    final format = (args['format'] ?? '').toString().trim().toLowerCase();
    if (format != 'csv' && format != 'json') {
      throw const ToolPermissionDeniedException('Structured export format must be "csv" or "json".', toolName: 'export_structured_data');
    }
    final content = (args['content'] ?? '').toString().trim();
    if (content.isEmpty) {
      throw const UserFacingException('Cannot export empty structured data.');
    }
    if (content.length > maxExportBytes) {
      throw const ToolPermissionDeniedException('Export payload exceeds the 1 MB safety limit.', toolName: 'export_structured_data');
    }

    String normalized;
    if (format == 'json') {
      try {
        final decoded = jsonDecode(content);
        if (decoded is! Map && decoded is! List) {
          throw const FormatException('Root JSON value must be an object or array.');
        }
        normalized = const JsonEncoder.withIndent('  ').convert(decoded);
      } catch (e) {
        throw ToolPermissionDeniedException('Invalid JSON schema for structured export: $e', toolName: 'export_structured_data');
      }
    } else {
      final lines = content.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty).toList();
      if (lines.length < 2) {
        throw const ToolPermissionDeniedException(
          'CSV structured export must include a header row and at least one data row.',
          toolName: 'export_structured_data',
        );
      }
      normalized = '${lines.join('\n')}\n';
    }

    final rawFilename = (args['suggested_filename'] ?? 'folio_export.$format').toString().trim();
    if (rawFilename.contains('..') ||
        rawFilename.contains('/') ||
        rawFilename.contains(r'\') ||
        rawFilename.contains(':') ||
        rawFilename.contains('\x00') ||
        RegExp(r'[\x00-\x1F\x7F]').hasMatch(rawFilename)) {
      throw const ToolPermissionDeniedException(
        'Invalid export filename: path traversal and directory separators are forbidden.',
        toolName: 'export_structured_data',
      );
    }
    final sanitized = rawFilename.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]+'), '_').trim();
    if (sanitized.isEmpty || sanitized.startsWith('.')) {
      throw const ToolPermissionDeniedException('Invalid export filename.', toolName: 'export_structured_data');
    }
    final safeName = sanitized.toLowerCase().endsWith('.$format') ? sanitized : '$sanitized.$format';
    return (format: format, safeFilename: safeName, normalizedContent: normalized);
  }

  Future<AgentToolResult> executeExportSummary(AgentToolInvocation invocation) async {
    final title = (invocation.arguments['title'] ?? 'FolioAgent Summary').toString().trim();
    final content = (invocation.arguments['content'] ?? '').toString().trim();
    final suggestedName = ToolExecutionContext.validateSafeExportFilename(
      invocation.arguments['suggested_filename']?.toString() ?? '${ToolExecutionContext.slugify(title)}.md',
    );

    final fullMarkdown = content.startsWith('# ') ? content : '# $title\n\n$content\n';
    if (context.onExportMarkdown == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'Markdown export handler is not available in this environment.',
        errorMessage: 'No file export handler configured.',
      );
    }

    final savedPath = await context.onExportMarkdown!(suggestedName: suggestedName, content: fullMarkdown);
    if (savedPath == null || savedPath.trim().isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'User cancelled saving "$suggestedName".',
        payload: {'exported': false, 'filename': suggestedName},
      );
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Exported Markdown summary to $savedPath.',
      payload: {
        'exported': true,
        'saved_path': savedPath,
        'filename': suggestedName,
        'bytes_written': fullMarkdown.length,
        ToolExecutionContext.referencedSourcesPayloadKey: [suggestedName],
      },
    );
  }

  Future<AgentToolResult> executeExportStructuredData(AgentToolInvocation invocation) async {
    final validated = validateStructuredExportArguments(invocation.arguments);
    if (context.onExportMarkdown == null) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'File export handler is not available in this environment.',
        errorMessage: 'No file export handler configured.',
      );
    }

    final savedPath = await context.onExportMarkdown!(suggestedName: validated.safeFilename, content: validated.normalizedContent);
    if (savedPath == null || savedPath.trim().isEmpty) {
      return AgentToolResult(
        callId: invocation.callId,
        toolName: invocation.toolName,
        succeeded: false,
        summary: 'User cancelled saving "${validated.safeFilename}".',
        payload: {'exported': false, 'filename': validated.safeFilename, 'format': validated.format},
      );
    }

    return AgentToolResult(
      callId: invocation.callId,
      toolName: invocation.toolName,
      succeeded: true,
      summary: 'Exported validated ${validated.format.toUpperCase()} data to $savedPath.',
      payload: {
        'exported': true,
        'format': validated.format,
        'saved_path': savedPath,
        'filename': validated.safeFilename,
        'bytes_written': validated.normalizedContent.length,
        ToolExecutionContext.referencedSourcesPayloadKey: [validated.safeFilename],
      },
    );
  }

  static const List<AgentToolDefinition> toolDefinitions = [
    AgentToolDefinition(
      name: 'export_summary',
      description: 'Export a Markdown summary or report to a user-selected file (requires explicit user approval).',
      permissionLevel: ToolPermissionLevel.writeExport,
      inputSchema: {
        'type': 'object',
        'properties': {
          'title': {'type': 'string', 'description': 'Report title.'},
          'content': {'type': 'string', 'description': 'Markdown report body.'},
          'suggested_filename': {'type': 'string', 'description': 'Plain filename ending in .md (no directory paths).'},
        },
        'required': ['title', 'content'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'exported': {'type': 'boolean'},
          'saved_path': {'type': 'string'},
          'filename': {'type': 'string'},
        },
      },
    ),
    AgentToolDefinition(
      name: 'export_structured_data',
      description: 'Validate and export well-formed CSV or JSON structured data to a user-selected file (requires explicit user approval).',
      permissionLevel: ToolPermissionLevel.writeExport,
      inputSchema: {
        'type': 'object',
        'properties': {
          'format': {
            'type': 'string',
            'enum': ['csv', 'json'],
            'description': 'Target structured format: csv or json.',
          },
          'content': {'type': 'string', 'description': 'Valid JSON (object/array) or RFC-4180 CSV content.'},
          'suggested_filename': {'type': 'string', 'description': 'Plain filename ending in .csv or .json (no directory paths).'},
        },
        'required': ['format', 'content'],
      },
      outputSchema: {
        'type': 'object',
        'properties': {
          'exported': {'type': 'boolean'},
          'format': {'type': 'string'},
          'saved_path': {'type': 'string'},
          'filename': {'type': 'string'},
        },
      },
    ),
  ];
}
