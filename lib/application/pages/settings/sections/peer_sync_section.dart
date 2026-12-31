import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/application/core/feedback/app_toast.dart';
import 'package:folio_agent/application/core/utils/formatters.dart';
import 'package:folio_agent/application/core/widgets/layout/settings_section.dart';
import 'package:folio_agent/application/core/widgets/overlays/app_dialog.dart';
import 'package:folio_agent/application/core/widgets/overlays/confirm_dialog.dart';
import 'package:folio_agent/application/core/widgets/status/status_pill.dart';
import 'package:folio_agent/application/pages/settings/widgets/lan_qr_widgets.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/sync/sync.dart';
import 'package:folio_agent/providers/core/platform_providers.dart';
import 'package:folio_agent/providers/system/peer_sync_providers.dart';
import 'package:folio_agent/theme.dart';
import 'package:folio_agent/ui/ink_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Builds the Ink-styled `Zero-cloud peer sync (CRDT)` section inside
/// `Settings -> Sync & Power`.
Widget buildPeerSyncSettingsSection(BuildContext context, WidgetRef ref) {
  final colors = ShadTheme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final syncState = ref.watch(peerSyncControllerProvider);
  final rustHealth = ref.watch(rustEngineHealthProvider);
  final peersAsync = ref.watch(pairedSyncPeersProvider);
  final peers = peersAsync.asData?.value ?? const <SyncPeer>[];
  final server = syncState.serverStatus;
  final config = syncState.config;
  final aeadReady = server.isRunning ? server.nativeAeadActive : (rustHealth.isAvailable && rustHealth.pingOk);

  return SettingsSection(
    header: 'Zero-cloud peer sync (CRDT)',
    children: [
      Padding(
        key: const Key('settings_peer_sync_overview'),
        padding: const EdgeInsetsDirectional.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Direct LAN P2P & Shared Folder metadata sync', style: textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Syncs tags, collections, bookmarks, highlights, notes, saved searches, custom workflows, memories, and chats across your devices without any cloud account. Raw documents never leave your device.',
              style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                const StatusPill(label: 'Zero Cloud', icon: Icons.shield_rounded, tone: StatusPillTone.success),
                StatusPill(
                  key: const Key('settings_peer_sync_crypto_pill'),
                  label: aeadReady ? 'X25519 + ChaCha20-Poly1305' : 'HMAC Envelope Fallback',
                  icon: Icons.lock_rounded,
                  tone: aeadReady ? StatusPillTone.primary : StatusPillTone.warning,
                ),
                if (server.isRunning && server.boundPort != null)
                  StatusPill(
                    key: const Key('settings_peer_sync_listening_pill'),
                    label: 'Listening :${server.boundPort}',
                    icon: Icons.wifi_tethering_rounded,
                    tone: StatusPillTone.success,
                  ),
              ],
            ),
          ],
        ),
      ),
      SettingsTile(
        key: const Key('settings_lan_sync_listener_tile'),
        icon: Icons.wifi_tethering_rounded,
        title: 'Encrypted LAN P2P listener',
        subtitle: server.isRunning && server.boundPort != null
            ? 'Accepting encrypted peer sync on ${server.selectedHost ?? '127.0.0.1'}:${server.boundPort} (TCP)'
            : 'Off by default. Turn on to let another FolioAgent device on your local network pair and sync.',
        trailing: ShadSwitch(
          key: const Key('settings_lan_sync_switch'),
          semanticLabel: 'Encrypted LAN P2P listener',
          value: server.isRunning,
          enabled: !syncState.isBusy,
          onChanged: (value) => unawaited(_toggleLanServer(ref, value)),
        ),
        showChevron: false,
        onTap: syncState.isBusy ? null : () => unawaited(_toggleLanServer(ref, !server.isRunning)),
      ),
      if (server.isRunning && server.pairingUri != null)
        _LanPairingCard(
          key: const Key('settings_lan_pairing_card'),
          serverStatus: server,
          onSelectHost: (host) => ref.read(peerSyncControllerProvider.notifier).setSelectedLanHost(host),
          onSaveQrPng: (uri) => _savePairingQrPng(ref, uri),
        ),
      SettingsTile(
        key: const Key('settings_lan_pair_tile'),
        icon: Icons.qr_code_scanner_rounded,
        title: 'Pair & sync with a LAN device',
        subtitle: 'Scan a QR image/photo or paste a folio-sync://pair URI from another device on the same network',
        onTap: syncState.isBusy ? null : () => unawaited(_openPairLanDialog(context, ref)),
      ),
      if (peers.isNotEmpty)
        Padding(
          key: const Key('settings_paired_peers_list'),
          padding: const EdgeInsetsDirectional.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Paired devices (${peers.length})', style: textTheme.titleSmall),
              const SizedBox(height: 12),
              for (var i = 0; i < peers.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _PairedPeerRow(
                  key: Key('settings_paired_peer_${peers[i].peerId}'),
                  peer: peers[i],
                  savedEndpoint: config.peerEndpoints[peers[i].peerId],
                  isBusy: syncState.isBusy,
                  onSync: () => unawaited(_syncWithPeer(context, ref, peers[i], config.peerEndpoints[peers[i].peerId])),
                  onRemove: () => unawaited(_confirmRemovePeer(context, ref, peers[i])),
                ),
              ],
            ],
          ),
        ),
      SettingsTile(
        key: const Key('settings_shared_folder_sync_tile'),
        icon: Icons.folder_shared_rounded,
        title: 'Shared folder sync (.foliosync)',
        subtitle: config.sharedFolderPath != null
            ? config.sharedFolderPath!
            : 'Optional: sync via Syncthing, Nextcloud, iCloud Drive, or USB drive',
        trailing: config.sharedFolderPath != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ShadButton.secondary(
                    key: const Key('settings_shared_folder_sync_now_button'),
                    size: ShadButtonSize.sm,
                    enabled: !syncState.isBusy,
                    onPressed: () => unawaited(_runSharedFolderSync(ref)),
                    child: const Text('Sync now'),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: const Key('settings_shared_folder_clear_button'),
                    tooltip: 'Clear shared folder',
                    icon: Icon(Icons.close_rounded, size: AppIconSize.control, color: colors.mutedForeground),
                    onPressed: syncState.isBusy
                        ? null
                        : () => unawaited(ref.read(peerSyncControllerProvider.notifier).clearSharedSyncFolder()),
                  ),
                ],
              )
            : null,
        onTap: syncState.isBusy ? null : () => unawaited(_pickSharedFolder(ref)),
      ),
      SettingsTile(
        key: const Key('settings_sync_identity_tile'),
        icon: Icons.vpn_key_rounded,
        title: 'Device identity, port & group secret',
        subtitle: syncState.publicKeyFingerprint != null
            ? '${config.displayName} · Port ${config.effectiveLanPort == 0 ? 'auto' : config.effectiveLanPort} · Key ${syncState.publicKeyFingerprint}'
            : '${config.displayName} · Port ${config.effectiveLanPort == 0 ? 'auto' : config.effectiveLanPort} · Manage OS keyring secret',
        onTap: syncState.isBusy ? null : () => unawaited(_openIdentityAndSecretDialog(context, ref)),
      ),
      if (syncState.lastSummary != null || syncState.lastActivityLabel != null)
        Padding(
          key: const Key('settings_peer_sync_last_summary'),
          padding: const EdgeInsetsDirectional.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.check_circle_rounded, size: AppIconSize.control, color: colors.success),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (syncState.lastActivityLabel != null) Text(syncState.lastActivityLabel!, style: textTheme.bodyMedium),
                    if (syncState.lastSummary != null)
                      Text(
                        '+${syncState.lastSummary!.appliedOps} applied · '
                        '${syncState.lastSummary!.pushedOps} pushed · '
                        '${syncState.lastSummary!.pulledOps} pulled · '
                        '${formatTimestamp(syncState.lastSummary!.syncedAt)}',
                        style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

class _LanPairingCard extends StatefulWidget {
  const _LanPairingCard({super.key, required this.serverStatus, required this.onSelectHost, required this.onSaveQrPng});

  final LanSyncServerStatus serverStatus;
  final ValueChanged<String> onSelectHost;
  final Future<void> Function(String pairingUri) onSaveQrPng;

  @override
  State<_LanPairingCard> createState() => _LanPairingCardState();
}

class _LanPairingCardState extends State<_LanPairingCard> {
  bool _includeSecret = true;

  String get _activeUri =>
      (_includeSecret ? widget.serverStatus.pairingUriWithSecret : widget.serverStatus.pairingUri) ?? widget.serverStatus.pairingUri ?? '';

  String get _redactedPreview {
    final uri = Uri.tryParse(_activeUri);
    if (uri == null) return _activeUri;
    if (!uri.queryParameters.containsKey('secret')) return _activeUri;
    final masked = Map<String, String>.from(uri.queryParameters)..['secret'] = '••••••••';
    return uri.replace(queryParameters: masked).toString();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hosts = widget.serverStatus.lanAddresses;
    final selectedHost = widget.serverStatus.selectedHost;

    return Padding(
      padding: const EdgeInsetsDirectional.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link_rounded, size: AppIconSize.control, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(child: Text('LAN pairing link', style: textTheme.titleSmall)),
              if (widget.serverStatus.boundPort != null) StatusPill(label: 'TCP ${widget.serverStatus.boundPort}'),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Copy this link and paste it into "Pair & sync with a LAN device" on your other FolioAgent device while both are on the same network.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          if (hosts.length > 1 && selectedHost != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text('LAN interface', style: textTheme.labelLarge),
                const SizedBox(width: 12),
                Expanded(
                  child: ShadSelect<String>(
                    key: const Key('settings_lan_host_select'),
                    semanticLabel: 'LAN IPv4 interface address',
                    initialValue: selectedHost,
                    onChanged: (value) {
                      if (value != null) widget.onSelectHost(value);
                    },
                    selectedOptionBuilder: (_, val) => Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(val, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    options: [
                      for (final ip in hosts)
                        ShadOption(
                          value: ip,
                          child: Directionality(textDirection: TextDirection.ltr, child: Text(ip)),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Center(
            child: LanQrCodeView(key: const Key('settings_lan_qr_code'), data: _activeUri, size: 184),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsetsDirectional.all(12),
            decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: SelectableText(
                _redactedPreview,
                key: const Key('settings_lan_pairing_uri_preview'),
                style: textTheme.bodySmall!.copyWith(color: colors.foreground, fontFamily: 'monospace'),
                maxLines: 3,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Include Sync Group Secret in QR & link', style: textTheme.bodyMedium),
                    Text(
                      'Recommended when pairing a new device for the first time',
                      style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              ShadSwitch(
                key: const Key('settings_lan_include_secret_switch'),
                semanticLabel: 'Include Sync Group Secret in pairing link',
                value: _includeSecret,
                onChanged: (value) => setState(() => _includeSecret = value),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ShadButton(
                key: const Key('settings_lan_copy_uri_button'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.copy_rounded, size: AppIconSize.control),
                onPressed: _copyActiveUri,
                child: const Text('Copy pairing URI'),
              ),
              ShadButton.secondary(
                key: const Key('settings_lan_enlarge_qr_button'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.qr_code_2_rounded, size: AppIconSize.control),
                onPressed: () {
                  final endpoint = '${widget.serverStatus.selectedHost ?? '127.0.0.1'}:${widget.serverStatus.boundPort ?? 0}';
                  unawaited(
                    showLanQrFullScreenDialog(
                      context,
                      pairingUri: _activeUri,
                      endpointLabel: endpoint,
                      includesSecret: _includeSecret,
                      onCopyUri: _copyActiveUri,
                      onSavePng: () => widget.onSaveQrPng(_activeUri),
                    ),
                  );
                },
                child: const Text('Enlarge QR'),
              ),
              ShadButton.secondary(
                key: const Key('settings_lan_save_qr_button'),
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.download_rounded, size: AppIconSize.control),
                onPressed: () => unawaited(widget.onSaveQrPng(_activeUri)),
                child: const Text('Save QR PNG'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _copyActiveUri() {
    unawaited(Clipboard.setData(ClipboardData(text: _activeUri)));
    showAppToast(
      _includeSecret
          ? 'Copied LAN pairing URI (includes Sync Group Secret — share only with your own device)'
          : 'Copied LAN pairing URI (without secret)',
      type: ToastificationType.success,
    );
  }
}

class _PairedPeerRow extends StatelessWidget {
  const _PairedPeerRow({
    super.key,
    required this.peer,
    required this.savedEndpoint,
    required this.isBusy,
    required this.onSync,
    required this.onRemove,
  });

  final SyncPeer peer;
  final String? savedEndpoint;
  final bool isBusy;
  final VoidCallback onSync;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final endpointLabel = savedEndpoint ?? 'No LAN address saved';
    final syncedLabel = 'Last synced: ${formatTimestamp(peer.lastSyncedAt)}';

    return Container(
      padding: const EdgeInsetsDirectional.all(12),
      decoration: BoxDecoration(color: colors.secondary, borderRadius: BorderRadius.circular(AppRadii.md)),
      child: Row(
        children: [
          Icon(Icons.devices_rounded, size: AppIconSize.standard, color: colors.foreground),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(peer.displayName, style: textTheme.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Text(
                  '$endpointLabel · $syncedLabel',
                  style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ShadButton.secondary(
            key: Key('settings_sync_peer_button_${peer.peerId}'),
            size: ShadButtonSize.sm,
            enabled: !isBusy,
            onPressed: onSync,
            child: const Text('Sync'),
          ),
          const SizedBox(width: 4),
          IconButton(
            key: Key('settings_remove_peer_button_${peer.peerId}'),
            tooltip: 'Remove paired device',
            icon: Icon(Icons.delete_outline_rounded, size: AppIconSize.control, color: colors.mutedForeground),
            onPressed: isBusy ? null : onRemove,
          ),
        ],
      ),
    );
  }
}

Future<void> _toggleLanServer(WidgetRef ref, bool enable) async {
  try {
    if (enable) {
      final status = await ref.read(peerSyncControllerProvider.notifier).startLanServer();
      showAppToast(
        'Encrypted LAN P2P listener started on ${status.selectedHost ?? '127.0.0.1'}:${status.boundPort}',
        type: ToastificationType.success,
      );
    } else {
      await ref.read(peerSyncControllerProvider.notifier).stopLanServer();
      showAppToast('Stopped LAN P2P listener', type: ToastificationType.info);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('LAN P2P error: $e', type: ToastificationType.error);
  }
}

Future<void> _savePairingQrPng(WidgetRef ref, String pairingUri) async {
  try {
    final saved = await ref.read(peerSyncControllerProvider.notifier).exportPairingQrPng(pairingUri: pairingUri);
    if (saved != null) {
      showAppToast('Saved pairing QR image to $saved', type: ToastificationType.success);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not save QR PNG: $e', type: ToastificationType.error);
  }
}

Future<void> _openPairLanDialog(BuildContext context, WidgetRef ref) async {
  final rawUri = await showDialog<String>(context: context, builder: (_) => const _PairLanPeerDialog());
  if (rawUri == null || rawUri.trim().isEmpty) return;
  try {
    final summary = await ref.read(peerSyncControllerProvider.notifier).pairAndSyncWithUri(rawUri);
    showAppToast(
      'Synced over encrypted LAN (+${summary.appliedOps} applied, ${summary.pushedOps} pushed, ${summary.pulledOps} pulled)',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not pair over LAN: $e', type: ToastificationType.error);
  }
}

Future<void> _syncWithPeer(BuildContext context, WidgetRef ref, SyncPeer peer, String? savedEndpoint) async {
  String? hostOverride;
  int? portOverride;
  if (PeerSyncController.parseEndpoint(savedEndpoint) == null) {
    final entered = await showDialog<({String host, int port})>(
      context: context,
      builder: (_) => _PeerEndpointDialog(peerName: peer.displayName),
    );
    if (entered == null) return;
    hostOverride = entered.host;
    portOverride = entered.port;
  }
  try {
    final summary = await ref
        .read(peerSyncControllerProvider.notifier)
        .syncWithSavedPeer(peer, hostOverride: hostOverride, portOverride: portOverride);
    showAppToast(
      'Synced with ${peer.displayName} (+${summary.appliedOps} applied, ${summary.pushedOps} pushed)',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not sync with ${peer.displayName}: $e', type: ToastificationType.error);
  }
}

Future<void> _confirmRemovePeer(BuildContext context, WidgetRef ref, SyncPeer peer) async {
  final confirmed = await showConfirmDialog(
    context,
    title: 'Remove paired device?',
    message: 'Remove "${peer.displayName}" from your trusted LAN sync peers? Your local documents and notes are untouched.',
    confirmLabel: 'Remove',
    destructive: true,
  );
  if (!confirmed) return;
  await ref.read(peerSyncControllerProvider.notifier).removePeer(peer.peerId);
  showAppToast('Removed "${peer.displayName}"', type: ToastificationType.info);
}

Future<void> _pickSharedFolder(WidgetRef ref) async {
  try {
    final path = await ref.read(peerSyncControllerProvider.notifier).pickSharedSyncFolder();
    if (path != null) {
      showAppToast('Selected shared sync folder: $path', type: ToastificationType.success);
    }
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Could not pick shared sync folder: $e', type: ToastificationType.error);
  }
}

Future<void> _runSharedFolderSync(WidgetRef ref) async {
  try {
    final summary = await ref.read(peerSyncControllerProvider.notifier).syncWithSharedFolder();
    showAppToast(
      'Shared folder synced (+${summary.appliedOps} applied, ${summary.pushedOps} pushed, ${summary.peersContacted} peer files)',
      type: ToastificationType.success,
    );
  } on UserFacingException catch (e) {
    showAppToast(e.message, type: ToastificationType.error);
  } catch (e) {
    showAppToast('Shared folder sync failed: $e', type: ToastificationType.error);
  }
}

Future<void> _openIdentityAndSecretDialog(BuildContext context, WidgetRef ref) async {
  await showDialog<void>(context: context, builder: (_) => const _SyncIdentityAndSecretDialog());
}

class _PairLanPeerDialog extends ConsumerStatefulWidget {
  const _PairLanPeerDialog();

  @override
  ConsumerState<_PairLanPeerDialog> createState() => _PairLanPeerDialogState();
}

class _PairLanPeerDialogState extends ConsumerState<_PairLanPeerDialog> {
  final TextEditingController _uriController = TextEditingController();
  bool _scanningQr = false;

  @override
  void dispose() {
    _uriController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty && mounted) {
      setState(() => _uriController.text = text);
    }
  }

  Future<void> _scanQrFromImage() async {
    setState(() => _scanningQr = true);
    try {
      final decodedUri = await ref.read(peerSyncControllerProvider.notifier).pickAndDecodeQrPairingUri();
      if (!mounted) return;
      setState(() => _scanningQr = false);
      if (decodedUri != null && decodedUri.isNotEmpty) {
        setState(() => _uriController.text = decodedUri);
        showAppToast('Decoded LAN pairing QR code — ready to pair & sync', type: ToastificationType.success);
      }
    } on UserFacingException catch (e) {
      if (mounted) setState(() => _scanningQr = false);
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      if (mounted) setState(() => _scanningQr = false);
      showAppToast('Could not scan QR image: $e', type: ToastificationType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      key: const Key('pair_lan_peer_dialog'),
      title: 'Pair & sync with a LAN device',
      maxWidth: 480,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('pair_lan_peer_submit_button'),
          enabled: !_scanningQr,
          onPressed: () => Navigator.of(context).pop(_uriController.text.trim()),
          child: const Text('Pair & Sync'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'On the other device, enable "Encrypted LAN P2P listener" in Settings -> Sync & Power, then scan its QR image/photo or paste the pairing URI below.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 16),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ShadInput(
              key: const Key('pair_lan_peer_uri_input'),
              controller: _uriController,
              autofocus: true,
              placeholder: const Text('folio-sync://pair?peerId=...&host=192.168.1.42&port=48421...'),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ShadButton.secondary(
                key: const Key('pair_lan_scan_qr_image_button'),
                size: ShadButtonSize.sm,
                enabled: !_scanningQr,
                leading: const Icon(Icons.qr_code_scanner_rounded, size: AppIconSize.control),
                onPressed: () => unawaited(_scanQrFromImage()),
                child: Text(_scanningQr ? 'Decoding QR...' : 'Scan QR image / photo'),
              ),
              ShadButton.secondary(
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.content_paste_rounded, size: AppIconSize.control),
                onPressed: () => unawaited(_pasteFromClipboard()),
                child: const Text('Paste from clipboard'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PeerEndpointDialog extends StatefulWidget {
  const _PeerEndpointDialog({required this.peerName});

  final String peerName;

  @override
  State<_PeerEndpointDialog> createState() => _PeerEndpointDialogState();
}

class _PeerEndpointDialogState extends State<_PeerEndpointDialog> {
  final TextEditingController _endpointController = TextEditingController();

  @override
  void dispose() {
    _endpointController.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = PeerSyncController.parseEndpoint(_endpointController.text);
    if (parsed == null) {
      showAppToast('Enter a valid LAN IP and port (e.g. 192.168.1.42:48421)', type: ToastificationType.warning);
      return;
    }
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return AppDialog(
      title: 'LAN address for ${widget.peerName}',
      maxWidth: 420,
      actions: [
        ShadButton.ghost(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(onPressed: _submit, child: const Text('Sync now')),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Enter the peer device\'s current LAN IPv4 address and TCP port:'),
          const SizedBox(height: 12),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ShadInput(controller: _endpointController, autofocus: true, placeholder: const Text('192.168.1.42:48421')),
          ),
        ],
      ),
    );
  }
}

class _SyncIdentityAndSecretDialog extends ConsumerStatefulWidget {
  const _SyncIdentityAndSecretDialog();

  @override
  ConsumerState<_SyncIdentityAndSecretDialog> createState() => _SyncIdentityAndSecretDialogState();
}

class _SyncIdentityAndSecretDialogState extends ConsumerState<_SyncIdentityAndSecretDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _portController;
  final TextEditingController _secretController = TextEditingController();
  bool _secretLoaded = false;
  bool _loadingSecret = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(peerSyncControllerProvider).config;
    _nameController = TextEditingController(text: cfg.displayName);
    _portController = TextEditingController(text: '${cfg.effectiveLanPort}');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _portController.dispose();
    _secretController.dispose();
    super.dispose();
  }

  Future<void> _loadSecret() async {
    setState(() => _loadingSecret = true);
    try {
      final secret = await ref.read(peerSyncControllerProvider.notifier).getOrCreateSharedSecret();
      if (!mounted) return;
      setState(() {
        _secretController.text = secret;
        _secretLoaded = true;
        _loadingSecret = false;
      });
    } on UserFacingException catch (e) {
      if (mounted) setState(() => _loadingSecret = false);
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      if (mounted) setState(() => _loadingSecret = false);
      showAppToast('Could not read Sync Group Secret from OS keyring: $e', type: ToastificationType.error);
    }
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final port = int.tryParse(_portController.text.trim());
    if (name.isEmpty) {
      showAppToast('Device name cannot be empty', type: ToastificationType.warning);
      return;
    }
    if (port == null || port < 0 || port > 65535) {
      showAppToast('Port must be between 0 (auto) and 65535', type: ToastificationType.warning);
      return;
    }
    setState(() => _saving = true);
    try {
      final notifier = ref.read(peerSyncControllerProvider.notifier);
      await notifier.setDisplayName(name);
      await notifier.setLanPort(port);
      if (_secretLoaded && _secretController.text.trim().isNotEmpty) {
        await notifier.setSharedSecret(_secretController.text.trim());
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast('Saved peer sync settings', type: ToastificationType.success);
    } on UserFacingException catch (e) {
      if (mounted) setState(() => _saving = false);
      showAppToast(e.message, type: ToastificationType.error);
    } catch (e) {
      if (mounted) setState(() => _saving = false);
      showAppToast('Could not save peer sync settings: $e', type: ToastificationType.error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return AppDialog(
      key: const Key('sync_identity_dialog'),
      title: 'Device identity & group secret',
      maxWidth: 480,
      actions: [
        ShadButton.ghost(onPressed: _saving ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        ShadButton(
          key: const Key('sync_identity_save_button'),
          enabled: !_saving,
          onPressed: () => unawaited(_save()),
          child: const Text('Save'),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Device name', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          ShadInput(
            key: const Key('sync_identity_name_input'),
            controller: _nameController,
            placeholder: const Text('e.g. Linux Workstation'),
          ),
          const SizedBox(height: 16),
          Text('Preferred LAN TCP port (0 = automatic)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 8),
          Directionality(
            textDirection: TextDirection.ltr,
            child: ShadInput(key: const Key('sync_identity_port_input'), controller: _portController, placeholder: const Text('48421')),
          ),
          const SizedBox(height: 16),
          Text('Sync Group Secret (stored in OS keyring)', style: AppDialog.fieldLabelStyle(colors)),
          const SizedBox(height: 4),
          Text(
            'Devices sharing a `.foliosync` folder or pairing without embedded secrets must share the same Sync Group Secret to verify CRDT signatures.',
            style: textTheme.bodySmall!.copyWith(color: colors.mutedForeground),
          ),
          const SizedBox(height: 8),
          if (!_secretLoaded)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ShadButton.secondary(
                key: const Key('sync_identity_reveal_secret_button'),
                size: ShadButtonSize.sm,
                enabled: !_loadingSecret,
                leading: const Icon(Icons.key_rounded, size: AppIconSize.control),
                onPressed: () => unawaited(_loadSecret()),
                child: Text(_loadingSecret ? 'Unlocking OS keyring...' : 'Reveal / edit Sync Group Secret'),
              ),
            )
          else ...[
            Directionality(
              textDirection: TextDirection.ltr,
              child: ShadInput(
                key: const Key('sync_identity_secret_input'),
                controller: _secretController,
                placeholder: const Text('At least 16 characters...'),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ShadButton.secondary(
                size: ShadButtonSize.sm,
                leading: const Icon(Icons.copy_rounded, size: AppIconSize.control),
                onPressed: () {
                  unawaited(Clipboard.setData(ClipboardData(text: _secretController.text.trim())));
                  showAppToast('Copied Sync Group Secret', type: ToastificationType.success);
                },
                child: const Text('Copy secret'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
