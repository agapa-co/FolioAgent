import 'package:folio_agent/domain/search/entities/search_mode.dart';
import 'package:folio_agent/domain/search/entities/search_query.dart';

/// User-pinned Saved Search storing a raw DSL query, filter state, and search mode.
class SavedSearch {
  final String id;
  final String name;
  final String rawQuery;
  final SearchFilter filter;
  final SearchMode mode;
  final DateTime createdAt;
  final DateTime updatedAt;

  const SavedSearch({
    required this.id,
    required this.name,
    required this.rawQuery,
    this.filter = const SearchFilter(),
    this.mode = SearchMode.hybrid,
    required this.createdAt,
    required this.updatedAt,
  });

  SavedSearch copyWith({String? name, String? rawQuery, SearchFilter? filter, SearchMode? mode, DateTime? updatedAt}) {
    return SavedSearch(
      id: id,
      name: name ?? this.name,
      rawQuery: rawQuery ?? this.rawQuery,
      filter: filter ?? this.filter,
      mode: mode ?? this.mode,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SavedSearch &&
          other.id == id &&
          other.name == name &&
          other.rawQuery == rawQuery &&
          other.mode == mode &&
          other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(id, name, rawQuery, mode, updatedAt);
}

/// Persistence contract for user-pinned [SavedSearch] entries.
abstract interface class ISavedSearchRepository {
  Stream<List<SavedSearch>> watchSavedSearches();

  Future<List<SavedSearch>> getSavedSearches();

  Future<SavedSearch> saveSearch({
    String? id,
    required String name,
    required String rawQuery,
    required SearchFilter filter,
    required SearchMode mode,
  });

  Future<void> deleteSavedSearch(String id);
}
