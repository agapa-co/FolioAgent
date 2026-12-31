import 'package:json_annotation/json_annotation.dart';

part 'paginated_items.g.dart';

/// Offset-paginated envelope for list endpoints.
/// `moderation/users`.
///
/// [pageIndex] is **0-based**, unlike the old `PagedResult.currentPage`, which
/// started at 1 — porting a page number across without adjusting it silently
/// skips the first page.
@JsonSerializable(createToJson: false, genericArgumentFactories: true)
class PaginatedItems<T> {
  final List<T> items;
  final int totalCount;
  final int pageIndex;
  final int pageSize;

  PaginatedItems({required this.items, required this.totalCount, required this.pageIndex, required this.pageSize});

  /// Whether another page exists after this one.
  bool get hasMore => pageIndex * pageSize + items.length < totalCount;

  factory PaginatedItems.fromJson(Map<String, dynamic> json, T Function(Object? json) fromJsonT) =>
      _$PaginatedItemsFromJson<T>(json, fromJsonT);
}
