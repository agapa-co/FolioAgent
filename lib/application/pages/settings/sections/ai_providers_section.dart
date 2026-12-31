import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/external_consent_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/memory_manager_dialog.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/provider_config_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/ai/model_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds all Ink-styled sections for `Settings -> AI & Providers`.
List<Widget> buildAiProvidersSettingsSections(BuildContext context, WidgetRef ref, {required VoidCallback onOpenLocalModels}) {
  final colors = ShadTheme.of(context).colorScheme;
  final externalAiEnabled = ref.watch(externalAiEnabledProvider);
  final configuredProviders = ref.watch(configuredProvidersProvider).asData?.value ?? const <ProviderConfiguration>[];
  final keyringBackend = ref.watch(secureStorageProvider).backendName;
  final activeChatLlm = ref.watch(activeChatLlmModelProvider).asData?.value;
  final memorySettings = ref.watch(memorySettingsProvider);
  final savedMemories = ref.watch(memoriesProvider).asData?.value ?? const <AgentMemoryEntry>[];
  final activeMemoryCount = savedMemories.where((m) => m.enabled).length;

  return [
    SettingsSection(
      header: 'AI Memory',
      children: [
        SettingsTile(
          key: const Key('settings_memory_enabled_tile'),
          icon: Icons.psychology_rounded,
          title: 'Cross-conversation memory',
          subtitle: memorySettings.enabled
              ? '$activeMemoryCount of ${savedMemories.length} saved memories active across chats'
              : 'Disabled — conversations will not share saved preferences or facts',
          trailing: ShadSwitch(
            key: const Key('settings_memory_enabled_switch'),
            semanticLabel: 'Enable cross-conversation memory',
            value: memorySettings.enabled,
            onChanged: (value) => unawaited(ref.read(memorySettingsProvider.notifier).setEnabled(value)),
          ),
          showChevron: false,
          onTap: () => unawaited(ref.read(memorySettingsProvider.notifier).setEnabled(!memorySettings.enabled)),
        ),
        SettingsTile(
          key: const Key('settings_memory_external_tile'),
          icon: Icons.shield_rounded,
          title: 'Share memory with external cloud providers',
          subtitle: memorySettings.shareWithExternalProviders
              ? 'Enabled memories may be sent to opted-in external cloud APIs'
              : 'Off by default — saved memories stay strictly on-device with local models',
          trailing: ShadSwitch(
            key: const Key('settings_memory_external_switch'),
            semanticLabel: 'Share memory with external cloud providers',
            value: memorySettings.shareWithExternalProviders,
            enabled: memorySettings.enabled,
            onChanged: (value) => unawaited(ref.read(memorySettingsProvider.notifier).setShareWithExternalProviders(value)),
          ),
          showChevron: false,
          onTap: memorySettings.enabled
              ? () => unawaited(
                  ref.read(memorySettingsProvider.notifier).setShareWithExternalProviders(!memorySettings.shareWithExternalProviders),
                )
              : null,
        ),
        SettingsTile(
          key: const Key('settings_manage_memories_tile'),
          icon: Icons.edit_note_rounded,
          title: 'Manage saved memories',
          subtitle: savedMemories.isEmpty
              ? 'Add, edit, toggle, or delete preferences, facts, projects, and instructions'
              : '${savedMemories.length} saved ${savedMemories.length == 1 ? 'memory' : 'memories'} · Edit or toggle entries',
          onTap: () => unawaited(showMemoryManagerDialog(context, showSettingsToggles: false)),
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'Privacy & offline status',
      children: [
        SettingsTile(
          icon: Icons.verified_user_rounded,
          title: 'Offline-first mode',
          subtitle: 'No mandatory backend, zero telemetry, zero startup network calls',
          trailing: const StatusPill(label: 'Active', tone: StatusPillTone.success, filled: true),
          showChevron: false,
        ),
        SettingsTile(
          key: const Key('settings_external_ai_tile'),
          icon: externalAiEnabled ? Icons.cloud_upload_rounded : Icons.cloud_off_rounded,
          title: 'External AI providers',
          subtitle: externalAiEnabled
              ? 'Opt-in active — toggle off to immediately disable all external APIs'
              : 'Disabled by default — all processing stays local',
          trailing: ShadSwitch(
            key: const Key('settings_external_ai_switch'),
            semanticLabel: 'Enable external AI providers',
            value: externalAiEnabled,
            onChanged: (value) => unawaited(_toggleGlobalExternalAi(context, ref, value)),
          ),
          showChevron: false,
          onTap: () => unawaited(_toggleGlobalExternalAi(context, ref, !externalAiEnabled)),
        ),
        SettingsTile(
          key: const Key('settings_keyring_status_tile'),
          icon: Icons.key_rounded,
          title: 'Credential protection',
          subtitle: 'API keys are stored exclusively in $keyringBackend — never in SQLite or logs',
          trailing: const StatusPill(label: 'OS Keyring', tone: StatusPillTone.neutral),
          showChevron: false,
        ),
      ],
    ),
    const SizedBox(height: 24),
    SettingsSection(
      header: 'AI providers',
      children: [
        if (configuredProviders.isEmpty)
          SettingsTile(
            key: const Key('settings_add_provider_tile'),
            icon: Icons.add_circle_outline_rounded,
            title: 'Add AI provider',
            subtitle: 'Connect Ollama, llama.cpp server, or opt-in OpenAI / Anthropic APIs',
            onTap: () => unawaited(showProviderConfigDialog(context)),
          )
        else ...[
          for (final provider in configuredProviders)
            SettingsTile(
              key: Key('settings_provider_tile_${provider.id}'),
              icon: provider.isExternal ? Icons.cloud_upload_rounded : (provider.isInAppLocal ? Icons.memory_rounded : Icons.dns_rounded),
              title: provider.name,
              subtitle: provider.isInAppLocal
                  ? 'In-app llama.cpp · ${activeChatLlm?.name ?? provider.modelIdentifier} · 100% offline'
                  : '${provider.providerType.shortLabel} · ${provider.modelIdentifier} · ${provider.normalizedEndpoint}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StatusPill(
                    label: provider.isExternal ? 'External' : (provider.isInAppLocal ? 'On-device' : 'Local'),
                    tone: provider.isExternal ? StatusPillTone.warning : StatusPillTone.neutral,
                    filled: provider.isExternal && provider.enabled,
                  ),
                  const SizedBox(width: 8),
                  ShadSwitch(
                    key: Key('settings_provider_switch_${provider.id}'),
                    semanticLabel: 'Enable ${provider.name}',
                    value: provider.enabled && (!provider.isExternal || externalAiEnabled),
                    onChanged: (value) => unawaited(_toggleProviderEnabled(context, ref, provider, value)),
                  ),
                  IconButton(
                    key: Key('settings_provider_delete_${provider.id}'),
                    tooltip: 'Remove provider',
                    onPressed: () => unawaited(_deleteProvider(context, ref, provider)),
                    icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                  ),
                ],
              ),
              showChevron: false,
              onTap: provider.isInAppLocal
                  ? () {
                      ref.read(modelManagerControllerProvider.notifier).selectRoleTab(ModelRole.chatLlm);
                      onOpenLocalModels();
                    }
                  : () => unawaited(showProviderConfigDialog(context, existing: provider)),
            ),
          SettingsTile(
            key: const Key('settings_add_provider_button'),
            icon: Icons.add_rounded,
            title: 'Add AI provider',
            subtitle: 'Configure another local inference server or external API endpoint',
            onTap: () => unawaited(showProviderConfigDialog(context)),
          ),
        ],
      ],
    ),
  ];
}

Future<void> _toggleGlobalExternalAi(BuildContext context, WidgetRef ref, bool nextEnabled) async {
  if (!nextEnabled) {
    await ref.read(externalAiEnabledProvider.notifier).disableAllExternal();
    showAppToast('All external AI providers disabled', type: ToastificationType.success);
    return;
  }

  final approved = await showEnableExternalAiGlobalDialog(context);
  if (!approved) return;
  await ref.read(externalAiEnabledProvider.notifier).setEnabled(true);
  showAppToast('External AI opt-in enabled. Per-endpoint consent still applies.', type: ToastificationType.warning);
}

Future<void> _toggleProviderEnabled(BuildContext context, WidgetRef ref, ProviderConfiguration provider, bool nextEnabled) async {
  if (!nextEnabled) {
    await ref.read(aiProviderManagerProvider.notifier).setProviderEnabled(provider, false);
    return;
  }

  ProviderConsentRecord? grantedConsent;
  if (provider.isExternal) {
    if (!ref.read(externalAiEnabledProvider)) {
      final allowGlobal = await showEnableExternalAiGlobalDialog(context);
      if (!allowGlobal || !context.mounted) return;
      await ref.read(externalAiEnabledProvider.notifier).setEnabled(true);
    }

    if (!provider.hasValidConsent) {
      if (!context.mounted) return;
      grantedConsent = await showExternalProviderConsentDialog(context, providerName: provider.name, endpoint: provider.endpoint);
      if (grantedConsent == null) return;
    }
  }

  try {
    await ref.read(aiProviderManagerProvider.notifier).setProviderEnabled(provider, true, grantedConsent: grantedConsent);
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  }
}

Future<void> _deleteProvider(BuildContext context, WidgetRef ref, ProviderConfiguration provider) async {
  final confirmed = await showConfirmDialog(
    context,
    title: 'Remove AI provider?',
    message: 'Remove "${provider.name}" and delete any API key saved in OS secure storage for this provider?',
    confirmLabel: 'Remove',
    destructive: true,
  );
  if (!confirmed) return;
  await ref.read(aiProviderManagerProvider.notifier).deleteProvider(provider);
  showAppToast('Removed "${provider.name}"');
}
