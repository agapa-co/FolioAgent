import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:folio_agent/domain/platform/shared_capture.dart';
import 'package:folio_agent/providers/core/database_providers.dart';
import 'package:folio_agent/providers/library/indexing_providers.dart';
import 'package:folio_agent/services/platform/common/share_capture_service.dart';

/// Singleton share-capture service bridging Android/iOS Share Sheets into FolioAgent.
final shareCaptureServiceProvider = Provider<ShareCaptureService>((ref) {
  final service = ShareCaptureService(
    folderRepository: ref.watch(folderRepositoryProvider),
    parserRegistry: ref.watch(parserRegistryProvider),
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

/// Holds the active incoming [SharedCapturePayload] awaiting user action in the
/// two-action Quick Capture sheet (`Quick Ask AI` vs `Save to Folio Inbox`).
class PendingSharedCaptureNotifier extends Notifier<SharedCapturePayload?> {
  StreamSubscription<SharedCapturePayload>? _subscription;

  @override
  SharedCapturePayload? build() {
    final service = ref.watch(shareCaptureServiceProvider);
    _subscription?.cancel();
    _subscription = service.incomingShares.listen((payload) {
      state = payload;
    });
    ref.onDispose(() {
      unawaited(_subscription?.cancel());
      _subscription = null;
    });
    unawaited(_checkInitialShare(service));
    return null;
  }

  Future<void> _checkInitialShare(ShareCaptureService service) async {
    final initial = await service.initializeAndConsumeInitial();
    if (initial != null && ref.mounted) {
      state = initial;
    }
  }

  void presentPayload(SharedCapturePayload payload) {
    state = payload;
  }

  void dismiss() {
    state = null;
  }
}

final pendingSharedCaptureProvider = NotifierProvider<PendingSharedCaptureNotifier, SharedCapturePayload?>(
  PendingSharedCaptureNotifier.new,
);
