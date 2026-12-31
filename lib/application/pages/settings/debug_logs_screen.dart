import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/status/app_skeleton.dart';
import 'package:folio_agent/application/core/widgets/layout/centered_page_body.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/empty_state.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/domain/platform_info.dart';
import 'package:folio_agent/providers/core/core_providers.dart';
import 'package:folio_agent/services/logging/production_error_logger.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:path/path.dart' as p;

/// On-device error log browser temporarily available from Settings in all builds.
class DebugLogsScreen extends ConsumerStatefulWidget {
  const DebugLogsScreen({super.key});

  @override
  ConsumerState<DebugLogsScreen> createState() => _DebugLogsScreenState();
}

class _DebugLogsScreenState extends ConsumerState<DebugLogsScreen> {
  List<String> _logFiles = const [];
  String? _selectedLogFile;
  String _logContents = '';
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLogs());
  }

  Future<void> _loadLogs({String? selectedFile}) async {
    if (mounted) setState(() => _isLoading = true);

    try {
      final logger = ref.read(productionErrorLoggerProvider);
      final files = await logger.getAllLogFiles();
      final nextSelection = selectedFile != null && files.contains(selectedFile)
          ? selectedFile
          : (_selectedLogFile != null && files.contains(_selectedLogFile) ? _selectedLogFile : files.firstOrNull);
      final contents = isWeb
          ? await logger.readLogs()
          : nextSelection == null
          ? ''
          : await logger.readLogFile(nextSelection);

      if (!mounted) return;
      setState(() {
        _logFiles = files;
        _selectedLogFile = nextSelection;
        _logContents = contents == 'No logs available' ? '' : contents;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _logContents = 'Could not load saved logs: $error';
        _isLoading = false;
      });
    }
  }

  Future<void> _copyVisibleLogs() async {
    final visible = _visibleLogText;
    if (visible.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: visible));
    if (mounted) showAppToast('Visible log text copied to clipboard', type: ToastificationType.success);
  }

  Future<void> _exportAllLogs() async {
    try {
      final exported = await ref.read(productionErrorLoggerProvider).exportLogs();
      if (!mounted) return;
      if (exported == null) {
        showAppToast('There are no saved logs to export', type: ToastificationType.warning);
        return;
      }

      await Clipboard.setData(ClipboardData(text: exported.path));
      if (mounted) {
        showAppToast('All retained logs were exported locally. The file path was copied.', type: ToastificationType.success);
      }
    } catch (error) {
      if (mounted) showAppToast('Could not export saved logs: $error', type: ToastificationType.error);
    }
  }

  Future<void> _clearLogs() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Clear saved logs?',
      message: 'This permanently removes all saved error logs from this device.',
      confirmLabel: 'Clear logs',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    await ref.read(productionErrorLoggerProvider).clearLogs();
    await _loadLogs();
    if (mounted) showAppToast('Saved logs cleared', type: ToastificationType.success);
  }

  String get _visibleLogText {
    if (_logContents.isEmpty) return '';

    const maxLines = 500;
    var start = _logContents.length;
    var lines = 0;
    while (start > 0 && lines < maxLines) {
      final separator = _logContents.lastIndexOf('\n', start - 1);
      if (separator < 0) {
        start = 0;
        break;
      }
      start = separator;
      lines++;
    }

    if (start <= 0) return _logContents;
    return '… Earlier lines are hidden in this view. Copy the visible text or export all retained logs. …\n${_logContents.substring(start + 1)}';
  }

  String _logTitle(String filePath) {
    final fileName = p.basename(filePath);
    final timestampText = fileName.replaceFirst(ProductionErrorLogger.logFileName, '').replaceFirst(ProductionErrorLogger.logExtension, '');
    final timestamp = int.tryParse(timestampText);
    if (timestamp == null) return fileName;

    final date = DateTime.fromMillisecondsSinceEpoch(timestamp).toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'Session · ${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasLogs = _logContents.isNotEmpty;

    return Scaffold(
      backgroundColor: colors.ground,
      appBar: AppBar(
        title: const Text('Debug logs'),
        actions: [
          IconButton(
            tooltip: 'Refresh logs',
            onPressed: _isLoading ? null : () => unawaited(_loadLogs()),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: CenteredPageBody(
        child: ListView(
          padding: const EdgeInsetsDirectional.only(top: 16, bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
              child: Text(
                'Error logs stay on this device. Recognized credentials are redacted before saving. Up to five 10 MB files are retained.',
                style: textTheme.bodyMedium!.copyWith(color: colors.mutedForeground),
              ),
            ),
            const SizedBox(height: 24),
            if (_isLoading)
              const SettingsSection(header: 'Loading saved logs', children: [AppSkeleton.row()])
            else if (_logFiles.isEmpty && !hasLogs)
              const EmptyState(
                icon: Icons.article_rounded,
                title: 'No saved errors',
                subtitle:
                    'Framework, uncaught async, provider, and explicitly logged app errors appear here. Native process crashes may not be captured.',
              )
            else ...[
              if (_logFiles.isNotEmpty)
                SettingsSection(
                  header: 'Saved sessions (${_logFiles.length})',
                  children: [
                    for (final file in _logFiles)
                      SettingsTile(
                        key: ValueKey('debug_log_file_$file'),
                        icon: Icons.description_rounded,
                        title: _logTitle(file),
                        subtitle: file == _selectedLogFile ? 'Currently viewing' : 'Tap to view this saved log',
                        trailing: file == _selectedLogFile ? Icon(Icons.check_circle_rounded, color: colors.primary) : null,
                        onTap: () => unawaited(_loadLogs(selectedFile: file)),
                      ),
                  ],
                ),
              const SizedBox(height: 24),
              if (hasLogs)
                SettingsSection(
                  header: _selectedLogFile == null ? 'In-memory log' : 'Log contents',
                  children: [
                    Padding(
                      padding: const EdgeInsetsDirectional.all(16),
                      child: SelectableText(
                        _visibleLogText,
                        style: textTheme.bodySmall!.copyWith(fontFamily: 'monospace', color: colors.foreground),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(horizontal: 16),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ShadButton.secondary(
                      leading: const Icon(Icons.copy_rounded, size: AppIconSize.control),
                      onPressed: hasLogs ? () => unawaited(_copyVisibleLogs()) : null,
                      child: const Text('Copy visible log'),
                    ),
                    if (!isWeb && _logFiles.isNotEmpty)
                      ShadButton.secondary(
                        leading: const Icon(Icons.save_alt_rounded, size: AppIconSize.control),
                        onPressed: () => unawaited(_exportAllLogs()),
                        child: const Text('Export all'),
                      ),
                    ShadButton.destructive(
                      leading: const Icon(Icons.delete_outline_rounded, size: AppIconSize.control),
                      onPressed: _logFiles.isEmpty && !hasLogs ? null : () => unawaited(_clearLogs()),
                      child: const Text('Clear all'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
