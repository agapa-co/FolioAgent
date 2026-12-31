/// Permission tier enforced for every registered AI agent tool.
enum ToolPermissionLevel {
  /// Read-only inspection/search tools that can run automatically and transparently.
  readOnly,

  /// Export/save actions requiring explicit user approval before writing files.
  writeExport,

  /// Index or document modification actions requiring explicit user approval.
  mutateIndex,

  /// Destructive actions requiring explicit confirmation and never invoked implicitly.
  destructive,
}

/// Schema definition of an allow-listed AI agent tool.
class AgentToolDefinition {
  final String name;
  final String description;
  final ToolPermissionLevel permissionLevel;
  final Map<String, Object?> inputSchema;
  final Map<String, Object?> outputSchema;

  const AgentToolDefinition({
    required this.name,
    required this.description,
    required this.permissionLevel,
    required this.inputSchema,
    required this.outputSchema,
  });
}

/// Structured invocation request for an allow-listed tool.
class AgentToolInvocation {
  final String callId;
  final String toolName;
  final Map<String, Object?> arguments;

  const AgentToolInvocation({required this.callId, required this.toolName, this.arguments = const {}});
}

/// Structured outcome returned by [IToolExecutor.execute].
class AgentToolResult {
  final String callId;
  final String toolName;
  final bool succeeded;
  final String summary;
  final Map<String, Object?> payload;
  final String? errorMessage;

  const AgentToolResult({
    required this.callId,
    required this.toolName,
    required this.succeeded,
    required this.summary,
    this.payload = const {},
    this.errorMessage,
  });
}

/// Callback invoked before executing any non-read-only tool.
typedef ToolApprovalCallback = Future<bool> Function(AgentToolDefinition definition, AgentToolInvocation invocation);

/// Pure-Dart contract for FolioAgent's allow-listed, permission-gated tool
/// registry.
abstract interface class IToolExecutor {
  /// Returns all registered allow-listed tools and their JSON schemas.
  List<AgentToolDefinition> get registeredTools;

  /// Looks up a registered tool definition by [toolName], or `null` if not allow-listed.
  AgentToolDefinition? findTool(String toolName);

  /// Executes [invocation] after enforcing allow-list membership and permission gates.
  ///
  /// Throws [ToolPermissionDeniedException] when a tool is unregistered or declined.
  Future<AgentToolResult> execute(AgentToolInvocation invocation, {ToolApprovalCallback? onApprovalRequired});
}
