/// Logical notification channels for FolioAgent.
enum NotificationChannelKind {
  indexing('folio_indexing', 'Document indexing', 'Progress and completion notices for background indexing'),
  embedding('folio_embedding', 'Semantic embeddings', 'Progress and completion notices for background passage embedding'),
  aiAssistant('folio_ai_assistant', 'AI Assistant', 'Completion notices when background AI responses finish'),
  downloads('folio_downloads', 'Model downloads', 'Progress and completion notices for local model downloads'),
  watcherWarnings('folio_watcher', 'Folder monitoring', 'Alerts when live folder watching needs attention');

  const NotificationChannelKind(this.channelId, this.displayName, this.description);

  final String channelId;
  final String displayName;
  final String description;
}

/// Current OS notification authorization state.
enum NotificationPermissionStatus { granted, denied, unsupported }

/// Structured local OS notification payload.
class AppNotification {
  final int id;
  final NotificationChannelKind channel;
  final String title;
  final String body;
  final int? progress;
  final int? maxProgress;
  final bool indeterminate;
  final bool ongoing;

  const AppNotification({
    required this.id,
    required this.channel,
    required this.title,
    required this.body,
    this.progress,
    this.maxProgress,
    this.indeterminate = false,
    this.ongoing = false,
  });
}

/// Platform contract #12: local OS notifications.
///
/// - **Android:** Native notification channels + ongoing progress notifications.
/// - **Windows:** Windows Toast notifications (WinRT XML toast).
/// - **Linux:** `libnotify` (`notify-send`) / D-Bus desktop notifications.
abstract interface class INotificationService {
  String get backendName;

  Future<NotificationPermissionStatus> checkPermission();

  Future<bool> requestPermission();

  Future<void> showNotification(AppNotification notification);

  Future<void> showProgress(AppNotification notification);

  Future<void> cancelNotification(int id);

  Future<void> cancelAll();

  Future<void> dispose();
}
