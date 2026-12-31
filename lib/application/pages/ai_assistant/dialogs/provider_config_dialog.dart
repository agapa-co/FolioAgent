import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/ai_assistant/dialogs/external_consent_dialog.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/model_reasoning_profile.dart';
import 'package:folio_agent/providers/ai/ai_providers.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:uuid/uuid.dart';

/// Opens the Ink [AppDialog] for creating or editing an AI provider configuration
/// (OpenAI-compatible, Anthropic-compatible, Ollama, `llama.cpp` server, or local
/// OpenAI-compatible server).
Future<ProviderConfiguration?> showProviderConfigDialog(BuildContext context, {ProviderConfiguration? existing}) {
  return showDialog<ProviderConfiguration>(
    context: context,
    builder: (_) => _ProviderConfigDialog(existing: existing),
  );
}

class _ProviderConfigDialog extends ConsumerStatefulWidget {
  const _ProviderConfigDialog({this.existing});

  final ProviderConfiguration? existing;

  @override
  ConsumerState<_ProviderConfigDialog> createState() => _ProviderConfigDialogState();
}

class _ProviderConfigDialogState extends ConsumerState<_ProviderConfigDialog> {
  static const Uuid _uuid = Uuid();

  late final String _providerId;
  late AiProviderType _type;
  late final TextEditingController _nameController;
  late final TextEditingController _endpointController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _modelController;
  late final TextEditingController _timeoutController;
  late final TextEditingController _maxTokensController;
  late final TextEditingController _contextLengthController;
  late final TextEditingController _customHeadersController;

  late bool _streamingEnabled;
  late bool _enabled;
  late bool _isDefault;
  late bool _allowNonLoopback;
  late ModelReasoningProfile _reasoningProfile;
  ProviderConsentRecord? _consent;

  bool _obscureKey = true;
  bool _clearStoredKey = false;
  bool _showAdvanced = false;
  bool _isTesting = false;
  bool _isSaving = false;
  ProviderConnectionTestResult? _lastTestResult;
  String? _errorText;
  List<DiscoveredModel> _discoveredModels = const [];

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _providerId = existing?.id ?? _uuid.v4();
    _type = existing?.providerType ?? AiProviderType.ollama;
    _nameController = TextEditingController(text: existing?.name ?? _defaultNameFor(_type));
    _endpointController = TextEditingController(text: existing?.endpoint ?? _type.defaultEndpoint);
    _apiKeyController = TextEditingController();
    _modelController = TextEditingController(text: existing?.modelIdentifier ?? _type.defaultModelId);
    _timeoutController = TextEditingController(text: '${existing?.settings.timeoutSeconds ?? ProviderSettings.defaultTimeoutSeconds}');
    _maxTokensController = TextEditingController(text: '${existing?.settings.maxOutputTokens ?? ProviderSettings.defaultMaxOutputTokens}');
    _contextLengthController = TextEditingController(text: '${existing?.settings.contextLength ?? ProviderSettings.defaultContextLength}');
    _customHeadersController = TextEditingController(
      text: existing == null ? '' : existing.settings.customHeaders.entries.map((e) => '${e.key}: ${e.value}').join('\n'),
    );
    _streamingEnabled = existing?.settings.streamingEnabled ?? true;
    _enabled = existing?.enabled ?? !_type.isExternal;
    _isDefault = existing?.isDefault ?? false;
    _allowNonLoopback = existing?.settings.allowNonLoopbackLocalServer ?? false;
    _reasoningProfile = existing?.settings.reasoningProfile ?? ModelReasoningProfile.auto;
    _consent = existing?.settings.consent;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _endpointController.dispose();
    _apiKeyController.dispose();
    _modelController.dispose();
    _timeoutController.dispose();
    _maxTokensController.dispose();
    _contextLengthController.dispose();
    _customHeadersController.dispose();
    super.dispose();
  }

  static String _defaultNameFor(AiProviderType type) => switch (type) {
    AiProviderType.ollama => 'Local Ollama',
    AiProviderType.llamaCppServer => 'Local llama.cpp Server',
    AiProviderType.localOpenAiCompatible => 'Local OpenAI Server',
    AiProviderType.openaiCompatible => 'OpenAI API',
    AiProviderType.anthropicCompatible => 'Anthropic API',
    AiProviderType.inAppLlama => 'In-App GGUF',
  };

  void _onTypeChanged(AiProviderType? next) {
    if (next == null || next == _type) return;
    final previousDefaultName = _defaultNameFor(_type);
    final previousDefaultEndpoint = _type.defaultEndpoint;
    final previousDefaultModel = _type.defaultModelId;
    setState(() {
      _type = next;
      if (_nameController.text.trim().isEmpty || _nameController.text.trim() == previousDefaultName) {
        _nameController.text = _defaultNameFor(next);
      }
      if (_endpointController.text.trim().isEmpty || _endpointController.text.trim() == previousDefaultEndpoint) {
        _endpointController.text = next.defaultEndpoint;
      }
      if (_modelController.text.trim().isEmpty || _modelController.text.trim() == previousDefaultModel) {
        _modelController.text = next.defaultModelId;
      }
      if (next.isExternal && widget.existing == null) {
        _enabled = false;
      } else if (!next.isExternal && widget.existing == null) {
        _enabled = true;
      }
      _lastTestResult = null;
      _discoveredModels = const [];
      _errorText = null;
    });
  }

  Map<String, String> _parseCustomHeaders() {
    final result = <String, String>{};
    for (final rawLine in _customHeadersController.text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final sep = line.indexOf(':');
      if (sep <= 0) continue;
      final key = line.substring(0, sep).trim();
      final value = line.substring(sep + 1).trim();
      if (key.isNotEmpty && value.isNotEmpty) {
        result[key] = value;
      }
    }
    return result;
  }

  ProviderConfiguration _buildCandidate({bool? enabledOverride, ProviderConsentRecord? consentOverride}) {
    final now = DateTime.now().toUtc();
    final timeout = int.tryParse(_timeoutController.text.trim()) ?? ProviderSettings.defaultTimeoutSeconds;
    final maxOut = int.tryParse(_maxTokensController.text.trim()) ?? ProviderSettings.defaultMaxOutputTokens;
    final ctxLen = int.tryParse(_contextLengthController.text.trim()) ?? ProviderSettings.defaultContextLength;
    return ProviderConfiguration(
      id: _providerId,
      providerType: _type,
      name: _nameController.text.trim(),
      endpoint: _endpointController.text.trim(),
      encryptedApiKeyReference: _clearStoredKey ? null : widget.existing?.encryptedApiKeyReference,
      modelIdentifier: _modelController.text.trim(),
      settings: ProviderSettings(
        timeoutSeconds: timeout.clamp(5, 600),
        maxOutputTokens: maxOut.clamp(64, 131072),
        contextLength: ctxLen.clamp(512, 2000000),
        streamingEnabled: _streamingEnabled,
        customHeaders: _parseCustomHeaders(),
        consent: consentOverride ?? _consent,
        allowNonLoopbackLocalServer: _allowNonLoopback,
        reasoningProfile: _reasoningProfile,
      ),
      enabled: enabledOverride ?? _enabled,
      isDefault: _isDefault,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
    );
  }

  Future<bool> _ensureExternalConsentIfNeeded(ProviderConfiguration candidate) async {
    if (!candidate.isExternal) return true;

    // 1. Ensure global external AI switch is enabled with explicit user confirmation.
    if (!ref.read(externalAiEnabledProvider)) {
      final allowGlobal = await showEnableExternalAiGlobalDialog(context);
      if (!allowGlobal || !mounted) return false;
      await ref.read(externalAiEnabledProvider.notifier).setEnabled(true);
    }

    // 2. Ensure per-endpoint consent matches the exact normalized endpoint.
    if (!candidate.hasValidConsent) {
      if (!mounted) return false;
      final recorded = await showExternalProviderConsentDialog(
        context,
        providerName: candidate.name.isEmpty ? candidate.providerType.displayName : candidate.name,
        endpoint: candidate.endpoint,
      );
      if (recorded == null || !mounted) return false;
      setState(() => _consent = recorded);
    }

    return true;
  }

  Future<void> _testConnection() async {
    setState(() {
      _errorText = null;
      _lastTestResult = null;
    });

    final candidate = _buildCandidate();
    final validation = EndpointValidator.validate(candidate.endpoint, isExternal: candidate.isExternal);
    if (!validation.isValid) {
      setState(() => _errorText = validation.errorMessage);
      return;
    }

    if (candidate.isExternal) {
      final approved = await _ensureExternalConsentIfNeeded(candidate);
      if (!approved) return;
    }

    setState(() => _isTesting = true);
    try {
      final withConsent = _buildCandidate(consentOverride: _consent);
      final result = await ref
          .read(aiProviderManagerProvider.notifier)
          .testConnection(withConsent, unsavedApiKey: _apiKeyController.text.trim());
      if (!mounted) return;
      setState(() {
        _lastTestResult = result;
        _discoveredModels = result.discoveredModels;
        if (_modelController.text.trim().isEmpty && result.discoveredModels.isNotEmpty) {
          _modelController.text = result.discoveredModels.first.id;
        }
      });
    } on UserFacingException catch (e) {
      if (!mounted) return;
      setState(() => _errorText = e.message);
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _save() async {
    setState(() => _errorText = null);

    var candidate = _buildCandidate();
    final validation = EndpointValidator.validate(candidate.endpoint, isExternal: candidate.isExternal);
    if (!validation.isValid) {
      setState(() => _errorText = validation.errorMessage);
      return;
    }
    if (candidate.name.isEmpty) {
      setState(() => _errorText = 'Enter a display name for this provider.');
      return;
    }
    if (candidate.modelIdentifier.isEmpty) {
      setState(() => _errorText = 'Enter a model identifier (or click Test connection to discover models).');
      return;
    }

    if (candidate.isExternal && candidate.enabled) {
      final approved = await _ensureExternalConsentIfNeeded(candidate);
      if (!approved) return;
      candidate = _buildCandidate(consentOverride: _consent);
    }

    setState(() => _isSaving = true);
    try {
      final saved = await ref
          .read(aiProviderManagerProvider.notifier)
          .saveProvider(config: candidate, newApiKey: _apiKeyController.text.trim(), clearApiKey: _clearStoredKey);
      if (!mounted) return;
      showAppToast('Saved "${saved.name}"', type: ToastificationType.success);
      Navigator.of(context).pop(saved);
    } on UserFacingException catch (e) {
      if (!mounted) return;
      setState(() => _errorText = e.message);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final keyringBackend = ref.watch(secureStorageProvider).backendName;
    final validation = EndpointValidator.validate(_endpointController.text, isExternal: _type.isExternal);
    final hasExistingKey = (widget.existing?.hasStoredApiKeyReference ?? false) && !_clearStoredKey;
    final reasoningInfo = ModelReasoningDetector.resolve(
      profile: _reasoningProfile,
      modelId: _modelController.text.trim().isEmpty ? _type.defaultModelId : _modelController.text.trim(),
    );

    return AppDialog(
      title: widget.existing == null ? 'Add AI provider' : 'Configure AI provider',
      maxWidth: 520,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton.secondary(
          key: const Key('provider_test_connection_button'),
          enabled: !_isTesting && !_isSaving,
          leading: Icon(_isTesting ? Icons.hourglass_top_rounded : Icons.wifi_tethering_rounded, size: AppIconSize.control),
          onPressed: () => unawaited(_testConnection()),
          child: Text(_isTesting ? 'Testing...' : 'Test & discover'),
        ),
        ShadButton(
          key: const Key('provider_save_button'),
          enabled: !_isSaving,
          onPressed: () => unawaited(_save()),
          child: Text(_isSaving ? 'Saving...' : 'Save'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              StatusPill(
                label: _type.isExternal ? 'External API (opt-in)' : 'Local inference server',
                icon: _type.isExternal ? Icons.cloud_upload_rounded : Icons.dns_rounded,
                tone: _type.isExternal ? StatusPillTone.warning : StatusPillTone.neutral,
                filled: _type.isExternal,
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Provider type', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadSelect<AiProviderType>(
            key: const Key('provider_type_select'),
            initialValue: _type,
            onChanged: _onTypeChanged,
            selectedOptionBuilder: (_, value) => Text(
              value.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
            ),
            options: [for (final type in AiProviderType.configurableHttpTypes) ShadOption(value: type, child: Text(type.displayName))],
          ),
          const SizedBox(height: 12),
          Text('Display name', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('provider_name_input'),
            controller: _nameController,
            placeholder: const Text('e.g. Local Ollama or OpenAI'),
          ),
          const SizedBox(height: 12),
          Text('Endpoint URL', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('provider_endpoint_input'),
            controller: _endpointController,
            placeholder: Text(_type.defaultEndpoint),
            onChanged: (_) => setState(() {
              _lastTestResult = null;
            }),
          ),
          if (validation.warningMessage != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: AppIconSize.control, color: colors.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          validation.warningMessage!,
                          key: const Key('provider_endpoint_warning'),
                          style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                        ),
                      ),
                    ],
                  ),
                  if (_type.isLocalServer && !validation.isLoopback) ...[
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () => setState(() => _allowNonLoopback = !_allowNonLoopback),
                      child: Row(
                        children: [
                          ShadCheckbox(
                            key: const Key('provider_allow_non_loopback_checkbox'),
                            value: _allowNonLoopback,
                            onChanged: (v) => setState(() => _allowNonLoopback = v),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Allow connecting to this non-loopback network server',
                              style: textTheme.bodySmall!.copyWith(color: colors.foreground),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            _type.requiresApiKey ? 'API key (stored in $keyringBackend)' : 'API key (optional · stored in $keyringBackend)',
            style: AppDialog.fieldLabelStyle(colors),
          ),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('provider_api_key_input'),
            controller: _apiKeyController,
            obscureText: _obscureKey,
            placeholder: Text(hasExistingKey ? 'Saved in OS keyring — enter new key to replace' : 'Paste API key'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasExistingKey)
                  IconButton(
                    tooltip: 'Clear saved key',
                    onPressed: () => setState(() => _clearStoredKey = true),
                    icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                  ),
                IconButton(
                  tooltip: _obscureKey ? 'Show API key' : 'Hide API key',
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                  icon: Icon(
                    _obscureKey ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                    size: AppIconSize.control,
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('Model identifier', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('provider_model_input'),
            controller: _modelController,
            placeholder: Text(_type.defaultModelId),
            onChanged: (_) => setState(() {}),
          ),
          if (_discoveredModels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final model in _discoveredModels.take(12))
                  Material(
                    color: _modelController.text.trim() == model.id ? colors.primary : colors.secondary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('discovered_model_${model.id}'),
                      onTap: () => setState(() => _modelController.text = model.id),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
                        child: Text(
                          model.label,
                          style: textTheme.labelMedium!.copyWith(
                            color: _modelController.text.trim() == model.id ? colors.primaryForeground : colors.foreground,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Text('Model reasoning type', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          Row(
            children: [
              for (final profile in ModelReasoningProfile.values) ...[
                if (profile != ModelReasoningProfile.auto) const SizedBox(width: 8),
                Expanded(
                  child: Material(
                    color: _reasoningProfile == profile ? colors.primary : colors.secondary,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('provider_reasoning_${profile.name}'),
                      onTap: () => setState(() => _reasoningProfile = profile),
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: Center(
                          child: Text(
                            profile.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium!.copyWith(
                              color: _reasoningProfile == profile ? colors.primaryForeground : colors.foreground,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _reasoningProfile == ModelReasoningProfile.auto
                ? (reasoningInfo.isUnknown
                      ? 'Could not auto-detect whether "${_modelController.text.trim().isEmpty ? _type.defaultModelId : _modelController.text.trim()}" is reasoning or non-reasoning. Select Non-reasoning or Reasoning above.'
                      : 'Auto-detected as ${reasoningInfo.effectiveLabel} (${reasoningInfo.reason}).')
                : (_reasoningProfile == ModelReasoningProfile.nonReasoning
                      ? 'Uses the structured, step-ordered non-reasoning system prompt.'
                      : 'Uses the standard reasoning system prompt.'),
            key: const Key('provider_reasoning_helper'),
            style: textTheme.bodySmall!.copyWith(
              color: (_reasoningProfile == ModelReasoningProfile.auto && reasoningInfo.isUnknown) ? colors.warning : colors.mutedForeground,
            ),
          ),
          if (_lastTestResult != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                StatusPill(
                  key: const Key('provider_test_result_pill'),
                  label: _lastTestResult!.isConnected ? 'Connected' : 'Failed',
                  icon: _lastTestResult!.isConnected ? Icons.check_circle_rounded : Icons.error_rounded,
                  tone: _lastTestResult!.isNonLoopbackWarning
                      ? StatusPillTone.warning
                      : (_lastTestResult!.isConnected ? StatusPillTone.success : StatusPillTone.destructive),
                  filled: true,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _lastTestResult!.message,
                    style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFeatures: const [FontFeature.tabularFigures()]),
                  ),
                ),
              ],
            ),
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsetsDirectional.all(12),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: AppIconSize.control, color: colors.destructive),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _errorText!,
                      key: const Key('provider_error_text'),
                      style: textTheme.bodySmall!.copyWith(color: colors.destructive),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  _type.isExternal ? 'Enable provider (requires privacy consent)' : 'Enable provider',
                  style: textTheme.bodyMedium!.copyWith(color: colors.foreground),
                ),
              ),
              ShadSwitch(key: const Key('provider_enabled_switch'), value: _enabled, onChanged: (v) => setState(() => _enabled = v)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text('Set as default chat provider', style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
              ),
              ShadCheckbox(
                key: const Key('provider_default_checkbox'),
                value: _isDefault,
                onChanged: (v) => setState(() => _isDefault = v),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: ShadButton.ghost(
              key: const Key('provider_advanced_toggle'),
              size: ShadButtonSize.sm,
              leading: Icon(_showAdvanced ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: AppIconSize.control),
              onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
              child: const Text('Advanced parameters'),
            ),
          ),
          if (_showAdvanced) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Timeout (s)', style: AppDialog.fieldLabelStyle(colors)),
                      const SizedBox(height: 4),
                      ShadInput(
                        key: const Key('provider_timeout_input'),
                        controller: _timeoutController,
                        keyboardType: TextInputType.number,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Max output tokens', style: AppDialog.fieldLabelStyle(colors)),
                      const SizedBox(height: 4),
                      ShadInput(
                        key: const Key('provider_max_tokens_input'),
                        controller: _maxTokensController,
                        keyboardType: TextInputType.number,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Context length (tokens)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            ShadInput(
              key: const Key('provider_context_length_input'),
              controller: _contextLengthController,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text('Token streaming (SSE / NDJSON)', style: textTheme.bodyMedium!.copyWith(color: colors.foreground)),
                ),
                ShadSwitch(
                  key: const Key('provider_streaming_switch'),
                  value: _streamingEnabled,
                  onChanged: (v) => setState(() => _streamingEnabled = v),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Custom HTTP headers (one `Name: Value` per line)', style: AppDialog.fieldLabelStyle(colors)),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.lg)),
              child: TextField(
                key: const Key('provider_custom_headers_input'),
                controller: _customHeadersController,
                minLines: 2,
                maxLines: 4,
                style: textTheme.bodySmall!.copyWith(fontFamily: 'monospace', color: colors.foreground),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'X-Title: FolioAgent',
                  hintStyle: textTheme.bodySmall!.copyWith(fontFamily: 'monospace', color: colors.mutedForeground),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
