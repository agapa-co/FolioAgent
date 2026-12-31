import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/providers/system/local_mcp_providers.dart';
import 'package:folio_agent/services/mcp/local_mcp_server.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the Ink-styled `Local MCP server (read-only)` section inside
/// `Settings -> Backup & Diagnostics`.
Widget buildLocalMcpSettingsSection(BuildContext context, WidgetRef ref) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final mcp = ref.watch(localMcpControllerProvider);

  return SettingsSection(
    header: 'Local MCP server (read-only)',
    children: [
      Padding(
        key: const Key('settings_mcp_overview'),
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Model Context Protocol loopback endpoint', style: textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Lets local AI clients (Claude Desktop, Cursor, custom agents) query your offline FolioAgent index strictly over 127.0.0.1 with bearer token auth. Zero write or delete tools are exposed.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                const StatusPill(label: '127.0.0.1 Loopback Only', icon: Icons.shield_rounded, tone: StatusPillTone.success),
                StatusPill(label: 'Read-Only · ${LocalMcpServer.readOnlyAllowedTools.length} tools', icon: Icons.visibility_rounded),
                if (mcp.isRunning && mcp.boundPort != null)
                  StatusPill(
                    key: const Key('settings_mcp_running_pill'),
                    label: 'Running :${mcp.boundPort}',
                    icon: Icons.dns_rounded,
                    tone: StatusPillTone.success,
                  ),
              ],
            ),
          ],
        ),
      ),
      SettingsTile(
        key: const Key('settings_mcp_http_tile'),
        icon: Icons.hub_rounded,
        title: 'Enable loopback MCP HTTP server',
        subtitle: mcp.endpointUrl != null
            ? 'Serving authenticated JSON-RPC at ${mcp.endpointUrl}'
            : 'Off by default. Headless stdio mode is also available via "folio_agent --mcp-stdio".',
        trailing: ShadSwitch(
          key: const Key('settings_mcp_http_switch'),
          semanticLabel: 'Enable loopback MCP HTTP server',
          value: mcp.isRunning,
          enabled: !mcp.isBusy,
          onChanged: (value) => unawaited(_toggleMcpServer(ref, value)),
        ),
        showChevron: false,
        onTap: mcp.isBusy ? null : () => unawaited(_toggleMcpServer(ref, !mcp.isRunning)),
      ),
      if (mcp.isRunning && mcp.endpointUrl != null)
        Padding(
          key: const Key('settings_mcp_connection_card'),
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsetsDirectional.all(12),
                decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: SelectableText(
                    mcp.endpointUrl!,
                    key: const Key('settings_mcp_endpoint_text'),
                    style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ShadButton(
                    key: const Key('settings_mcp_copy_token_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.key_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_copyBearerToken(ref, rotate: false)),
                    child: const Text('Copy bearer token'),
                  ),
                  ShadButton.secondary(
                    key: const Key('settings_mcp_copy_config_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.code_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_copyClientConfig(ref)),
                    child: const Text('Copy client JSON'),
                  ),
                  ShadButton.secondary(
                    key: const Key('settings_mcp_rotate_token_button'),
                    size: ShadButtonSize.sm,
                    leading: const Icon(Icons.refresh_rounded, size: AppIconSize.control),
                    onPressed: () => unawaited(_copyBearerToken(ref, rotate: true)),
                    child: const Text('Rotate token'),
                  ),
                ],
              ),
            ],
          ),
        ),
      SettingsTile(
        key: const Key('settings_mcp_port_tile'),
        icon: Icons.settings_ethernet_rounded,
        title: 'Preferred loopback port',
        subtitle: mcp.preferredPort == 0 ? 'Automatic ephemeral port' : '127.0.0.1:${mcp.preferredPort}',
        onTap: mcp.isBusy ? null : () => unawaited(_editMcpPort(context, ref, mcp.preferredPort)),
      ),
    ],
  );
}

Future<void> _toggleMcpServer(WidgetRef ref, bool enable) async {
  try {
    if (enable) {
      final started = await ref.read(localMcpControllerProvider.notifier).startServer();
      showAppToast('Read-only MCP server listening on 127.0.0.1:${started.port}', type: ToastificationType.success);
    } else {
      await ref.read(localMcpControllerProvider.notifier).stopServer();
      showAppToast('Stopped local MCP server', type: ToastificationType.info);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Local MCP error: $e', type: ToastificationType.error);
  }
}

Future<void> _copyBearerToken(WidgetRef ref, {required bool rotate}) async {
  try {
    final token = await ref.read(localMcpControllerProvider.notifier).getOrRotateBearerToken(rotate: rotate);
    await Clipboard.setData(ClipboardData(text: token));
    showAppToast(
      rotate ? 'Rotated & copied new MCP bearer token (stored in OS keyring)' : 'Copied MCP bearer token from OS keyring',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not read MCP bearer token: $e', type: ToastificationType.error);
  }
}

Future<void> _copyClientConfig(WidgetRef ref) async {
  try {
    final snippet = await ref.read(localMcpControllerProvider.notifier).buildClientConfigJson(includeBearerToken: true);
    await Clipboard.setData(ClipboardData(text: snippet));
    showAppToast('Copied MCP client JSON configuration', type: ToastificationType.success);
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not generate MCP client JSON: $e', type: ToastificationType.error);
  }
}

Future<void> _editMcpPort(BuildContext context, WidgetRef ref, int currentPort) async {
  final controller = TextEditingController(text: '$currentPort');
  final raw = await showDialog<String>(
    context: context,
    builder: (ctx) => AppDialog(
      key: const Key('mcp_port_dialog'),
      title: 'Local MCP loopback port',
      maxWidth: 400,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        ShadButton(onPressed: () => Navigator.of(ctx).pop(controller.text.trim()), child: const Text('Save')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Set a local TCP port on 127.0.0.1 (enter 0 for an automatic port):'),
          const SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ShadInput(controller: controller, autofocus: true, placeholder: const Text('48422')),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  if (raw == null || raw.isEmpty) return;
  final parsed = int.tryParse(raw);
  if (parsed == null || parsed < 0 || parsed > 65535) {
    showAppToast('Port must be between 0 and 65535', type: ToastificationType.warning);
    return;
  }
  try {
    await ref.read(localMcpControllerProvider.notifier).setPreferredPort(parsed);
    showAppToast('Saved MCP loopback port', type: ToastificationType.success);
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  }
}
