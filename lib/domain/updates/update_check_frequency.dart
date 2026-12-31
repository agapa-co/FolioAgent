/// User-configurable periodic update check schedule.
enum UpdateCheckFrequency {
  daily(
    storageKey: 'daily',
    label: 'Daily',
    shortLabel: 'Checks daily',
    description: 'Check GitHub Releases automatically once every 24 hours',
    interval: Duration(days: 1),
  ),
  weekly(
    storageKey: 'weekly',
    label: 'Weekly',
    shortLabel: 'Checks weekly',
    description: 'Check GitHub Releases automatically once every 7 days',
    interval: Duration(days: 7),
  ),
  monthly(
    storageKey: 'monthly',
    label: 'Monthly',
    shortLabel: 'Checks monthly',
    description: 'Check GitHub Releases automatically once every 30 days',
    interval: Duration(days: 30),
  ),
  never(
    storageKey: 'never',
    label: 'Never (Manual)',
    shortLabel: 'Manual only',
    description: 'Never check automatically — only when you tap Check now',
    interval: null,
  );

  const UpdateCheckFrequency({
    required this.storageKey,
    required this.label,
    required this.shortLabel,
    required this.description,
    required this.interval,
  });

  final String storageKey;
  final String label;
  final String shortLabel;
  final String description;
  final Duration? interval;

  bool get isAutomatic => interval != null;

  /// Returns `true` when an automatic check should run given [lastCheckedAt]
  /// and [now]. Always returns `false` for [UpdateCheckFrequency.never].
  bool isDue({required DateTime? lastCheckedAt, required DateTime now}) {
    final period = interval;
    if (period == null) return false;
    if (lastCheckedAt == null) return true;
    final elapsed = now.toUtc().difference(lastCheckedAt.toUtc());
    return !elapsed.isNegative && elapsed >= period;
  }

  /// Computes the next scheduled automatic check timestamp, or `null` when
  /// [UpdateCheckFrequency.never] is selected or no prior check has run yet.
  DateTime? nextCheckAt(DateTime? lastCheckedAt) {
    final period = interval;
    if (period == null || lastCheckedAt == null) return null;
    return lastCheckedAt.toUtc().add(period);
  }

  static UpdateCheckFrequency fromStorageKey(String? raw, {UpdateCheckFrequency fallback = UpdateCheckFrequency.weekly}) {
    if (raw == null || raw.trim().isEmpty) return fallback;
    final normalized = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.storageKey == normalized) return value;
    }
    return fallback;
  }
}
