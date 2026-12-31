/// Persisted local search history entry.
class SearchHistoryEntry {
  final String id;
  final String query;
  final DateTime createdAt;

  const SearchHistoryEntry({required this.id, required this.query, required this.createdAt});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SearchHistoryEntry &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          query == other.query &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(id, query, createdAt);
}
