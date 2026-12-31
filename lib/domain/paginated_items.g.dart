// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'paginated_items.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

PaginatedItems<T> _$PaginatedItemsFromJson<T>(Map<String, dynamic> json, T Function(Object? json) fromJsonT) => PaginatedItems<T>(
  items: (json['items'] as List<dynamic>).map(fromJsonT).toList(),
  totalCount: (json['totalCount'] as num).toInt(),
  pageIndex: (json['pageIndex'] as num).toInt(),
  pageSize: (json['pageSize'] as num).toInt(),
);
