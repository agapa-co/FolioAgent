// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'folio_database.dart';

// ignore_for_file: type=lint
class $IndexedFoldersTable extends IndexedFolders with TableInfo<$IndexedFoldersTable, IndexedFolderRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $IndexedFoldersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta('displayName');
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _platformLocatorMeta = const VerificationMeta('platformLocator');
  @override
  late final GeneratedColumn<String> platformLocator = GeneratedColumn<String>(
    'platform_locator',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _locatorKindMeta = const VerificationMeta('locatorKind');
  @override
  late final GeneratedColumn<String> locatorKind = GeneratedColumn<String>(
    'locator_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta('enabled');
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("enabled" IN (0, 1))'),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastScannedAtMeta = const VerificationMeta('lastScannedAt');
  @override
  late final GeneratedColumn<DateTime> lastScannedAt = GeneratedColumn<DateTime>(
    'last_scanned_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [id, displayName, platformLocator, locatorKind, enabled, createdAt, lastScannedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'indexed_folders';
  @override
  VerificationContext validateIntegrity(Insertable<IndexedFolderRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(_displayNameMeta, displayName.isAcceptableOrUnknown(data['display_name']!, _displayNameMeta));
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('platform_locator')) {
      context.handle(_platformLocatorMeta, platformLocator.isAcceptableOrUnknown(data['platform_locator']!, _platformLocatorMeta));
    } else if (isInserting) {
      context.missing(_platformLocatorMeta);
    }
    if (data.containsKey('locator_kind')) {
      context.handle(_locatorKindMeta, locatorKind.isAcceptableOrUnknown(data['locator_kind']!, _locatorKindMeta));
    } else if (isInserting) {
      context.missing(_locatorKindMeta);
    }
    if (data.containsKey('enabled')) {
      context.handle(_enabledMeta, enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('last_scanned_at')) {
      context.handle(_lastScannedAtMeta, lastScannedAt.isAcceptableOrUnknown(data['last_scanned_at']!, _lastScannedAtMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  IndexedFolderRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return IndexedFolderRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      displayName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}display_name'])!,
      platformLocator: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}platform_locator'])!,
      locatorKind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}locator_kind'])!,
      enabled: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}enabled'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      lastScannedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}last_scanned_at']),
    );
  }

  @override
  $IndexedFoldersTable createAlias(String alias) {
    return $IndexedFoldersTable(attachedDatabase, alias);
  }
}

class IndexedFolderRow extends DataClass implements Insertable<IndexedFolderRow> {
  final String id;
  final String displayName;
  final String platformLocator;
  final String locatorKind;
  final bool enabled;
  final DateTime createdAt;
  final DateTime? lastScannedAt;
  const IndexedFolderRow({
    required this.id,
    required this.displayName,
    required this.platformLocator,
    required this.locatorKind,
    required this.enabled,
    required this.createdAt,
    this.lastScannedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['display_name'] = Variable<String>(displayName);
    map['platform_locator'] = Variable<String>(platformLocator);
    map['locator_kind'] = Variable<String>(locatorKind);
    map['enabled'] = Variable<bool>(enabled);
    map['created_at'] = Variable<DateTime>(createdAt);
    if (!nullToAbsent || lastScannedAt != null) {
      map['last_scanned_at'] = Variable<DateTime>(lastScannedAt);
    }
    return map;
  }

  IndexedFoldersCompanion toCompanion(bool nullToAbsent) {
    return IndexedFoldersCompanion(
      id: Value(id),
      displayName: Value(displayName),
      platformLocator: Value(platformLocator),
      locatorKind: Value(locatorKind),
      enabled: Value(enabled),
      createdAt: Value(createdAt),
      lastScannedAt: lastScannedAt == null && nullToAbsent ? const Value.absent() : Value(lastScannedAt),
    );
  }

  factory IndexedFolderRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return IndexedFolderRow(
      id: serializer.fromJson<String>(json['id']),
      displayName: serializer.fromJson<String>(json['displayName']),
      platformLocator: serializer.fromJson<String>(json['platformLocator']),
      locatorKind: serializer.fromJson<String>(json['locatorKind']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      lastScannedAt: serializer.fromJson<DateTime?>(json['lastScannedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'displayName': serializer.toJson<String>(displayName),
      'platformLocator': serializer.toJson<String>(platformLocator),
      'locatorKind': serializer.toJson<String>(locatorKind),
      'enabled': serializer.toJson<bool>(enabled),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'lastScannedAt': serializer.toJson<DateTime?>(lastScannedAt),
    };
  }

  IndexedFolderRow copyWith({
    String? id,
    String? displayName,
    String? platformLocator,
    String? locatorKind,
    bool? enabled,
    DateTime? createdAt,
    Value<DateTime?> lastScannedAt = const Value.absent(),
  }) => IndexedFolderRow(
    id: id ?? this.id,
    displayName: displayName ?? this.displayName,
    platformLocator: platformLocator ?? this.platformLocator,
    locatorKind: locatorKind ?? this.locatorKind,
    enabled: enabled ?? this.enabled,
    createdAt: createdAt ?? this.createdAt,
    lastScannedAt: lastScannedAt.present ? lastScannedAt.value : this.lastScannedAt,
  );
  IndexedFolderRow copyWithCompanion(IndexedFoldersCompanion data) {
    return IndexedFolderRow(
      id: data.id.present ? data.id.value : this.id,
      displayName: data.displayName.present ? data.displayName.value : this.displayName,
      platformLocator: data.platformLocator.present ? data.platformLocator.value : this.platformLocator,
      locatorKind: data.locatorKind.present ? data.locatorKind.value : this.locatorKind,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      lastScannedAt: data.lastScannedAt.present ? data.lastScannedAt.value : this.lastScannedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('IndexedFolderRow(')
          ..write('id: $id, ')
          ..write('displayName: $displayName, ')
          ..write('platformLocator: $platformLocator, ')
          ..write('locatorKind: $locatorKind, ')
          ..write('enabled: $enabled, ')
          ..write('createdAt: $createdAt, ')
          ..write('lastScannedAt: $lastScannedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, displayName, platformLocator, locatorKind, enabled, createdAt, lastScannedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IndexedFolderRow &&
          other.id == this.id &&
          other.displayName == this.displayName &&
          other.platformLocator == this.platformLocator &&
          other.locatorKind == this.locatorKind &&
          other.enabled == this.enabled &&
          other.createdAt == this.createdAt &&
          other.lastScannedAt == this.lastScannedAt);
}

class IndexedFoldersCompanion extends UpdateCompanion<IndexedFolderRow> {
  final Value<String> id;
  final Value<String> displayName;
  final Value<String> platformLocator;
  final Value<String> locatorKind;
  final Value<bool> enabled;
  final Value<DateTime> createdAt;
  final Value<DateTime?> lastScannedAt;
  final Value<int> rowid;
  const IndexedFoldersCompanion({
    this.id = const Value.absent(),
    this.displayName = const Value.absent(),
    this.platformLocator = const Value.absent(),
    this.locatorKind = const Value.absent(),
    this.enabled = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.lastScannedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  IndexedFoldersCompanion.insert({
    required String id,
    required String displayName,
    required String platformLocator,
    required String locatorKind,
    this.enabled = const Value.absent(),
    required DateTime createdAt,
    this.lastScannedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       displayName = Value(displayName),
       platformLocator = Value(platformLocator),
       locatorKind = Value(locatorKind),
       createdAt = Value(createdAt);
  static Insertable<IndexedFolderRow> custom({
    Expression<String>? id,
    Expression<String>? displayName,
    Expression<String>? platformLocator,
    Expression<String>? locatorKind,
    Expression<bool>? enabled,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? lastScannedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (displayName != null) 'display_name': displayName,
      if (platformLocator != null) 'platform_locator': platformLocator,
      if (locatorKind != null) 'locator_kind': locatorKind,
      if (enabled != null) 'enabled': enabled,
      if (createdAt != null) 'created_at': createdAt,
      if (lastScannedAt != null) 'last_scanned_at': lastScannedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  IndexedFoldersCompanion copyWith({
    Value<String>? id,
    Value<String>? displayName,
    Value<String>? platformLocator,
    Value<String>? locatorKind,
    Value<bool>? enabled,
    Value<DateTime>? createdAt,
    Value<DateTime?>? lastScannedAt,
    Value<int>? rowid,
  }) {
    return IndexedFoldersCompanion(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      platformLocator: platformLocator ?? this.platformLocator,
      locatorKind: locatorKind ?? this.locatorKind,
      enabled: enabled ?? this.enabled,
      createdAt: createdAt ?? this.createdAt,
      lastScannedAt: lastScannedAt ?? this.lastScannedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (platformLocator.present) {
      map['platform_locator'] = Variable<String>(platformLocator.value);
    }
    if (locatorKind.present) {
      map['locator_kind'] = Variable<String>(locatorKind.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (lastScannedAt.present) {
      map['last_scanned_at'] = Variable<DateTime>(lastScannedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('IndexedFoldersCompanion(')
          ..write('id: $id, ')
          ..write('displayName: $displayName, ')
          ..write('platformLocator: $platformLocator, ')
          ..write('locatorKind: $locatorKind, ')
          ..write('enabled: $enabled, ')
          ..write('createdAt: $createdAt, ')
          ..write('lastScannedAt: $lastScannedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FolderExclusionsTable extends FolderExclusions with TableInfo<$FolderExclusionsTable, FolderExclusionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FolderExclusionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderIdMeta = const VerificationMeta('folderId');
  @override
  late final GeneratedColumn<String> folderId = GeneratedColumn<String>(
    'folder_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_folders (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _patternMeta = const VerificationMeta('pattern');
  @override
  late final GeneratedColumn<String> pattern = GeneratedColumn<String>(
    'pattern',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _isDirectoryMeta = const VerificationMeta('isDirectory');
  @override
  late final GeneratedColumn<bool> isDirectory = GeneratedColumn<bool>(
    'is_directory',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_directory" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, folderId, pattern, isDirectory, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'folder_exclusions';
  @override
  VerificationContext validateIntegrity(Insertable<FolderExclusionRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('folder_id')) {
      context.handle(_folderIdMeta, folderId.isAcceptableOrUnknown(data['folder_id']!, _folderIdMeta));
    } else if (isInserting) {
      context.missing(_folderIdMeta);
    }
    if (data.containsKey('pattern')) {
      context.handle(_patternMeta, pattern.isAcceptableOrUnknown(data['pattern']!, _patternMeta));
    } else if (isInserting) {
      context.missing(_patternMeta);
    }
    if (data.containsKey('is_directory')) {
      context.handle(_isDirectoryMeta, isDirectory.isAcceptableOrUnknown(data['is_directory']!, _isDirectoryMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  FolderExclusionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FolderExclusionRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      folderId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}folder_id'])!,
      pattern: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}pattern'])!,
      isDirectory: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_directory'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $FolderExclusionsTable createAlias(String alias) {
    return $FolderExclusionsTable(attachedDatabase, alias);
  }
}

class FolderExclusionRow extends DataClass implements Insertable<FolderExclusionRow> {
  final String id;
  final String folderId;
  final String pattern;
  final bool isDirectory;
  final DateTime createdAt;
  const FolderExclusionRow({
    required this.id,
    required this.folderId,
    required this.pattern,
    required this.isDirectory,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['folder_id'] = Variable<String>(folderId);
    map['pattern'] = Variable<String>(pattern);
    map['is_directory'] = Variable<bool>(isDirectory);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  FolderExclusionsCompanion toCompanion(bool nullToAbsent) {
    return FolderExclusionsCompanion(
      id: Value(id),
      folderId: Value(folderId),
      pattern: Value(pattern),
      isDirectory: Value(isDirectory),
      createdAt: Value(createdAt),
    );
  }

  factory FolderExclusionRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FolderExclusionRow(
      id: serializer.fromJson<String>(json['id']),
      folderId: serializer.fromJson<String>(json['folderId']),
      pattern: serializer.fromJson<String>(json['pattern']),
      isDirectory: serializer.fromJson<bool>(json['isDirectory']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'folderId': serializer.toJson<String>(folderId),
      'pattern': serializer.toJson<String>(pattern),
      'isDirectory': serializer.toJson<bool>(isDirectory),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  FolderExclusionRow copyWith({String? id, String? folderId, String? pattern, bool? isDirectory, DateTime? createdAt}) =>
      FolderExclusionRow(
        id: id ?? this.id,
        folderId: folderId ?? this.folderId,
        pattern: pattern ?? this.pattern,
        isDirectory: isDirectory ?? this.isDirectory,
        createdAt: createdAt ?? this.createdAt,
      );
  FolderExclusionRow copyWithCompanion(FolderExclusionsCompanion data) {
    return FolderExclusionRow(
      id: data.id.present ? data.id.value : this.id,
      folderId: data.folderId.present ? data.folderId.value : this.folderId,
      pattern: data.pattern.present ? data.pattern.value : this.pattern,
      isDirectory: data.isDirectory.present ? data.isDirectory.value : this.isDirectory,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FolderExclusionRow(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('pattern: $pattern, ')
          ..write('isDirectory: $isDirectory, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, folderId, pattern, isDirectory, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FolderExclusionRow &&
          other.id == this.id &&
          other.folderId == this.folderId &&
          other.pattern == this.pattern &&
          other.isDirectory == this.isDirectory &&
          other.createdAt == this.createdAt);
}

class FolderExclusionsCompanion extends UpdateCompanion<FolderExclusionRow> {
  final Value<String> id;
  final Value<String> folderId;
  final Value<String> pattern;
  final Value<bool> isDirectory;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const FolderExclusionsCompanion({
    this.id = const Value.absent(),
    this.folderId = const Value.absent(),
    this.pattern = const Value.absent(),
    this.isDirectory = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FolderExclusionsCompanion.insert({
    required String id,
    required String folderId,
    required String pattern,
    this.isDirectory = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       folderId = Value(folderId),
       pattern = Value(pattern),
       createdAt = Value(createdAt);
  static Insertable<FolderExclusionRow> custom({
    Expression<String>? id,
    Expression<String>? folderId,
    Expression<String>? pattern,
    Expression<bool>? isDirectory,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (folderId != null) 'folder_id': folderId,
      if (pattern != null) 'pattern': pattern,
      if (isDirectory != null) 'is_directory': isDirectory,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FolderExclusionsCompanion copyWith({
    Value<String>? id,
    Value<String>? folderId,
    Value<String>? pattern,
    Value<bool>? isDirectory,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return FolderExclusionsCompanion(
      id: id ?? this.id,
      folderId: folderId ?? this.folderId,
      pattern: pattern ?? this.pattern,
      isDirectory: isDirectory ?? this.isDirectory,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (folderId.present) {
      map['folder_id'] = Variable<String>(folderId.value);
    }
    if (pattern.present) {
      map['pattern'] = Variable<String>(pattern.value);
    }
    if (isDirectory.present) {
      map['is_directory'] = Variable<bool>(isDirectory.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FolderExclusionsCompanion(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('pattern: $pattern, ')
          ..write('isDirectory: $isDirectory, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $IndexedDocumentsTable extends IndexedDocuments with TableInfo<$IndexedDocumentsTable, IndexedDocumentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $IndexedDocumentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderIdMeta = const VerificationMeta('folderId');
  @override
  late final GeneratedColumn<String> folderId = GeneratedColumn<String>(
    'folder_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_folders (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _documentLocatorMeta = const VerificationMeta('documentLocator');
  @override
  late final GeneratedColumn<String> documentLocator = GeneratedColumn<String>(
    'document_locator',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _locatorKindMeta = const VerificationMeta('locatorKind');
  @override
  late final GeneratedColumn<String> locatorKind = GeneratedColumn<String>(
    'locator_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rootTreeUriMeta = const VerificationMeta('rootTreeUri');
  @override
  late final GeneratedColumn<String> rootTreeUri = GeneratedColumn<String>(
    'root_tree_uri',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _relativePathMeta = const VerificationMeta('relativePath');
  @override
  late final GeneratedColumn<String> relativePath = GeneratedColumn<String>(
    'relative_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta('fileName');
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mimeTypeMeta = const VerificationMeta('mimeType');
  @override
  late final GeneratedColumn<String> mimeType = GeneratedColumn<String>(
    'mime_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileSizeMeta = const VerificationMeta('fileSize');
  @override
  late final GeneratedColumn<int> fileSize = GeneratedColumn<int>(
    'file_size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastModifiedMeta = const VerificationMeta('lastModified');
  @override
  late final GeneratedColumn<DateTime> lastModified = GeneratedColumn<DateTime>(
    'last_modified',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentHashMeta = const VerificationMeta('contentHash');
  @override
  late final GeneratedColumn<String> contentHash = GeneratedColumn<String>(
    'content_hash',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _extractionStatusMeta = const VerificationMeta('extractionStatus');
  @override
  late final GeneratedColumn<String> extractionStatus = GeneratedColumn<String>(
    'extraction_status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _lastIndexedAtMeta = const VerificationMeta('lastIndexedAt');
  @override
  late final GeneratedColumn<DateTime> lastIndexedAt = GeneratedColumn<DateTime>(
    'last_indexed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta('errorMessage');
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    folderId,
    documentLocator,
    locatorKind,
    rootTreeUri,
    relativePath,
    fileName,
    mimeType,
    fileSize,
    lastModified,
    contentHash,
    extractionStatus,
    lastIndexedAt,
    errorMessage,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'indexed_documents';
  @override
  VerificationContext validateIntegrity(Insertable<IndexedDocumentRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('folder_id')) {
      context.handle(_folderIdMeta, folderId.isAcceptableOrUnknown(data['folder_id']!, _folderIdMeta));
    } else if (isInserting) {
      context.missing(_folderIdMeta);
    }
    if (data.containsKey('document_locator')) {
      context.handle(_documentLocatorMeta, documentLocator.isAcceptableOrUnknown(data['document_locator']!, _documentLocatorMeta));
    } else if (isInserting) {
      context.missing(_documentLocatorMeta);
    }
    if (data.containsKey('locator_kind')) {
      context.handle(_locatorKindMeta, locatorKind.isAcceptableOrUnknown(data['locator_kind']!, _locatorKindMeta));
    } else if (isInserting) {
      context.missing(_locatorKindMeta);
    }
    if (data.containsKey('root_tree_uri')) {
      context.handle(_rootTreeUriMeta, rootTreeUri.isAcceptableOrUnknown(data['root_tree_uri']!, _rootTreeUriMeta));
    }
    if (data.containsKey('relative_path')) {
      context.handle(_relativePathMeta, relativePath.isAcceptableOrUnknown(data['relative_path']!, _relativePathMeta));
    } else if (isInserting) {
      context.missing(_relativePathMeta);
    }
    if (data.containsKey('file_name')) {
      context.handle(_fileNameMeta, fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta));
    } else if (isInserting) {
      context.missing(_fileNameMeta);
    }
    if (data.containsKey('mime_type')) {
      context.handle(_mimeTypeMeta, mimeType.isAcceptableOrUnknown(data['mime_type']!, _mimeTypeMeta));
    } else if (isInserting) {
      context.missing(_mimeTypeMeta);
    }
    if (data.containsKey('file_size')) {
      context.handle(_fileSizeMeta, fileSize.isAcceptableOrUnknown(data['file_size']!, _fileSizeMeta));
    } else if (isInserting) {
      context.missing(_fileSizeMeta);
    }
    if (data.containsKey('last_modified')) {
      context.handle(_lastModifiedMeta, lastModified.isAcceptableOrUnknown(data['last_modified']!, _lastModifiedMeta));
    } else if (isInserting) {
      context.missing(_lastModifiedMeta);
    }
    if (data.containsKey('content_hash')) {
      context.handle(_contentHashMeta, contentHash.isAcceptableOrUnknown(data['content_hash']!, _contentHashMeta));
    }
    if (data.containsKey('extraction_status')) {
      context.handle(_extractionStatusMeta, extractionStatus.isAcceptableOrUnknown(data['extraction_status']!, _extractionStatusMeta));
    }
    if (data.containsKey('last_indexed_at')) {
      context.handle(_lastIndexedAtMeta, lastIndexedAt.isAcceptableOrUnknown(data['last_indexed_at']!, _lastIndexedAtMeta));
    }
    if (data.containsKey('error_message')) {
      context.handle(_errorMessageMeta, errorMessage.isAcceptableOrUnknown(data['error_message']!, _errorMessageMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  IndexedDocumentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return IndexedDocumentRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      folderId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}folder_id'])!,
      documentLocator: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_locator'])!,
      locatorKind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}locator_kind'])!,
      rootTreeUri: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}root_tree_uri']),
      relativePath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}relative_path'])!,
      fileName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}file_name'])!,
      mimeType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}mime_type'])!,
      fileSize: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}file_size'])!,
      lastModified: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}last_modified'])!,
      contentHash: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}content_hash']),
      extractionStatus: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}extraction_status'])!,
      lastIndexedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}last_indexed_at']),
      errorMessage: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}error_message']),
    );
  }

  @override
  $IndexedDocumentsTable createAlias(String alias) {
    return $IndexedDocumentsTable(attachedDatabase, alias);
  }
}

class IndexedDocumentRow extends DataClass implements Insertable<IndexedDocumentRow> {
  final String id;
  final String folderId;
  final String documentLocator;
  final String locatorKind;
  final String? rootTreeUri;
  final String relativePath;
  final String fileName;
  final String mimeType;
  final int fileSize;
  final DateTime lastModified;
  final String? contentHash;
  final String extractionStatus;
  final DateTime? lastIndexedAt;
  final String? errorMessage;
  const IndexedDocumentRow({
    required this.id,
    required this.folderId,
    required this.documentLocator,
    required this.locatorKind,
    this.rootTreeUri,
    required this.relativePath,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.lastModified,
    this.contentHash,
    required this.extractionStatus,
    this.lastIndexedAt,
    this.errorMessage,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['folder_id'] = Variable<String>(folderId);
    map['document_locator'] = Variable<String>(documentLocator);
    map['locator_kind'] = Variable<String>(locatorKind);
    if (!nullToAbsent || rootTreeUri != null) {
      map['root_tree_uri'] = Variable<String>(rootTreeUri);
    }
    map['relative_path'] = Variable<String>(relativePath);
    map['file_name'] = Variable<String>(fileName);
    map['mime_type'] = Variable<String>(mimeType);
    map['file_size'] = Variable<int>(fileSize);
    map['last_modified'] = Variable<DateTime>(lastModified);
    if (!nullToAbsent || contentHash != null) {
      map['content_hash'] = Variable<String>(contentHash);
    }
    map['extraction_status'] = Variable<String>(extractionStatus);
    if (!nullToAbsent || lastIndexedAt != null) {
      map['last_indexed_at'] = Variable<DateTime>(lastIndexedAt);
    }
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    return map;
  }

  IndexedDocumentsCompanion toCompanion(bool nullToAbsent) {
    return IndexedDocumentsCompanion(
      id: Value(id),
      folderId: Value(folderId),
      documentLocator: Value(documentLocator),
      locatorKind: Value(locatorKind),
      rootTreeUri: rootTreeUri == null && nullToAbsent ? const Value.absent() : Value(rootTreeUri),
      relativePath: Value(relativePath),
      fileName: Value(fileName),
      mimeType: Value(mimeType),
      fileSize: Value(fileSize),
      lastModified: Value(lastModified),
      contentHash: contentHash == null && nullToAbsent ? const Value.absent() : Value(contentHash),
      extractionStatus: Value(extractionStatus),
      lastIndexedAt: lastIndexedAt == null && nullToAbsent ? const Value.absent() : Value(lastIndexedAt),
      errorMessage: errorMessage == null && nullToAbsent ? const Value.absent() : Value(errorMessage),
    );
  }

  factory IndexedDocumentRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return IndexedDocumentRow(
      id: serializer.fromJson<String>(json['id']),
      folderId: serializer.fromJson<String>(json['folderId']),
      documentLocator: serializer.fromJson<String>(json['documentLocator']),
      locatorKind: serializer.fromJson<String>(json['locatorKind']),
      rootTreeUri: serializer.fromJson<String?>(json['rootTreeUri']),
      relativePath: serializer.fromJson<String>(json['relativePath']),
      fileName: serializer.fromJson<String>(json['fileName']),
      mimeType: serializer.fromJson<String>(json['mimeType']),
      fileSize: serializer.fromJson<int>(json['fileSize']),
      lastModified: serializer.fromJson<DateTime>(json['lastModified']),
      contentHash: serializer.fromJson<String?>(json['contentHash']),
      extractionStatus: serializer.fromJson<String>(json['extractionStatus']),
      lastIndexedAt: serializer.fromJson<DateTime?>(json['lastIndexedAt']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'folderId': serializer.toJson<String>(folderId),
      'documentLocator': serializer.toJson<String>(documentLocator),
      'locatorKind': serializer.toJson<String>(locatorKind),
      'rootTreeUri': serializer.toJson<String?>(rootTreeUri),
      'relativePath': serializer.toJson<String>(relativePath),
      'fileName': serializer.toJson<String>(fileName),
      'mimeType': serializer.toJson<String>(mimeType),
      'fileSize': serializer.toJson<int>(fileSize),
      'lastModified': serializer.toJson<DateTime>(lastModified),
      'contentHash': serializer.toJson<String?>(contentHash),
      'extractionStatus': serializer.toJson<String>(extractionStatus),
      'lastIndexedAt': serializer.toJson<DateTime?>(lastIndexedAt),
      'errorMessage': serializer.toJson<String?>(errorMessage),
    };
  }

  IndexedDocumentRow copyWith({
    String? id,
    String? folderId,
    String? documentLocator,
    String? locatorKind,
    Value<String?> rootTreeUri = const Value.absent(),
    String? relativePath,
    String? fileName,
    String? mimeType,
    int? fileSize,
    DateTime? lastModified,
    Value<String?> contentHash = const Value.absent(),
    String? extractionStatus,
    Value<DateTime?> lastIndexedAt = const Value.absent(),
    Value<String?> errorMessage = const Value.absent(),
  }) => IndexedDocumentRow(
    id: id ?? this.id,
    folderId: folderId ?? this.folderId,
    documentLocator: documentLocator ?? this.documentLocator,
    locatorKind: locatorKind ?? this.locatorKind,
    rootTreeUri: rootTreeUri.present ? rootTreeUri.value : this.rootTreeUri,
    relativePath: relativePath ?? this.relativePath,
    fileName: fileName ?? this.fileName,
    mimeType: mimeType ?? this.mimeType,
    fileSize: fileSize ?? this.fileSize,
    lastModified: lastModified ?? this.lastModified,
    contentHash: contentHash.present ? contentHash.value : this.contentHash,
    extractionStatus: extractionStatus ?? this.extractionStatus,
    lastIndexedAt: lastIndexedAt.present ? lastIndexedAt.value : this.lastIndexedAt,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
  );
  IndexedDocumentRow copyWithCompanion(IndexedDocumentsCompanion data) {
    return IndexedDocumentRow(
      id: data.id.present ? data.id.value : this.id,
      folderId: data.folderId.present ? data.folderId.value : this.folderId,
      documentLocator: data.documentLocator.present ? data.documentLocator.value : this.documentLocator,
      locatorKind: data.locatorKind.present ? data.locatorKind.value : this.locatorKind,
      rootTreeUri: data.rootTreeUri.present ? data.rootTreeUri.value : this.rootTreeUri,
      relativePath: data.relativePath.present ? data.relativePath.value : this.relativePath,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
      mimeType: data.mimeType.present ? data.mimeType.value : this.mimeType,
      fileSize: data.fileSize.present ? data.fileSize.value : this.fileSize,
      lastModified: data.lastModified.present ? data.lastModified.value : this.lastModified,
      contentHash: data.contentHash.present ? data.contentHash.value : this.contentHash,
      extractionStatus: data.extractionStatus.present ? data.extractionStatus.value : this.extractionStatus,
      lastIndexedAt: data.lastIndexedAt.present ? data.lastIndexedAt.value : this.lastIndexedAt,
      errorMessage: data.errorMessage.present ? data.errorMessage.value : this.errorMessage,
    );
  }

  @override
  String toString() {
    return (StringBuffer('IndexedDocumentRow(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('documentLocator: $documentLocator, ')
          ..write('locatorKind: $locatorKind, ')
          ..write('rootTreeUri: $rootTreeUri, ')
          ..write('relativePath: $relativePath, ')
          ..write('fileName: $fileName, ')
          ..write('mimeType: $mimeType, ')
          ..write('fileSize: $fileSize, ')
          ..write('lastModified: $lastModified, ')
          ..write('contentHash: $contentHash, ')
          ..write('extractionStatus: $extractionStatus, ')
          ..write('lastIndexedAt: $lastIndexedAt, ')
          ..write('errorMessage: $errorMessage')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    folderId,
    documentLocator,
    locatorKind,
    rootTreeUri,
    relativePath,
    fileName,
    mimeType,
    fileSize,
    lastModified,
    contentHash,
    extractionStatus,
    lastIndexedAt,
    errorMessage,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IndexedDocumentRow &&
          other.id == this.id &&
          other.folderId == this.folderId &&
          other.documentLocator == this.documentLocator &&
          other.locatorKind == this.locatorKind &&
          other.rootTreeUri == this.rootTreeUri &&
          other.relativePath == this.relativePath &&
          other.fileName == this.fileName &&
          other.mimeType == this.mimeType &&
          other.fileSize == this.fileSize &&
          other.lastModified == this.lastModified &&
          other.contentHash == this.contentHash &&
          other.extractionStatus == this.extractionStatus &&
          other.lastIndexedAt == this.lastIndexedAt &&
          other.errorMessage == this.errorMessage);
}

class IndexedDocumentsCompanion extends UpdateCompanion<IndexedDocumentRow> {
  final Value<String> id;
  final Value<String> folderId;
  final Value<String> documentLocator;
  final Value<String> locatorKind;
  final Value<String?> rootTreeUri;
  final Value<String> relativePath;
  final Value<String> fileName;
  final Value<String> mimeType;
  final Value<int> fileSize;
  final Value<DateTime> lastModified;
  final Value<String?> contentHash;
  final Value<String> extractionStatus;
  final Value<DateTime?> lastIndexedAt;
  final Value<String?> errorMessage;
  final Value<int> rowid;
  const IndexedDocumentsCompanion({
    this.id = const Value.absent(),
    this.folderId = const Value.absent(),
    this.documentLocator = const Value.absent(),
    this.locatorKind = const Value.absent(),
    this.rootTreeUri = const Value.absent(),
    this.relativePath = const Value.absent(),
    this.fileName = const Value.absent(),
    this.mimeType = const Value.absent(),
    this.fileSize = const Value.absent(),
    this.lastModified = const Value.absent(),
    this.contentHash = const Value.absent(),
    this.extractionStatus = const Value.absent(),
    this.lastIndexedAt = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  IndexedDocumentsCompanion.insert({
    required String id,
    required String folderId,
    required String documentLocator,
    required String locatorKind,
    this.rootTreeUri = const Value.absent(),
    required String relativePath,
    required String fileName,
    required String mimeType,
    required int fileSize,
    required DateTime lastModified,
    this.contentHash = const Value.absent(),
    this.extractionStatus = const Value.absent(),
    this.lastIndexedAt = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       folderId = Value(folderId),
       documentLocator = Value(documentLocator),
       locatorKind = Value(locatorKind),
       relativePath = Value(relativePath),
       fileName = Value(fileName),
       mimeType = Value(mimeType),
       fileSize = Value(fileSize),
       lastModified = Value(lastModified);
  static Insertable<IndexedDocumentRow> custom({
    Expression<String>? id,
    Expression<String>? folderId,
    Expression<String>? documentLocator,
    Expression<String>? locatorKind,
    Expression<String>? rootTreeUri,
    Expression<String>? relativePath,
    Expression<String>? fileName,
    Expression<String>? mimeType,
    Expression<int>? fileSize,
    Expression<DateTime>? lastModified,
    Expression<String>? contentHash,
    Expression<String>? extractionStatus,
    Expression<DateTime>? lastIndexedAt,
    Expression<String>? errorMessage,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (folderId != null) 'folder_id': folderId,
      if (documentLocator != null) 'document_locator': documentLocator,
      if (locatorKind != null) 'locator_kind': locatorKind,
      if (rootTreeUri != null) 'root_tree_uri': rootTreeUri,
      if (relativePath != null) 'relative_path': relativePath,
      if (fileName != null) 'file_name': fileName,
      if (mimeType != null) 'mime_type': mimeType,
      if (fileSize != null) 'file_size': fileSize,
      if (lastModified != null) 'last_modified': lastModified,
      if (contentHash != null) 'content_hash': contentHash,
      if (extractionStatus != null) 'extraction_status': extractionStatus,
      if (lastIndexedAt != null) 'last_indexed_at': lastIndexedAt,
      if (errorMessage != null) 'error_message': errorMessage,
      if (rowid != null) 'rowid': rowid,
    });
  }

  IndexedDocumentsCompanion copyWith({
    Value<String>? id,
    Value<String>? folderId,
    Value<String>? documentLocator,
    Value<String>? locatorKind,
    Value<String?>? rootTreeUri,
    Value<String>? relativePath,
    Value<String>? fileName,
    Value<String>? mimeType,
    Value<int>? fileSize,
    Value<DateTime>? lastModified,
    Value<String?>? contentHash,
    Value<String>? extractionStatus,
    Value<DateTime?>? lastIndexedAt,
    Value<String?>? errorMessage,
    Value<int>? rowid,
  }) {
    return IndexedDocumentsCompanion(
      id: id ?? this.id,
      folderId: folderId ?? this.folderId,
      documentLocator: documentLocator ?? this.documentLocator,
      locatorKind: locatorKind ?? this.locatorKind,
      rootTreeUri: rootTreeUri ?? this.rootTreeUri,
      relativePath: relativePath ?? this.relativePath,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      fileSize: fileSize ?? this.fileSize,
      lastModified: lastModified ?? this.lastModified,
      contentHash: contentHash ?? this.contentHash,
      extractionStatus: extractionStatus ?? this.extractionStatus,
      lastIndexedAt: lastIndexedAt ?? this.lastIndexedAt,
      errorMessage: errorMessage ?? this.errorMessage,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (folderId.present) {
      map['folder_id'] = Variable<String>(folderId.value);
    }
    if (documentLocator.present) {
      map['document_locator'] = Variable<String>(documentLocator.value);
    }
    if (locatorKind.present) {
      map['locator_kind'] = Variable<String>(locatorKind.value);
    }
    if (rootTreeUri.present) {
      map['root_tree_uri'] = Variable<String>(rootTreeUri.value);
    }
    if (relativePath.present) {
      map['relative_path'] = Variable<String>(relativePath.value);
    }
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (mimeType.present) {
      map['mime_type'] = Variable<String>(mimeType.value);
    }
    if (fileSize.present) {
      map['file_size'] = Variable<int>(fileSize.value);
    }
    if (lastModified.present) {
      map['last_modified'] = Variable<DateTime>(lastModified.value);
    }
    if (contentHash.present) {
      map['content_hash'] = Variable<String>(contentHash.value);
    }
    if (extractionStatus.present) {
      map['extraction_status'] = Variable<String>(extractionStatus.value);
    }
    if (lastIndexedAt.present) {
      map['last_indexed_at'] = Variable<DateTime>(lastIndexedAt.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('IndexedDocumentsCompanion(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('documentLocator: $documentLocator, ')
          ..write('locatorKind: $locatorKind, ')
          ..write('rootTreeUri: $rootTreeUri, ')
          ..write('relativePath: $relativePath, ')
          ..write('fileName: $fileName, ')
          ..write('mimeType: $mimeType, ')
          ..write('fileSize: $fileSize, ')
          ..write('lastModified: $lastModified, ')
          ..write('contentHash: $contentHash, ')
          ..write('extractionStatus: $extractionStatus, ')
          ..write('lastIndexedAt: $lastIndexedAt, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentChunksTable extends DocumentChunks with TableInfo<$DocumentChunksTable, DocumentChunkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentChunksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _chunkIndexMeta = const VerificationMeta('chunkIndex');
  @override
  late final GeneratedColumn<int> chunkIndex = GeneratedColumn<int>(
    'chunk_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _extractedTextMeta = const VerificationMeta('extractedText');
  @override
  late final GeneratedColumn<String> extractedText = GeneratedColumn<String>(
    'extracted_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pageNumberMeta = const VerificationMeta('pageNumber');
  @override
  late final GeneratedColumn<int> pageNumber = GeneratedColumn<int>(
    'page_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _headingMeta = const VerificationMeta('heading');
  @override
  late final GeneratedColumn<String> heading = GeneratedColumn<String>(
    'heading',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _startOffsetMeta = const VerificationMeta('startOffset');
  @override
  late final GeneratedColumn<int> startOffset = GeneratedColumn<int>(
    'start_offset',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _endOffsetMeta = const VerificationMeta('endOffset');
  @override
  late final GeneratedColumn<int> endOffset = GeneratedColumn<int>(
    'end_offset',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _locationMetadataMeta = const VerificationMeta('locationMetadata');
  @override
  late final GeneratedColumn<String> locationMetadata = GeneratedColumn<String>(
    'location_metadata',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    documentId,
    chunkIndex,
    extractedText,
    pageNumber,
    heading,
    startOffset,
    endOffset,
    locationMetadata,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_chunks';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentChunkRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('chunk_index')) {
      context.handle(_chunkIndexMeta, chunkIndex.isAcceptableOrUnknown(data['chunk_index']!, _chunkIndexMeta));
    } else if (isInserting) {
      context.missing(_chunkIndexMeta);
    }
    if (data.containsKey('extracted_text')) {
      context.handle(_extractedTextMeta, extractedText.isAcceptableOrUnknown(data['extracted_text']!, _extractedTextMeta));
    } else if (isInserting) {
      context.missing(_extractedTextMeta);
    }
    if (data.containsKey('page_number')) {
      context.handle(_pageNumberMeta, pageNumber.isAcceptableOrUnknown(data['page_number']!, _pageNumberMeta));
    }
    if (data.containsKey('heading')) {
      context.handle(_headingMeta, heading.isAcceptableOrUnknown(data['heading']!, _headingMeta));
    }
    if (data.containsKey('start_offset')) {
      context.handle(_startOffsetMeta, startOffset.isAcceptableOrUnknown(data['start_offset']!, _startOffsetMeta));
    }
    if (data.containsKey('end_offset')) {
      context.handle(_endOffsetMeta, endOffset.isAcceptableOrUnknown(data['end_offset']!, _endOffsetMeta));
    }
    if (data.containsKey('location_metadata')) {
      context.handle(_locationMetadataMeta, locationMetadata.isAcceptableOrUnknown(data['location_metadata']!, _locationMetadataMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DocumentChunkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentChunkRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      chunkIndex: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}chunk_index'])!,
      extractedText: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}extracted_text'])!,
      pageNumber: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}page_number']),
      heading: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}heading']),
      startOffset: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}start_offset']),
      endOffset: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}end_offset']),
      locationMetadata: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}location_metadata']),
    );
  }

  @override
  $DocumentChunksTable createAlias(String alias) {
    return $DocumentChunksTable(attachedDatabase, alias);
  }
}

class DocumentChunkRow extends DataClass implements Insertable<DocumentChunkRow> {
  final String id;
  final String documentId;
  final int chunkIndex;
  final String extractedText;
  final int? pageNumber;
  final String? heading;
  final int? startOffset;
  final int? endOffset;
  final String? locationMetadata;
  const DocumentChunkRow({
    required this.id,
    required this.documentId,
    required this.chunkIndex,
    required this.extractedText,
    this.pageNumber,
    this.heading,
    this.startOffset,
    this.endOffset,
    this.locationMetadata,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['document_id'] = Variable<String>(documentId);
    map['chunk_index'] = Variable<int>(chunkIndex);
    map['extracted_text'] = Variable<String>(extractedText);
    if (!nullToAbsent || pageNumber != null) {
      map['page_number'] = Variable<int>(pageNumber);
    }
    if (!nullToAbsent || heading != null) {
      map['heading'] = Variable<String>(heading);
    }
    if (!nullToAbsent || startOffset != null) {
      map['start_offset'] = Variable<int>(startOffset);
    }
    if (!nullToAbsent || endOffset != null) {
      map['end_offset'] = Variable<int>(endOffset);
    }
    if (!nullToAbsent || locationMetadata != null) {
      map['location_metadata'] = Variable<String>(locationMetadata);
    }
    return map;
  }

  DocumentChunksCompanion toCompanion(bool nullToAbsent) {
    return DocumentChunksCompanion(
      id: Value(id),
      documentId: Value(documentId),
      chunkIndex: Value(chunkIndex),
      extractedText: Value(extractedText),
      pageNumber: pageNumber == null && nullToAbsent ? const Value.absent() : Value(pageNumber),
      heading: heading == null && nullToAbsent ? const Value.absent() : Value(heading),
      startOffset: startOffset == null && nullToAbsent ? const Value.absent() : Value(startOffset),
      endOffset: endOffset == null && nullToAbsent ? const Value.absent() : Value(endOffset),
      locationMetadata: locationMetadata == null && nullToAbsent ? const Value.absent() : Value(locationMetadata),
    );
  }

  factory DocumentChunkRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentChunkRow(
      id: serializer.fromJson<String>(json['id']),
      documentId: serializer.fromJson<String>(json['documentId']),
      chunkIndex: serializer.fromJson<int>(json['chunkIndex']),
      extractedText: serializer.fromJson<String>(json['extractedText']),
      pageNumber: serializer.fromJson<int?>(json['pageNumber']),
      heading: serializer.fromJson<String?>(json['heading']),
      startOffset: serializer.fromJson<int?>(json['startOffset']),
      endOffset: serializer.fromJson<int?>(json['endOffset']),
      locationMetadata: serializer.fromJson<String?>(json['locationMetadata']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'documentId': serializer.toJson<String>(documentId),
      'chunkIndex': serializer.toJson<int>(chunkIndex),
      'extractedText': serializer.toJson<String>(extractedText),
      'pageNumber': serializer.toJson<int?>(pageNumber),
      'heading': serializer.toJson<String?>(heading),
      'startOffset': serializer.toJson<int?>(startOffset),
      'endOffset': serializer.toJson<int?>(endOffset),
      'locationMetadata': serializer.toJson<String?>(locationMetadata),
    };
  }

  DocumentChunkRow copyWith({
    String? id,
    String? documentId,
    int? chunkIndex,
    String? extractedText,
    Value<int?> pageNumber = const Value.absent(),
    Value<String?> heading = const Value.absent(),
    Value<int?> startOffset = const Value.absent(),
    Value<int?> endOffset = const Value.absent(),
    Value<String?> locationMetadata = const Value.absent(),
  }) => DocumentChunkRow(
    id: id ?? this.id,
    documentId: documentId ?? this.documentId,
    chunkIndex: chunkIndex ?? this.chunkIndex,
    extractedText: extractedText ?? this.extractedText,
    pageNumber: pageNumber.present ? pageNumber.value : this.pageNumber,
    heading: heading.present ? heading.value : this.heading,
    startOffset: startOffset.present ? startOffset.value : this.startOffset,
    endOffset: endOffset.present ? endOffset.value : this.endOffset,
    locationMetadata: locationMetadata.present ? locationMetadata.value : this.locationMetadata,
  );
  DocumentChunkRow copyWithCompanion(DocumentChunksCompanion data) {
    return DocumentChunkRow(
      id: data.id.present ? data.id.value : this.id,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      chunkIndex: data.chunkIndex.present ? data.chunkIndex.value : this.chunkIndex,
      extractedText: data.extractedText.present ? data.extractedText.value : this.extractedText,
      pageNumber: data.pageNumber.present ? data.pageNumber.value : this.pageNumber,
      heading: data.heading.present ? data.heading.value : this.heading,
      startOffset: data.startOffset.present ? data.startOffset.value : this.startOffset,
      endOffset: data.endOffset.present ? data.endOffset.value : this.endOffset,
      locationMetadata: data.locationMetadata.present ? data.locationMetadata.value : this.locationMetadata,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentChunkRow(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkIndex: $chunkIndex, ')
          ..write('extractedText: $extractedText, ')
          ..write('pageNumber: $pageNumber, ')
          ..write('heading: $heading, ')
          ..write('startOffset: $startOffset, ')
          ..write('endOffset: $endOffset, ')
          ..write('locationMetadata: $locationMetadata')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, documentId, chunkIndex, extractedText, pageNumber, heading, startOffset, endOffset, locationMetadata);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentChunkRow &&
          other.id == this.id &&
          other.documentId == this.documentId &&
          other.chunkIndex == this.chunkIndex &&
          other.extractedText == this.extractedText &&
          other.pageNumber == this.pageNumber &&
          other.heading == this.heading &&
          other.startOffset == this.startOffset &&
          other.endOffset == this.endOffset &&
          other.locationMetadata == this.locationMetadata);
}

class DocumentChunksCompanion extends UpdateCompanion<DocumentChunkRow> {
  final Value<String> id;
  final Value<String> documentId;
  final Value<int> chunkIndex;
  final Value<String> extractedText;
  final Value<int?> pageNumber;
  final Value<String?> heading;
  final Value<int?> startOffset;
  final Value<int?> endOffset;
  final Value<String?> locationMetadata;
  final Value<int> rowid;
  const DocumentChunksCompanion({
    this.id = const Value.absent(),
    this.documentId = const Value.absent(),
    this.chunkIndex = const Value.absent(),
    this.extractedText = const Value.absent(),
    this.pageNumber = const Value.absent(),
    this.heading = const Value.absent(),
    this.startOffset = const Value.absent(),
    this.endOffset = const Value.absent(),
    this.locationMetadata = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentChunksCompanion.insert({
    required String id,
    required String documentId,
    required int chunkIndex,
    required String extractedText,
    this.pageNumber = const Value.absent(),
    this.heading = const Value.absent(),
    this.startOffset = const Value.absent(),
    this.endOffset = const Value.absent(),
    this.locationMetadata = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       documentId = Value(documentId),
       chunkIndex = Value(chunkIndex),
       extractedText = Value(extractedText);
  static Insertable<DocumentChunkRow> custom({
    Expression<String>? id,
    Expression<String>? documentId,
    Expression<int>? chunkIndex,
    Expression<String>? extractedText,
    Expression<int>? pageNumber,
    Expression<String>? heading,
    Expression<int>? startOffset,
    Expression<int>? endOffset,
    Expression<String>? locationMetadata,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (documentId != null) 'document_id': documentId,
      if (chunkIndex != null) 'chunk_index': chunkIndex,
      if (extractedText != null) 'extracted_text': extractedText,
      if (pageNumber != null) 'page_number': pageNumber,
      if (heading != null) 'heading': heading,
      if (startOffset != null) 'start_offset': startOffset,
      if (endOffset != null) 'end_offset': endOffset,
      if (locationMetadata != null) 'location_metadata': locationMetadata,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentChunksCompanion copyWith({
    Value<String>? id,
    Value<String>? documentId,
    Value<int>? chunkIndex,
    Value<String>? extractedText,
    Value<int?>? pageNumber,
    Value<String?>? heading,
    Value<int?>? startOffset,
    Value<int?>? endOffset,
    Value<String?>? locationMetadata,
    Value<int>? rowid,
  }) {
    return DocumentChunksCompanion(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      extractedText: extractedText ?? this.extractedText,
      pageNumber: pageNumber ?? this.pageNumber,
      heading: heading ?? this.heading,
      startOffset: startOffset ?? this.startOffset,
      endOffset: endOffset ?? this.endOffset,
      locationMetadata: locationMetadata ?? this.locationMetadata,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (chunkIndex.present) {
      map['chunk_index'] = Variable<int>(chunkIndex.value);
    }
    if (extractedText.present) {
      map['extracted_text'] = Variable<String>(extractedText.value);
    }
    if (pageNumber.present) {
      map['page_number'] = Variable<int>(pageNumber.value);
    }
    if (heading.present) {
      map['heading'] = Variable<String>(heading.value);
    }
    if (startOffset.present) {
      map['start_offset'] = Variable<int>(startOffset.value);
    }
    if (endOffset.present) {
      map['end_offset'] = Variable<int>(endOffset.value);
    }
    if (locationMetadata.present) {
      map['location_metadata'] = Variable<String>(locationMetadata.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentChunksCompanion(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkIndex: $chunkIndex, ')
          ..write('extractedText: $extractedText, ')
          ..write('pageNumber: $pageNumber, ')
          ..write('heading: $heading, ')
          ..write('startOffset: $startOffset, ')
          ..write('endOffset: $endOffset, ')
          ..write('locationMetadata: $locationMetadata, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SearchHistoryEntriesTable extends SearchHistoryEntries with TableInfo<$SearchHistoryEntriesTable, SearchHistoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchHistoryEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _queryMeta = const VerificationMeta('query');
  @override
  late final GeneratedColumn<String> query = GeneratedColumn<String>(
    'query',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, query, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_history_entries';
  @override
  VerificationContext validateIntegrity(Insertable<SearchHistoryRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('query')) {
      context.handle(_queryMeta, query.isAcceptableOrUnknown(data['query']!, _queryMeta));
    } else if (isInserting) {
      context.missing(_queryMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SearchHistoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SearchHistoryRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      query: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}query'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $SearchHistoryEntriesTable createAlias(String alias) {
    return $SearchHistoryEntriesTable(attachedDatabase, alias);
  }
}

class SearchHistoryRow extends DataClass implements Insertable<SearchHistoryRow> {
  final String id;
  final String query;
  final DateTime createdAt;
  const SearchHistoryRow({required this.id, required this.query, required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['query'] = Variable<String>(query);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SearchHistoryEntriesCompanion toCompanion(bool nullToAbsent) {
    return SearchHistoryEntriesCompanion(id: Value(id), query: Value(query), createdAt: Value(createdAt));
  }

  factory SearchHistoryRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SearchHistoryRow(
      id: serializer.fromJson<String>(json['id']),
      query: serializer.fromJson<String>(json['query']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'query': serializer.toJson<String>(query),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SearchHistoryRow copyWith({String? id, String? query, DateTime? createdAt}) =>
      SearchHistoryRow(id: id ?? this.id, query: query ?? this.query, createdAt: createdAt ?? this.createdAt);
  SearchHistoryRow copyWithCompanion(SearchHistoryEntriesCompanion data) {
    return SearchHistoryRow(
      id: data.id.present ? data.id.value : this.id,
      query: data.query.present ? data.query.value : this.query,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchHistoryRow(')
          ..write('id: $id, ')
          ..write('query: $query, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, query, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SearchHistoryRow && other.id == this.id && other.query == this.query && other.createdAt == this.createdAt);
}

class SearchHistoryEntriesCompanion extends UpdateCompanion<SearchHistoryRow> {
  final Value<String> id;
  final Value<String> query;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const SearchHistoryEntriesCompanion({
    this.id = const Value.absent(),
    this.query = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SearchHistoryEntriesCompanion.insert({
    required String id,
    required String query,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       query = Value(query),
       createdAt = Value(createdAt);
  static Insertable<SearchHistoryRow> custom({
    Expression<String>? id,
    Expression<String>? query,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (query != null) 'query': query,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SearchHistoryEntriesCompanion copyWith({Value<String>? id, Value<String>? query, Value<DateTime>? createdAt, Value<int>? rowid}) {
    return SearchHistoryEntriesCompanion(
      id: id ?? this.id,
      query: query ?? this.query,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (query.present) {
      map['query'] = Variable<String>(query.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchHistoryEntriesCompanion(')
          ..write('id: $id, ')
          ..write('query: $query, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $IndexingJobsTable extends IndexingJobs with TableInfo<$IndexingJobsTable, IndexingJobRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $IndexingJobsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _folderIdMeta = const VerificationMeta('folderId');
  @override
  late final GeneratedColumn<String> folderId = GeneratedColumn<String>(
    'folder_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_folders (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _totalFilesMeta = const VerificationMeta('totalFiles');
  @override
  late final GeneratedColumn<int> totalFiles = GeneratedColumn<int>(
    'total_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _processedFilesMeta = const VerificationMeta('processedFiles');
  @override
  late final GeneratedColumn<int> processedFiles = GeneratedColumn<int>(
    'processed_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _failedFilesMeta = const VerificationMeta('failedFiles');
  @override
  late final GeneratedColumn<int> failedFiles = GeneratedColumn<int>(
    'failed_files',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _startedAtMeta = const VerificationMeta('startedAt');
  @override
  late final GeneratedColumn<DateTime> startedAt = GeneratedColumn<DateTime>(
    'started_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _completedAtMeta = const VerificationMeta('completedAt');
  @override
  late final GeneratedColumn<DateTime> completedAt = GeneratedColumn<DateTime>(
    'completed_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta('errorMessage');
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    folderId,
    status,
    totalFiles,
    processedFiles,
    failedFiles,
    startedAt,
    completedAt,
    errorMessage,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'indexing_jobs';
  @override
  VerificationContext validateIntegrity(Insertable<IndexingJobRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('folder_id')) {
      context.handle(_folderIdMeta, folderId.isAcceptableOrUnknown(data['folder_id']!, _folderIdMeta));
    } else if (isInserting) {
      context.missing(_folderIdMeta);
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('total_files')) {
      context.handle(_totalFilesMeta, totalFiles.isAcceptableOrUnknown(data['total_files']!, _totalFilesMeta));
    }
    if (data.containsKey('processed_files')) {
      context.handle(_processedFilesMeta, processedFiles.isAcceptableOrUnknown(data['processed_files']!, _processedFilesMeta));
    }
    if (data.containsKey('failed_files')) {
      context.handle(_failedFilesMeta, failedFiles.isAcceptableOrUnknown(data['failed_files']!, _failedFilesMeta));
    }
    if (data.containsKey('started_at')) {
      context.handle(_startedAtMeta, startedAt.isAcceptableOrUnknown(data['started_at']!, _startedAtMeta));
    } else if (isInserting) {
      context.missing(_startedAtMeta);
    }
    if (data.containsKey('completed_at')) {
      context.handle(_completedAtMeta, completedAt.isAcceptableOrUnknown(data['completed_at']!, _completedAtMeta));
    }
    if (data.containsKey('error_message')) {
      context.handle(_errorMessageMeta, errorMessage.isAcceptableOrUnknown(data['error_message']!, _errorMessageMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  IndexingJobRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return IndexingJobRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      folderId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}folder_id'])!,
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      totalFiles: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}total_files'])!,
      processedFiles: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}processed_files'])!,
      failedFiles: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}failed_files'])!,
      startedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}started_at'])!,
      completedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}completed_at']),
      errorMessage: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}error_message']),
    );
  }

  @override
  $IndexingJobsTable createAlias(String alias) {
    return $IndexingJobsTable(attachedDatabase, alias);
  }
}

class IndexingJobRow extends DataClass implements Insertable<IndexingJobRow> {
  final String id;
  final String folderId;
  final String status;
  final int totalFiles;
  final int processedFiles;
  final int failedFiles;
  final DateTime startedAt;
  final DateTime? completedAt;
  final String? errorMessage;
  const IndexingJobRow({
    required this.id,
    required this.folderId,
    required this.status,
    required this.totalFiles,
    required this.processedFiles,
    required this.failedFiles,
    required this.startedAt,
    this.completedAt,
    this.errorMessage,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['folder_id'] = Variable<String>(folderId);
    map['status'] = Variable<String>(status);
    map['total_files'] = Variable<int>(totalFiles);
    map['processed_files'] = Variable<int>(processedFiles);
    map['failed_files'] = Variable<int>(failedFiles);
    map['started_at'] = Variable<DateTime>(startedAt);
    if (!nullToAbsent || completedAt != null) {
      map['completed_at'] = Variable<DateTime>(completedAt);
    }
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    return map;
  }

  IndexingJobsCompanion toCompanion(bool nullToAbsent) {
    return IndexingJobsCompanion(
      id: Value(id),
      folderId: Value(folderId),
      status: Value(status),
      totalFiles: Value(totalFiles),
      processedFiles: Value(processedFiles),
      failedFiles: Value(failedFiles),
      startedAt: Value(startedAt),
      completedAt: completedAt == null && nullToAbsent ? const Value.absent() : Value(completedAt),
      errorMessage: errorMessage == null && nullToAbsent ? const Value.absent() : Value(errorMessage),
    );
  }

  factory IndexingJobRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return IndexingJobRow(
      id: serializer.fromJson<String>(json['id']),
      folderId: serializer.fromJson<String>(json['folderId']),
      status: serializer.fromJson<String>(json['status']),
      totalFiles: serializer.fromJson<int>(json['totalFiles']),
      processedFiles: serializer.fromJson<int>(json['processedFiles']),
      failedFiles: serializer.fromJson<int>(json['failedFiles']),
      startedAt: serializer.fromJson<DateTime>(json['startedAt']),
      completedAt: serializer.fromJson<DateTime?>(json['completedAt']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'folderId': serializer.toJson<String>(folderId),
      'status': serializer.toJson<String>(status),
      'totalFiles': serializer.toJson<int>(totalFiles),
      'processedFiles': serializer.toJson<int>(processedFiles),
      'failedFiles': serializer.toJson<int>(failedFiles),
      'startedAt': serializer.toJson<DateTime>(startedAt),
      'completedAt': serializer.toJson<DateTime?>(completedAt),
      'errorMessage': serializer.toJson<String?>(errorMessage),
    };
  }

  IndexingJobRow copyWith({
    String? id,
    String? folderId,
    String? status,
    int? totalFiles,
    int? processedFiles,
    int? failedFiles,
    DateTime? startedAt,
    Value<DateTime?> completedAt = const Value.absent(),
    Value<String?> errorMessage = const Value.absent(),
  }) => IndexingJobRow(
    id: id ?? this.id,
    folderId: folderId ?? this.folderId,
    status: status ?? this.status,
    totalFiles: totalFiles ?? this.totalFiles,
    processedFiles: processedFiles ?? this.processedFiles,
    failedFiles: failedFiles ?? this.failedFiles,
    startedAt: startedAt ?? this.startedAt,
    completedAt: completedAt.present ? completedAt.value : this.completedAt,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
  );
  IndexingJobRow copyWithCompanion(IndexingJobsCompanion data) {
    return IndexingJobRow(
      id: data.id.present ? data.id.value : this.id,
      folderId: data.folderId.present ? data.folderId.value : this.folderId,
      status: data.status.present ? data.status.value : this.status,
      totalFiles: data.totalFiles.present ? data.totalFiles.value : this.totalFiles,
      processedFiles: data.processedFiles.present ? data.processedFiles.value : this.processedFiles,
      failedFiles: data.failedFiles.present ? data.failedFiles.value : this.failedFiles,
      startedAt: data.startedAt.present ? data.startedAt.value : this.startedAt,
      completedAt: data.completedAt.present ? data.completedAt.value : this.completedAt,
      errorMessage: data.errorMessage.present ? data.errorMessage.value : this.errorMessage,
    );
  }

  @override
  String toString() {
    return (StringBuffer('IndexingJobRow(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('status: $status, ')
          ..write('totalFiles: $totalFiles, ')
          ..write('processedFiles: $processedFiles, ')
          ..write('failedFiles: $failedFiles, ')
          ..write('startedAt: $startedAt, ')
          ..write('completedAt: $completedAt, ')
          ..write('errorMessage: $errorMessage')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, folderId, status, totalFiles, processedFiles, failedFiles, startedAt, completedAt, errorMessage);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IndexingJobRow &&
          other.id == this.id &&
          other.folderId == this.folderId &&
          other.status == this.status &&
          other.totalFiles == this.totalFiles &&
          other.processedFiles == this.processedFiles &&
          other.failedFiles == this.failedFiles &&
          other.startedAt == this.startedAt &&
          other.completedAt == this.completedAt &&
          other.errorMessage == this.errorMessage);
}

class IndexingJobsCompanion extends UpdateCompanion<IndexingJobRow> {
  final Value<String> id;
  final Value<String> folderId;
  final Value<String> status;
  final Value<int> totalFiles;
  final Value<int> processedFiles;
  final Value<int> failedFiles;
  final Value<DateTime> startedAt;
  final Value<DateTime?> completedAt;
  final Value<String?> errorMessage;
  final Value<int> rowid;
  const IndexingJobsCompanion({
    this.id = const Value.absent(),
    this.folderId = const Value.absent(),
    this.status = const Value.absent(),
    this.totalFiles = const Value.absent(),
    this.processedFiles = const Value.absent(),
    this.failedFiles = const Value.absent(),
    this.startedAt = const Value.absent(),
    this.completedAt = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  IndexingJobsCompanion.insert({
    required String id,
    required String folderId,
    required String status,
    this.totalFiles = const Value.absent(),
    this.processedFiles = const Value.absent(),
    this.failedFiles = const Value.absent(),
    required DateTime startedAt,
    this.completedAt = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       folderId = Value(folderId),
       status = Value(status),
       startedAt = Value(startedAt);
  static Insertable<IndexingJobRow> custom({
    Expression<String>? id,
    Expression<String>? folderId,
    Expression<String>? status,
    Expression<int>? totalFiles,
    Expression<int>? processedFiles,
    Expression<int>? failedFiles,
    Expression<DateTime>? startedAt,
    Expression<DateTime>? completedAt,
    Expression<String>? errorMessage,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (folderId != null) 'folder_id': folderId,
      if (status != null) 'status': status,
      if (totalFiles != null) 'total_files': totalFiles,
      if (processedFiles != null) 'processed_files': processedFiles,
      if (failedFiles != null) 'failed_files': failedFiles,
      if (startedAt != null) 'started_at': startedAt,
      if (completedAt != null) 'completed_at': completedAt,
      if (errorMessage != null) 'error_message': errorMessage,
      if (rowid != null) 'rowid': rowid,
    });
  }

  IndexingJobsCompanion copyWith({
    Value<String>? id,
    Value<String>? folderId,
    Value<String>? status,
    Value<int>? totalFiles,
    Value<int>? processedFiles,
    Value<int>? failedFiles,
    Value<DateTime>? startedAt,
    Value<DateTime?>? completedAt,
    Value<String?>? errorMessage,
    Value<int>? rowid,
  }) {
    return IndexingJobsCompanion(
      id: id ?? this.id,
      folderId: folderId ?? this.folderId,
      status: status ?? this.status,
      totalFiles: totalFiles ?? this.totalFiles,
      processedFiles: processedFiles ?? this.processedFiles,
      failedFiles: failedFiles ?? this.failedFiles,
      startedAt: startedAt ?? this.startedAt,
      completedAt: completedAt ?? this.completedAt,
      errorMessage: errorMessage ?? this.errorMessage,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (folderId.present) {
      map['folder_id'] = Variable<String>(folderId.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (totalFiles.present) {
      map['total_files'] = Variable<int>(totalFiles.value);
    }
    if (processedFiles.present) {
      map['processed_files'] = Variable<int>(processedFiles.value);
    }
    if (failedFiles.present) {
      map['failed_files'] = Variable<int>(failedFiles.value);
    }
    if (startedAt.present) {
      map['started_at'] = Variable<DateTime>(startedAt.value);
    }
    if (completedAt.present) {
      map['completed_at'] = Variable<DateTime>(completedAt.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('IndexingJobsCompanion(')
          ..write('id: $id, ')
          ..write('folderId: $folderId, ')
          ..write('status: $status, ')
          ..write('totalFiles: $totalFiles, ')
          ..write('processedFiles: $processedFiles, ')
          ..write('failedFiles: $failedFiles, ')
          ..write('startedAt: $startedAt, ')
          ..write('completedAt: $completedAt, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentReadingStatesTable extends DocumentReadingStates with TableInfo<$DocumentReadingStatesTable, DocumentReadingStateRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentReadingStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _pageNumberMeta = const VerificationMeta('pageNumber');
  @override
  late final GeneratedColumn<int> pageNumber = GeneratedColumn<int>(
    'page_number',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _scrollOffsetMeta = const VerificationMeta('scrollOffset');
  @override
  late final GeneratedColumn<double> scrollOffset = GeneratedColumn<double>(
    'scroll_offset',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _paragraphIdMeta = const VerificationMeta('paragraphId');
  @override
  late final GeneratedColumn<String> paragraphId = GeneratedColumn<String>(
    'paragraph_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _zoomScaleMeta = const VerificationMeta('zoomScale');
  @override
  late final GeneratedColumn<double> zoomScale = GeneratedColumn<double>(
    'zoom_scale',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [documentId, pageNumber, scrollOffset, paragraphId, zoomScale, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_reading_states';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentReadingStateRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('page_number')) {
      context.handle(_pageNumberMeta, pageNumber.isAcceptableOrUnknown(data['page_number']!, _pageNumberMeta));
    }
    if (data.containsKey('scroll_offset')) {
      context.handle(_scrollOffsetMeta, scrollOffset.isAcceptableOrUnknown(data['scroll_offset']!, _scrollOffsetMeta));
    }
    if (data.containsKey('paragraph_id')) {
      context.handle(_paragraphIdMeta, paragraphId.isAcceptableOrUnknown(data['paragraph_id']!, _paragraphIdMeta));
    }
    if (data.containsKey('zoom_scale')) {
      context.handle(_zoomScaleMeta, zoomScale.isAcceptableOrUnknown(data['zoom_scale']!, _zoomScaleMeta));
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {documentId};
  @override
  DocumentReadingStateRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentReadingStateRow(
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      pageNumber: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}page_number']),
      scrollOffset: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}scroll_offset']),
      paragraphId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}paragraph_id']),
      zoomScale: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}zoom_scale']),
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $DocumentReadingStatesTable createAlias(String alias) {
    return $DocumentReadingStatesTable(attachedDatabase, alias);
  }
}

class DocumentReadingStateRow extends DataClass implements Insertable<DocumentReadingStateRow> {
  final String documentId;
  final int? pageNumber;
  final double? scrollOffset;
  final String? paragraphId;
  final double? zoomScale;
  final DateTime updatedAt;
  const DocumentReadingStateRow({
    required this.documentId,
    this.pageNumber,
    this.scrollOffset,
    this.paragraphId,
    this.zoomScale,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['document_id'] = Variable<String>(documentId);
    if (!nullToAbsent || pageNumber != null) {
      map['page_number'] = Variable<int>(pageNumber);
    }
    if (!nullToAbsent || scrollOffset != null) {
      map['scroll_offset'] = Variable<double>(scrollOffset);
    }
    if (!nullToAbsent || paragraphId != null) {
      map['paragraph_id'] = Variable<String>(paragraphId);
    }
    if (!nullToAbsent || zoomScale != null) {
      map['zoom_scale'] = Variable<double>(zoomScale);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  DocumentReadingStatesCompanion toCompanion(bool nullToAbsent) {
    return DocumentReadingStatesCompanion(
      documentId: Value(documentId),
      pageNumber: pageNumber == null && nullToAbsent ? const Value.absent() : Value(pageNumber),
      scrollOffset: scrollOffset == null && nullToAbsent ? const Value.absent() : Value(scrollOffset),
      paragraphId: paragraphId == null && nullToAbsent ? const Value.absent() : Value(paragraphId),
      zoomScale: zoomScale == null && nullToAbsent ? const Value.absent() : Value(zoomScale),
      updatedAt: Value(updatedAt),
    );
  }

  factory DocumentReadingStateRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentReadingStateRow(
      documentId: serializer.fromJson<String>(json['documentId']),
      pageNumber: serializer.fromJson<int?>(json['pageNumber']),
      scrollOffset: serializer.fromJson<double?>(json['scrollOffset']),
      paragraphId: serializer.fromJson<String?>(json['paragraphId']),
      zoomScale: serializer.fromJson<double?>(json['zoomScale']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'documentId': serializer.toJson<String>(documentId),
      'pageNumber': serializer.toJson<int?>(pageNumber),
      'scrollOffset': serializer.toJson<double?>(scrollOffset),
      'paragraphId': serializer.toJson<String?>(paragraphId),
      'zoomScale': serializer.toJson<double?>(zoomScale),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  DocumentReadingStateRow copyWith({
    String? documentId,
    Value<int?> pageNumber = const Value.absent(),
    Value<double?> scrollOffset = const Value.absent(),
    Value<String?> paragraphId = const Value.absent(),
    Value<double?> zoomScale = const Value.absent(),
    DateTime? updatedAt,
  }) => DocumentReadingStateRow(
    documentId: documentId ?? this.documentId,
    pageNumber: pageNumber.present ? pageNumber.value : this.pageNumber,
    scrollOffset: scrollOffset.present ? scrollOffset.value : this.scrollOffset,
    paragraphId: paragraphId.present ? paragraphId.value : this.paragraphId,
    zoomScale: zoomScale.present ? zoomScale.value : this.zoomScale,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  DocumentReadingStateRow copyWithCompanion(DocumentReadingStatesCompanion data) {
    return DocumentReadingStateRow(
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      pageNumber: data.pageNumber.present ? data.pageNumber.value : this.pageNumber,
      scrollOffset: data.scrollOffset.present ? data.scrollOffset.value : this.scrollOffset,
      paragraphId: data.paragraphId.present ? data.paragraphId.value : this.paragraphId,
      zoomScale: data.zoomScale.present ? data.zoomScale.value : this.zoomScale,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentReadingStateRow(')
          ..write('documentId: $documentId, ')
          ..write('pageNumber: $pageNumber, ')
          ..write('scrollOffset: $scrollOffset, ')
          ..write('paragraphId: $paragraphId, ')
          ..write('zoomScale: $zoomScale, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(documentId, pageNumber, scrollOffset, paragraphId, zoomScale, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentReadingStateRow &&
          other.documentId == this.documentId &&
          other.pageNumber == this.pageNumber &&
          other.scrollOffset == this.scrollOffset &&
          other.paragraphId == this.paragraphId &&
          other.zoomScale == this.zoomScale &&
          other.updatedAt == this.updatedAt);
}

class DocumentReadingStatesCompanion extends UpdateCompanion<DocumentReadingStateRow> {
  final Value<String> documentId;
  final Value<int?> pageNumber;
  final Value<double?> scrollOffset;
  final Value<String?> paragraphId;
  final Value<double?> zoomScale;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const DocumentReadingStatesCompanion({
    this.documentId = const Value.absent(),
    this.pageNumber = const Value.absent(),
    this.scrollOffset = const Value.absent(),
    this.paragraphId = const Value.absent(),
    this.zoomScale = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentReadingStatesCompanion.insert({
    required String documentId,
    this.pageNumber = const Value.absent(),
    this.scrollOffset = const Value.absent(),
    this.paragraphId = const Value.absent(),
    this.zoomScale = const Value.absent(),
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : documentId = Value(documentId),
       updatedAt = Value(updatedAt);
  static Insertable<DocumentReadingStateRow> custom({
    Expression<String>? documentId,
    Expression<int>? pageNumber,
    Expression<double>? scrollOffset,
    Expression<String>? paragraphId,
    Expression<double>? zoomScale,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (documentId != null) 'document_id': documentId,
      if (pageNumber != null) 'page_number': pageNumber,
      if (scrollOffset != null) 'scroll_offset': scrollOffset,
      if (paragraphId != null) 'paragraph_id': paragraphId,
      if (zoomScale != null) 'zoom_scale': zoomScale,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentReadingStatesCompanion copyWith({
    Value<String>? documentId,
    Value<int?>? pageNumber,
    Value<double?>? scrollOffset,
    Value<String?>? paragraphId,
    Value<double?>? zoomScale,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return DocumentReadingStatesCompanion(
      documentId: documentId ?? this.documentId,
      pageNumber: pageNumber ?? this.pageNumber,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      paragraphId: paragraphId ?? this.paragraphId,
      zoomScale: zoomScale ?? this.zoomScale,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (pageNumber.present) {
      map['page_number'] = Variable<int>(pageNumber.value);
    }
    if (scrollOffset.present) {
      map['scroll_offset'] = Variable<double>(scrollOffset.value);
    }
    if (paragraphId.present) {
      map['paragraph_id'] = Variable<String>(paragraphId.value);
    }
    if (zoomScale.present) {
      map['zoom_scale'] = Variable<double>(zoomScale.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentReadingStatesCompanion(')
          ..write('documentId: $documentId, ')
          ..write('pageNumber: $pageNumber, ')
          ..write('scrollOffset: $scrollOffset, ')
          ..write('paragraphId: $paragraphId, ')
          ..write('zoomScale: $zoomScale, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ModelAssetsTable extends ModelAssets with TableInfo<$ModelAssetsTable, ModelAssetRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ModelAssetsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelTypeMeta = const VerificationMeta('modelType');
  @override
  late final GeneratedColumn<String> modelType = GeneratedColumn<String>(
    'model_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelFormatMeta = const VerificationMeta('modelFormat');
  @override
  late final GeneratedColumn<String> modelFormat = GeneratedColumn<String>(
    'model_format',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelPathMeta = const VerificationMeta('modelPath');
  @override
  late final GeneratedColumn<String> modelPath = GeneratedColumn<String>(
    'model_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tokenizerPathMeta = const VerificationMeta('tokenizerPath');
  @override
  late final GeneratedColumn<String> tokenizerPath = GeneratedColumn<String>(
    'tokenizer_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _modelSizeMeta = const VerificationMeta('modelSize');
  @override
  late final GeneratedColumn<int> modelSize = GeneratedColumn<int>(
    'model_size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelArchitectureMeta = const VerificationMeta('modelArchitecture');
  @override
  late final GeneratedColumn<String> modelArchitecture = GeneratedColumn<String>(
    'model_architecture',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _quantizationMeta = const VerificationMeta('quantization');
  @override
  late final GeneratedColumn<String> quantization = GeneratedColumn<String>(
    'quantization',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _licenseMeta = const VerificationMeta('license');
  @override
  late final GeneratedColumn<String> license = GeneratedColumn<String>(
    'license',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _checksumMeta = const VerificationMeta('checksum');
  @override
  late final GeneratedColumn<String> checksum = GeneratedColumn<String>(
    'checksum',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _downloadSourceMeta = const VerificationMeta('downloadSource');
  @override
  late final GeneratedColumn<String> downloadSource = GeneratedColumn<String>(
    'download_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _embeddingDimensionsMeta = const VerificationMeta('embeddingDimensions');
  @override
  late final GeneratedColumn<int> embeddingDimensions = GeneratedColumn<int>(
    'embedding_dimensions',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _maxSequenceLengthMeta = const VerificationMeta('maxSequenceLength');
  @override
  late final GeneratedColumn<int> maxSequenceLength = GeneratedColumn<int>(
    'max_sequence_length',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _poolingStrategyMeta = const VerificationMeta('poolingStrategy');
  @override
  late final GeneratedColumn<String> poolingStrategy = GeneratedColumn<String>(
    'pooling_strategy',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('mean'),
  );
  static const VerificationMeta _queryPrefixMeta = const VerificationMeta('queryPrefix');
  @override
  late final GeneratedColumn<String> queryPrefix = GeneratedColumn<String>(
    'query_prefix',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _passagePrefixMeta = const VerificationMeta('passagePrefix');
  @override
  late final GeneratedColumn<String> passagePrefix = GeneratedColumn<String>(
    'passage_prefix',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _metadataJsonMeta = const VerificationMeta('metadataJson');
  @override
  late final GeneratedColumn<String> metadataJson = GeneratedColumn<String>(
    'metadata_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _installedAtMeta = const VerificationMeta('installedAt');
  @override
  late final GeneratedColumn<DateTime> installedAt = GeneratedColumn<DateTime>(
    'installed_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    modelType,
    modelFormat,
    modelPath,
    tokenizerPath,
    modelSize,
    modelArchitecture,
    quantization,
    license,
    checksum,
    downloadSource,
    embeddingDimensions,
    maxSequenceLength,
    poolingStrategy,
    queryPrefix,
    passagePrefix,
    metadataJson,
    installedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'model_assets';
  @override
  VerificationContext validateIntegrity(Insertable<ModelAssetRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('model_type')) {
      context.handle(_modelTypeMeta, modelType.isAcceptableOrUnknown(data['model_type']!, _modelTypeMeta));
    } else if (isInserting) {
      context.missing(_modelTypeMeta);
    }
    if (data.containsKey('model_format')) {
      context.handle(_modelFormatMeta, modelFormat.isAcceptableOrUnknown(data['model_format']!, _modelFormatMeta));
    } else if (isInserting) {
      context.missing(_modelFormatMeta);
    }
    if (data.containsKey('model_path')) {
      context.handle(_modelPathMeta, modelPath.isAcceptableOrUnknown(data['model_path']!, _modelPathMeta));
    } else if (isInserting) {
      context.missing(_modelPathMeta);
    }
    if (data.containsKey('tokenizer_path')) {
      context.handle(_tokenizerPathMeta, tokenizerPath.isAcceptableOrUnknown(data['tokenizer_path']!, _tokenizerPathMeta));
    }
    if (data.containsKey('model_size')) {
      context.handle(_modelSizeMeta, modelSize.isAcceptableOrUnknown(data['model_size']!, _modelSizeMeta));
    } else if (isInserting) {
      context.missing(_modelSizeMeta);
    }
    if (data.containsKey('model_architecture')) {
      context.handle(_modelArchitectureMeta, modelArchitecture.isAcceptableOrUnknown(data['model_architecture']!, _modelArchitectureMeta));
    } else if (isInserting) {
      context.missing(_modelArchitectureMeta);
    }
    if (data.containsKey('quantization')) {
      context.handle(_quantizationMeta, quantization.isAcceptableOrUnknown(data['quantization']!, _quantizationMeta));
    }
    if (data.containsKey('license')) {
      context.handle(_licenseMeta, license.isAcceptableOrUnknown(data['license']!, _licenseMeta));
    }
    if (data.containsKey('checksum')) {
      context.handle(_checksumMeta, checksum.isAcceptableOrUnknown(data['checksum']!, _checksumMeta));
    }
    if (data.containsKey('download_source')) {
      context.handle(_downloadSourceMeta, downloadSource.isAcceptableOrUnknown(data['download_source']!, _downloadSourceMeta));
    }
    if (data.containsKey('embedding_dimensions')) {
      context.handle(
        _embeddingDimensionsMeta,
        embeddingDimensions.isAcceptableOrUnknown(data['embedding_dimensions']!, _embeddingDimensionsMeta),
      );
    }
    if (data.containsKey('max_sequence_length')) {
      context.handle(_maxSequenceLengthMeta, maxSequenceLength.isAcceptableOrUnknown(data['max_sequence_length']!, _maxSequenceLengthMeta));
    }
    if (data.containsKey('pooling_strategy')) {
      context.handle(_poolingStrategyMeta, poolingStrategy.isAcceptableOrUnknown(data['pooling_strategy']!, _poolingStrategyMeta));
    }
    if (data.containsKey('query_prefix')) {
      context.handle(_queryPrefixMeta, queryPrefix.isAcceptableOrUnknown(data['query_prefix']!, _queryPrefixMeta));
    }
    if (data.containsKey('passage_prefix')) {
      context.handle(_passagePrefixMeta, passagePrefix.isAcceptableOrUnknown(data['passage_prefix']!, _passagePrefixMeta));
    }
    if (data.containsKey('metadata_json')) {
      context.handle(_metadataJsonMeta, metadataJson.isAcceptableOrUnknown(data['metadata_json']!, _metadataJsonMeta));
    }
    if (data.containsKey('installed_at')) {
      context.handle(_installedAtMeta, installedAt.isAcceptableOrUnknown(data['installed_at']!, _installedAtMeta));
    } else if (isInserting) {
      context.missing(_installedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ModelAssetRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ModelAssetRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      modelType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_type'])!,
      modelFormat: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_format'])!,
      modelPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_path'])!,
      tokenizerPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}tokenizer_path']),
      modelSize: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}model_size'])!,
      modelArchitecture: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_architecture'])!,
      quantization: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}quantization']),
      license: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}license']),
      checksum: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}checksum']),
      downloadSource: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}download_source']),
      embeddingDimensions: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}embedding_dimensions']),
      maxSequenceLength: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}max_sequence_length']),
      poolingStrategy: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}pooling_strategy'])!,
      queryPrefix: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}query_prefix']),
      passagePrefix: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}passage_prefix']),
      metadataJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}metadata_json']),
      installedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}installed_at'])!,
    );
  }

  @override
  $ModelAssetsTable createAlias(String alias) {
    return $ModelAssetsTable(attachedDatabase, alias);
  }
}

class ModelAssetRow extends DataClass implements Insertable<ModelAssetRow> {
  final String id;
  final String name;
  final String modelType;
  final String modelFormat;
  final String modelPath;
  final String? tokenizerPath;
  final int modelSize;
  final String modelArchitecture;
  final String? quantization;
  final String? license;
  final String? checksum;
  final String? downloadSource;
  final int? embeddingDimensions;
  final int? maxSequenceLength;
  final String poolingStrategy;
  final String? queryPrefix;
  final String? passagePrefix;

  /// Optional JSON metadata extracted from binary model headers (e.g. GGUF KV metadata).
  final String? metadataJson;
  final DateTime installedAt;
  const ModelAssetRow({
    required this.id,
    required this.name,
    required this.modelType,
    required this.modelFormat,
    required this.modelPath,
    this.tokenizerPath,
    required this.modelSize,
    required this.modelArchitecture,
    this.quantization,
    this.license,
    this.checksum,
    this.downloadSource,
    this.embeddingDimensions,
    this.maxSequenceLength,
    required this.poolingStrategy,
    this.queryPrefix,
    this.passagePrefix,
    this.metadataJson,
    required this.installedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['model_type'] = Variable<String>(modelType);
    map['model_format'] = Variable<String>(modelFormat);
    map['model_path'] = Variable<String>(modelPath);
    if (!nullToAbsent || tokenizerPath != null) {
      map['tokenizer_path'] = Variable<String>(tokenizerPath);
    }
    map['model_size'] = Variable<int>(modelSize);
    map['model_architecture'] = Variable<String>(modelArchitecture);
    if (!nullToAbsent || quantization != null) {
      map['quantization'] = Variable<String>(quantization);
    }
    if (!nullToAbsent || license != null) {
      map['license'] = Variable<String>(license);
    }
    if (!nullToAbsent || checksum != null) {
      map['checksum'] = Variable<String>(checksum);
    }
    if (!nullToAbsent || downloadSource != null) {
      map['download_source'] = Variable<String>(downloadSource);
    }
    if (!nullToAbsent || embeddingDimensions != null) {
      map['embedding_dimensions'] = Variable<int>(embeddingDimensions);
    }
    if (!nullToAbsent || maxSequenceLength != null) {
      map['max_sequence_length'] = Variable<int>(maxSequenceLength);
    }
    map['pooling_strategy'] = Variable<String>(poolingStrategy);
    if (!nullToAbsent || queryPrefix != null) {
      map['query_prefix'] = Variable<String>(queryPrefix);
    }
    if (!nullToAbsent || passagePrefix != null) {
      map['passage_prefix'] = Variable<String>(passagePrefix);
    }
    if (!nullToAbsent || metadataJson != null) {
      map['metadata_json'] = Variable<String>(metadataJson);
    }
    map['installed_at'] = Variable<DateTime>(installedAt);
    return map;
  }

  ModelAssetsCompanion toCompanion(bool nullToAbsent) {
    return ModelAssetsCompanion(
      id: Value(id),
      name: Value(name),
      modelType: Value(modelType),
      modelFormat: Value(modelFormat),
      modelPath: Value(modelPath),
      tokenizerPath: tokenizerPath == null && nullToAbsent ? const Value.absent() : Value(tokenizerPath),
      modelSize: Value(modelSize),
      modelArchitecture: Value(modelArchitecture),
      quantization: quantization == null && nullToAbsent ? const Value.absent() : Value(quantization),
      license: license == null && nullToAbsent ? const Value.absent() : Value(license),
      checksum: checksum == null && nullToAbsent ? const Value.absent() : Value(checksum),
      downloadSource: downloadSource == null && nullToAbsent ? const Value.absent() : Value(downloadSource),
      embeddingDimensions: embeddingDimensions == null && nullToAbsent ? const Value.absent() : Value(embeddingDimensions),
      maxSequenceLength: maxSequenceLength == null && nullToAbsent ? const Value.absent() : Value(maxSequenceLength),
      poolingStrategy: Value(poolingStrategy),
      queryPrefix: queryPrefix == null && nullToAbsent ? const Value.absent() : Value(queryPrefix),
      passagePrefix: passagePrefix == null && nullToAbsent ? const Value.absent() : Value(passagePrefix),
      metadataJson: metadataJson == null && nullToAbsent ? const Value.absent() : Value(metadataJson),
      installedAt: Value(installedAt),
    );
  }

  factory ModelAssetRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ModelAssetRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      modelType: serializer.fromJson<String>(json['modelType']),
      modelFormat: serializer.fromJson<String>(json['modelFormat']),
      modelPath: serializer.fromJson<String>(json['modelPath']),
      tokenizerPath: serializer.fromJson<String?>(json['tokenizerPath']),
      modelSize: serializer.fromJson<int>(json['modelSize']),
      modelArchitecture: serializer.fromJson<String>(json['modelArchitecture']),
      quantization: serializer.fromJson<String?>(json['quantization']),
      license: serializer.fromJson<String?>(json['license']),
      checksum: serializer.fromJson<String?>(json['checksum']),
      downloadSource: serializer.fromJson<String?>(json['downloadSource']),
      embeddingDimensions: serializer.fromJson<int?>(json['embeddingDimensions']),
      maxSequenceLength: serializer.fromJson<int?>(json['maxSequenceLength']),
      poolingStrategy: serializer.fromJson<String>(json['poolingStrategy']),
      queryPrefix: serializer.fromJson<String?>(json['queryPrefix']),
      passagePrefix: serializer.fromJson<String?>(json['passagePrefix']),
      metadataJson: serializer.fromJson<String?>(json['metadataJson']),
      installedAt: serializer.fromJson<DateTime>(json['installedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'modelType': serializer.toJson<String>(modelType),
      'modelFormat': serializer.toJson<String>(modelFormat),
      'modelPath': serializer.toJson<String>(modelPath),
      'tokenizerPath': serializer.toJson<String?>(tokenizerPath),
      'modelSize': serializer.toJson<int>(modelSize),
      'modelArchitecture': serializer.toJson<String>(modelArchitecture),
      'quantization': serializer.toJson<String?>(quantization),
      'license': serializer.toJson<String?>(license),
      'checksum': serializer.toJson<String?>(checksum),
      'downloadSource': serializer.toJson<String?>(downloadSource),
      'embeddingDimensions': serializer.toJson<int?>(embeddingDimensions),
      'maxSequenceLength': serializer.toJson<int?>(maxSequenceLength),
      'poolingStrategy': serializer.toJson<String>(poolingStrategy),
      'queryPrefix': serializer.toJson<String?>(queryPrefix),
      'passagePrefix': serializer.toJson<String?>(passagePrefix),
      'metadataJson': serializer.toJson<String?>(metadataJson),
      'installedAt': serializer.toJson<DateTime>(installedAt),
    };
  }

  ModelAssetRow copyWith({
    String? id,
    String? name,
    String? modelType,
    String? modelFormat,
    String? modelPath,
    Value<String?> tokenizerPath = const Value.absent(),
    int? modelSize,
    String? modelArchitecture,
    Value<String?> quantization = const Value.absent(),
    Value<String?> license = const Value.absent(),
    Value<String?> checksum = const Value.absent(),
    Value<String?> downloadSource = const Value.absent(),
    Value<int?> embeddingDimensions = const Value.absent(),
    Value<int?> maxSequenceLength = const Value.absent(),
    String? poolingStrategy,
    Value<String?> queryPrefix = const Value.absent(),
    Value<String?> passagePrefix = const Value.absent(),
    Value<String?> metadataJson = const Value.absent(),
    DateTime? installedAt,
  }) => ModelAssetRow(
    id: id ?? this.id,
    name: name ?? this.name,
    modelType: modelType ?? this.modelType,
    modelFormat: modelFormat ?? this.modelFormat,
    modelPath: modelPath ?? this.modelPath,
    tokenizerPath: tokenizerPath.present ? tokenizerPath.value : this.tokenizerPath,
    modelSize: modelSize ?? this.modelSize,
    modelArchitecture: modelArchitecture ?? this.modelArchitecture,
    quantization: quantization.present ? quantization.value : this.quantization,
    license: license.present ? license.value : this.license,
    checksum: checksum.present ? checksum.value : this.checksum,
    downloadSource: downloadSource.present ? downloadSource.value : this.downloadSource,
    embeddingDimensions: embeddingDimensions.present ? embeddingDimensions.value : this.embeddingDimensions,
    maxSequenceLength: maxSequenceLength.present ? maxSequenceLength.value : this.maxSequenceLength,
    poolingStrategy: poolingStrategy ?? this.poolingStrategy,
    queryPrefix: queryPrefix.present ? queryPrefix.value : this.queryPrefix,
    passagePrefix: passagePrefix.present ? passagePrefix.value : this.passagePrefix,
    metadataJson: metadataJson.present ? metadataJson.value : this.metadataJson,
    installedAt: installedAt ?? this.installedAt,
  );
  ModelAssetRow copyWithCompanion(ModelAssetsCompanion data) {
    return ModelAssetRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      modelType: data.modelType.present ? data.modelType.value : this.modelType,
      modelFormat: data.modelFormat.present ? data.modelFormat.value : this.modelFormat,
      modelPath: data.modelPath.present ? data.modelPath.value : this.modelPath,
      tokenizerPath: data.tokenizerPath.present ? data.tokenizerPath.value : this.tokenizerPath,
      modelSize: data.modelSize.present ? data.modelSize.value : this.modelSize,
      modelArchitecture: data.modelArchitecture.present ? data.modelArchitecture.value : this.modelArchitecture,
      quantization: data.quantization.present ? data.quantization.value : this.quantization,
      license: data.license.present ? data.license.value : this.license,
      checksum: data.checksum.present ? data.checksum.value : this.checksum,
      downloadSource: data.downloadSource.present ? data.downloadSource.value : this.downloadSource,
      embeddingDimensions: data.embeddingDimensions.present ? data.embeddingDimensions.value : this.embeddingDimensions,
      maxSequenceLength: data.maxSequenceLength.present ? data.maxSequenceLength.value : this.maxSequenceLength,
      poolingStrategy: data.poolingStrategy.present ? data.poolingStrategy.value : this.poolingStrategy,
      queryPrefix: data.queryPrefix.present ? data.queryPrefix.value : this.queryPrefix,
      passagePrefix: data.passagePrefix.present ? data.passagePrefix.value : this.passagePrefix,
      metadataJson: data.metadataJson.present ? data.metadataJson.value : this.metadataJson,
      installedAt: data.installedAt.present ? data.installedAt.value : this.installedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ModelAssetRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('modelType: $modelType, ')
          ..write('modelFormat: $modelFormat, ')
          ..write('modelPath: $modelPath, ')
          ..write('tokenizerPath: $tokenizerPath, ')
          ..write('modelSize: $modelSize, ')
          ..write('modelArchitecture: $modelArchitecture, ')
          ..write('quantization: $quantization, ')
          ..write('license: $license, ')
          ..write('checksum: $checksum, ')
          ..write('downloadSource: $downloadSource, ')
          ..write('embeddingDimensions: $embeddingDimensions, ')
          ..write('maxSequenceLength: $maxSequenceLength, ')
          ..write('poolingStrategy: $poolingStrategy, ')
          ..write('queryPrefix: $queryPrefix, ')
          ..write('passagePrefix: $passagePrefix, ')
          ..write('metadataJson: $metadataJson, ')
          ..write('installedAt: $installedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    modelType,
    modelFormat,
    modelPath,
    tokenizerPath,
    modelSize,
    modelArchitecture,
    quantization,
    license,
    checksum,
    downloadSource,
    embeddingDimensions,
    maxSequenceLength,
    poolingStrategy,
    queryPrefix,
    passagePrefix,
    metadataJson,
    installedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ModelAssetRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.modelType == this.modelType &&
          other.modelFormat == this.modelFormat &&
          other.modelPath == this.modelPath &&
          other.tokenizerPath == this.tokenizerPath &&
          other.modelSize == this.modelSize &&
          other.modelArchitecture == this.modelArchitecture &&
          other.quantization == this.quantization &&
          other.license == this.license &&
          other.checksum == this.checksum &&
          other.downloadSource == this.downloadSource &&
          other.embeddingDimensions == this.embeddingDimensions &&
          other.maxSequenceLength == this.maxSequenceLength &&
          other.poolingStrategy == this.poolingStrategy &&
          other.queryPrefix == this.queryPrefix &&
          other.passagePrefix == this.passagePrefix &&
          other.metadataJson == this.metadataJson &&
          other.installedAt == this.installedAt);
}

class ModelAssetsCompanion extends UpdateCompanion<ModelAssetRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> modelType;
  final Value<String> modelFormat;
  final Value<String> modelPath;
  final Value<String?> tokenizerPath;
  final Value<int> modelSize;
  final Value<String> modelArchitecture;
  final Value<String?> quantization;
  final Value<String?> license;
  final Value<String?> checksum;
  final Value<String?> downloadSource;
  final Value<int?> embeddingDimensions;
  final Value<int?> maxSequenceLength;
  final Value<String> poolingStrategy;
  final Value<String?> queryPrefix;
  final Value<String?> passagePrefix;
  final Value<String?> metadataJson;
  final Value<DateTime> installedAt;
  final Value<int> rowid;
  const ModelAssetsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.modelType = const Value.absent(),
    this.modelFormat = const Value.absent(),
    this.modelPath = const Value.absent(),
    this.tokenizerPath = const Value.absent(),
    this.modelSize = const Value.absent(),
    this.modelArchitecture = const Value.absent(),
    this.quantization = const Value.absent(),
    this.license = const Value.absent(),
    this.checksum = const Value.absent(),
    this.downloadSource = const Value.absent(),
    this.embeddingDimensions = const Value.absent(),
    this.maxSequenceLength = const Value.absent(),
    this.poolingStrategy = const Value.absent(),
    this.queryPrefix = const Value.absent(),
    this.passagePrefix = const Value.absent(),
    this.metadataJson = const Value.absent(),
    this.installedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ModelAssetsCompanion.insert({
    required String id,
    required String name,
    required String modelType,
    required String modelFormat,
    required String modelPath,
    this.tokenizerPath = const Value.absent(),
    required int modelSize,
    required String modelArchitecture,
    this.quantization = const Value.absent(),
    this.license = const Value.absent(),
    this.checksum = const Value.absent(),
    this.downloadSource = const Value.absent(),
    this.embeddingDimensions = const Value.absent(),
    this.maxSequenceLength = const Value.absent(),
    this.poolingStrategy = const Value.absent(),
    this.queryPrefix = const Value.absent(),
    this.passagePrefix = const Value.absent(),
    this.metadataJson = const Value.absent(),
    required DateTime installedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       modelType = Value(modelType),
       modelFormat = Value(modelFormat),
       modelPath = Value(modelPath),
       modelSize = Value(modelSize),
       modelArchitecture = Value(modelArchitecture),
       installedAt = Value(installedAt);
  static Insertable<ModelAssetRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? modelType,
    Expression<String>? modelFormat,
    Expression<String>? modelPath,
    Expression<String>? tokenizerPath,
    Expression<int>? modelSize,
    Expression<String>? modelArchitecture,
    Expression<String>? quantization,
    Expression<String>? license,
    Expression<String>? checksum,
    Expression<String>? downloadSource,
    Expression<int>? embeddingDimensions,
    Expression<int>? maxSequenceLength,
    Expression<String>? poolingStrategy,
    Expression<String>? queryPrefix,
    Expression<String>? passagePrefix,
    Expression<String>? metadataJson,
    Expression<DateTime>? installedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (modelType != null) 'model_type': modelType,
      if (modelFormat != null) 'model_format': modelFormat,
      if (modelPath != null) 'model_path': modelPath,
      if (tokenizerPath != null) 'tokenizer_path': tokenizerPath,
      if (modelSize != null) 'model_size': modelSize,
      if (modelArchitecture != null) 'model_architecture': modelArchitecture,
      if (quantization != null) 'quantization': quantization,
      if (license != null) 'license': license,
      if (checksum != null) 'checksum': checksum,
      if (downloadSource != null) 'download_source': downloadSource,
      if (embeddingDimensions != null) 'embedding_dimensions': embeddingDimensions,
      if (maxSequenceLength != null) 'max_sequence_length': maxSequenceLength,
      if (poolingStrategy != null) 'pooling_strategy': poolingStrategy,
      if (queryPrefix != null) 'query_prefix': queryPrefix,
      if (passagePrefix != null) 'passage_prefix': passagePrefix,
      if (metadataJson != null) 'metadata_json': metadataJson,
      if (installedAt != null) 'installed_at': installedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ModelAssetsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? modelType,
    Value<String>? modelFormat,
    Value<String>? modelPath,
    Value<String?>? tokenizerPath,
    Value<int>? modelSize,
    Value<String>? modelArchitecture,
    Value<String?>? quantization,
    Value<String?>? license,
    Value<String?>? checksum,
    Value<String?>? downloadSource,
    Value<int?>? embeddingDimensions,
    Value<int?>? maxSequenceLength,
    Value<String>? poolingStrategy,
    Value<String?>? queryPrefix,
    Value<String?>? passagePrefix,
    Value<String?>? metadataJson,
    Value<DateTime>? installedAt,
    Value<int>? rowid,
  }) {
    return ModelAssetsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      modelType: modelType ?? this.modelType,
      modelFormat: modelFormat ?? this.modelFormat,
      modelPath: modelPath ?? this.modelPath,
      tokenizerPath: tokenizerPath ?? this.tokenizerPath,
      modelSize: modelSize ?? this.modelSize,
      modelArchitecture: modelArchitecture ?? this.modelArchitecture,
      quantization: quantization ?? this.quantization,
      license: license ?? this.license,
      checksum: checksum ?? this.checksum,
      downloadSource: downloadSource ?? this.downloadSource,
      embeddingDimensions: embeddingDimensions ?? this.embeddingDimensions,
      maxSequenceLength: maxSequenceLength ?? this.maxSequenceLength,
      poolingStrategy: poolingStrategy ?? this.poolingStrategy,
      queryPrefix: queryPrefix ?? this.queryPrefix,
      passagePrefix: passagePrefix ?? this.passagePrefix,
      metadataJson: metadataJson ?? this.metadataJson,
      installedAt: installedAt ?? this.installedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (modelType.present) {
      map['model_type'] = Variable<String>(modelType.value);
    }
    if (modelFormat.present) {
      map['model_format'] = Variable<String>(modelFormat.value);
    }
    if (modelPath.present) {
      map['model_path'] = Variable<String>(modelPath.value);
    }
    if (tokenizerPath.present) {
      map['tokenizer_path'] = Variable<String>(tokenizerPath.value);
    }
    if (modelSize.present) {
      map['model_size'] = Variable<int>(modelSize.value);
    }
    if (modelArchitecture.present) {
      map['model_architecture'] = Variable<String>(modelArchitecture.value);
    }
    if (quantization.present) {
      map['quantization'] = Variable<String>(quantization.value);
    }
    if (license.present) {
      map['license'] = Variable<String>(license.value);
    }
    if (checksum.present) {
      map['checksum'] = Variable<String>(checksum.value);
    }
    if (downloadSource.present) {
      map['download_source'] = Variable<String>(downloadSource.value);
    }
    if (embeddingDimensions.present) {
      map['embedding_dimensions'] = Variable<int>(embeddingDimensions.value);
    }
    if (maxSequenceLength.present) {
      map['max_sequence_length'] = Variable<int>(maxSequenceLength.value);
    }
    if (poolingStrategy.present) {
      map['pooling_strategy'] = Variable<String>(poolingStrategy.value);
    }
    if (queryPrefix.present) {
      map['query_prefix'] = Variable<String>(queryPrefix.value);
    }
    if (passagePrefix.present) {
      map['passage_prefix'] = Variable<String>(passagePrefix.value);
    }
    if (metadataJson.present) {
      map['metadata_json'] = Variable<String>(metadataJson.value);
    }
    if (installedAt.present) {
      map['installed_at'] = Variable<DateTime>(installedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ModelAssetsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('modelType: $modelType, ')
          ..write('modelFormat: $modelFormat, ')
          ..write('modelPath: $modelPath, ')
          ..write('tokenizerPath: $tokenizerPath, ')
          ..write('modelSize: $modelSize, ')
          ..write('modelArchitecture: $modelArchitecture, ')
          ..write('quantization: $quantization, ')
          ..write('license: $license, ')
          ..write('checksum: $checksum, ')
          ..write('downloadSource: $downloadSource, ')
          ..write('embeddingDimensions: $embeddingDimensions, ')
          ..write('maxSequenceLength: $maxSequenceLength, ')
          ..write('poolingStrategy: $poolingStrategy, ')
          ..write('queryPrefix: $queryPrefix, ')
          ..write('passagePrefix: $passagePrefix, ')
          ..write('metadataJson: $metadataJson, ')
          ..write('installedAt: $installedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ModelConfigurationsTable extends ModelConfigurations with TableInfo<$ModelConfigurationsTable, ModelConfigurationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ModelConfigurationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _modelAssetIdMeta = const VerificationMeta('modelAssetId');
  @override
  late final GeneratedColumn<String> modelAssetId = GeneratedColumn<String>(
    'model_asset_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES model_assets (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _configurationJsonMeta = const VerificationMeta('configurationJson');
  @override
  late final GeneratedColumn<String> configurationJson = GeneratedColumn<String>(
    'configuration_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _isDefaultMeta = const VerificationMeta('isDefault');
  @override
  late final GeneratedColumn<bool> isDefault = GeneratedColumn<bool>(
    'is_default',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_default" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [id, modelAssetId, role, configurationJson, isDefault];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'model_configurations';
  @override
  VerificationContext validateIntegrity(Insertable<ModelConfigurationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('model_asset_id')) {
      context.handle(_modelAssetIdMeta, modelAssetId.isAcceptableOrUnknown(data['model_asset_id']!, _modelAssetIdMeta));
    } else if (isInserting) {
      context.missing(_modelAssetIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(_roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('configuration_json')) {
      context.handle(_configurationJsonMeta, configurationJson.isAcceptableOrUnknown(data['configuration_json']!, _configurationJsonMeta));
    }
    if (data.containsKey('is_default')) {
      context.handle(_isDefaultMeta, isDefault.isAcceptableOrUnknown(data['is_default']!, _isDefaultMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ModelConfigurationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ModelConfigurationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      modelAssetId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_asset_id'])!,
      role: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      configurationJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}configuration_json'])!,
      isDefault: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_default'])!,
    );
  }

  @override
  $ModelConfigurationsTable createAlias(String alias) {
    return $ModelConfigurationsTable(attachedDatabase, alias);
  }
}

class ModelConfigurationRow extends DataClass implements Insertable<ModelConfigurationRow> {
  final String id;
  final String modelAssetId;
  final String role;
  final String configurationJson;
  final bool isDefault;
  const ModelConfigurationRow({
    required this.id,
    required this.modelAssetId,
    required this.role,
    required this.configurationJson,
    required this.isDefault,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['model_asset_id'] = Variable<String>(modelAssetId);
    map['role'] = Variable<String>(role);
    map['configuration_json'] = Variable<String>(configurationJson);
    map['is_default'] = Variable<bool>(isDefault);
    return map;
  }

  ModelConfigurationsCompanion toCompanion(bool nullToAbsent) {
    return ModelConfigurationsCompanion(
      id: Value(id),
      modelAssetId: Value(modelAssetId),
      role: Value(role),
      configurationJson: Value(configurationJson),
      isDefault: Value(isDefault),
    );
  }

  factory ModelConfigurationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ModelConfigurationRow(
      id: serializer.fromJson<String>(json['id']),
      modelAssetId: serializer.fromJson<String>(json['modelAssetId']),
      role: serializer.fromJson<String>(json['role']),
      configurationJson: serializer.fromJson<String>(json['configurationJson']),
      isDefault: serializer.fromJson<bool>(json['isDefault']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'modelAssetId': serializer.toJson<String>(modelAssetId),
      'role': serializer.toJson<String>(role),
      'configurationJson': serializer.toJson<String>(configurationJson),
      'isDefault': serializer.toJson<bool>(isDefault),
    };
  }

  ModelConfigurationRow copyWith({String? id, String? modelAssetId, String? role, String? configurationJson, bool? isDefault}) =>
      ModelConfigurationRow(
        id: id ?? this.id,
        modelAssetId: modelAssetId ?? this.modelAssetId,
        role: role ?? this.role,
        configurationJson: configurationJson ?? this.configurationJson,
        isDefault: isDefault ?? this.isDefault,
      );
  ModelConfigurationRow copyWithCompanion(ModelConfigurationsCompanion data) {
    return ModelConfigurationRow(
      id: data.id.present ? data.id.value : this.id,
      modelAssetId: data.modelAssetId.present ? data.modelAssetId.value : this.modelAssetId,
      role: data.role.present ? data.role.value : this.role,
      configurationJson: data.configurationJson.present ? data.configurationJson.value : this.configurationJson,
      isDefault: data.isDefault.present ? data.isDefault.value : this.isDefault,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ModelConfigurationRow(')
          ..write('id: $id, ')
          ..write('modelAssetId: $modelAssetId, ')
          ..write('role: $role, ')
          ..write('configurationJson: $configurationJson, ')
          ..write('isDefault: $isDefault')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, modelAssetId, role, configurationJson, isDefault);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ModelConfigurationRow &&
          other.id == this.id &&
          other.modelAssetId == this.modelAssetId &&
          other.role == this.role &&
          other.configurationJson == this.configurationJson &&
          other.isDefault == this.isDefault);
}

class ModelConfigurationsCompanion extends UpdateCompanion<ModelConfigurationRow> {
  final Value<String> id;
  final Value<String> modelAssetId;
  final Value<String> role;
  final Value<String> configurationJson;
  final Value<bool> isDefault;
  final Value<int> rowid;
  const ModelConfigurationsCompanion({
    this.id = const Value.absent(),
    this.modelAssetId = const Value.absent(),
    this.role = const Value.absent(),
    this.configurationJson = const Value.absent(),
    this.isDefault = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ModelConfigurationsCompanion.insert({
    required String id,
    required String modelAssetId,
    required String role,
    this.configurationJson = const Value.absent(),
    this.isDefault = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       modelAssetId = Value(modelAssetId),
       role = Value(role);
  static Insertable<ModelConfigurationRow> custom({
    Expression<String>? id,
    Expression<String>? modelAssetId,
    Expression<String>? role,
    Expression<String>? configurationJson,
    Expression<bool>? isDefault,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (modelAssetId != null) 'model_asset_id': modelAssetId,
      if (role != null) 'role': role,
      if (configurationJson != null) 'configuration_json': configurationJson,
      if (isDefault != null) 'is_default': isDefault,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ModelConfigurationsCompanion copyWith({
    Value<String>? id,
    Value<String>? modelAssetId,
    Value<String>? role,
    Value<String>? configurationJson,
    Value<bool>? isDefault,
    Value<int>? rowid,
  }) {
    return ModelConfigurationsCompanion(
      id: id ?? this.id,
      modelAssetId: modelAssetId ?? this.modelAssetId,
      role: role ?? this.role,
      configurationJson: configurationJson ?? this.configurationJson,
      isDefault: isDefault ?? this.isDefault,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (modelAssetId.present) {
      map['model_asset_id'] = Variable<String>(modelAssetId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (configurationJson.present) {
      map['configuration_json'] = Variable<String>(configurationJson.value);
    }
    if (isDefault.present) {
      map['is_default'] = Variable<bool>(isDefault.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ModelConfigurationsCompanion(')
          ..write('id: $id, ')
          ..write('modelAssetId: $modelAssetId, ')
          ..write('role: $role, ')
          ..write('configurationJson: $configurationJson, ')
          ..write('isDefault: $isDefault, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentEmbeddingsTable extends DocumentEmbeddings with TableInfo<$DocumentEmbeddingsTable, DocumentEmbeddingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentEmbeddingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _chunkIdMeta = const VerificationMeta('chunkId');
  @override
  late final GeneratedColumn<String> chunkId = GeneratedColumn<String>(
    'chunk_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES document_chunks (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _embeddingModelIdMeta = const VerificationMeta('embeddingModelId');
  @override
  late final GeneratedColumn<String> embeddingModelId = GeneratedColumn<String>(
    'embedding_model_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES model_assets (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _vectorDataMeta = const VerificationMeta('vectorData');
  @override
  late final GeneratedColumn<Uint8List> vectorData = GeneratedColumn<Uint8List>(
    'vector_data',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _vectorDimensionsMeta = const VerificationMeta('vectorDimensions');
  @override
  late final GeneratedColumn<int> vectorDimensions = GeneratedColumn<int>(
    'vector_dimensions',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _quantizationMeta = const VerificationMeta('quantization');
  @override
  late final GeneratedColumn<String> quantization = GeneratedColumn<String>(
    'quantization',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('int8'),
  );
  static const VerificationMeta _vectorScaleMeta = const VerificationMeta('vectorScale');
  @override
  late final GeneratedColumn<double> vectorScale = GeneratedColumn<double>(
    'vector_scale',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(1.0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, chunkId, embeddingModelId, vectorData, vectorDimensions, quantization, vectorScale, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_embeddings';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentEmbeddingRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('chunk_id')) {
      context.handle(_chunkIdMeta, chunkId.isAcceptableOrUnknown(data['chunk_id']!, _chunkIdMeta));
    } else if (isInserting) {
      context.missing(_chunkIdMeta);
    }
    if (data.containsKey('embedding_model_id')) {
      context.handle(_embeddingModelIdMeta, embeddingModelId.isAcceptableOrUnknown(data['embedding_model_id']!, _embeddingModelIdMeta));
    } else if (isInserting) {
      context.missing(_embeddingModelIdMeta);
    }
    if (data.containsKey('vector_data')) {
      context.handle(_vectorDataMeta, vectorData.isAcceptableOrUnknown(data['vector_data']!, _vectorDataMeta));
    } else if (isInserting) {
      context.missing(_vectorDataMeta);
    }
    if (data.containsKey('vector_dimensions')) {
      context.handle(_vectorDimensionsMeta, vectorDimensions.isAcceptableOrUnknown(data['vector_dimensions']!, _vectorDimensionsMeta));
    } else if (isInserting) {
      context.missing(_vectorDimensionsMeta);
    }
    if (data.containsKey('quantization')) {
      context.handle(_quantizationMeta, quantization.isAcceptableOrUnknown(data['quantization']!, _quantizationMeta));
    }
    if (data.containsKey('vector_scale')) {
      context.handle(_vectorScaleMeta, vectorScale.isAcceptableOrUnknown(data['vector_scale']!, _vectorScaleMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {chunkId, embeddingModelId},
  ];
  @override
  DocumentEmbeddingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentEmbeddingRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      chunkId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}chunk_id'])!,
      embeddingModelId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}embedding_model_id'])!,
      vectorData: attachedDatabase.typeMapping.read(DriftSqlType.blob, data['${effectivePrefix}vector_data'])!,
      vectorDimensions: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}vector_dimensions'])!,
      quantization: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}quantization'])!,
      vectorScale: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}vector_scale'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $DocumentEmbeddingsTable createAlias(String alias) {
    return $DocumentEmbeddingsTable(attachedDatabase, alias);
  }
}

class DocumentEmbeddingRow extends DataClass implements Insertable<DocumentEmbeddingRow> {
  final String id;
  final String chunkId;
  final String embeddingModelId;
  final Uint8List vectorData;
  final int vectorDimensions;
  final String quantization;
  final double vectorScale;
  final DateTime createdAt;
  const DocumentEmbeddingRow({
    required this.id,
    required this.chunkId,
    required this.embeddingModelId,
    required this.vectorData,
    required this.vectorDimensions,
    required this.quantization,
    required this.vectorScale,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['chunk_id'] = Variable<String>(chunkId);
    map['embedding_model_id'] = Variable<String>(embeddingModelId);
    map['vector_data'] = Variable<Uint8List>(vectorData);
    map['vector_dimensions'] = Variable<int>(vectorDimensions);
    map['quantization'] = Variable<String>(quantization);
    map['vector_scale'] = Variable<double>(vectorScale);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  DocumentEmbeddingsCompanion toCompanion(bool nullToAbsent) {
    return DocumentEmbeddingsCompanion(
      id: Value(id),
      chunkId: Value(chunkId),
      embeddingModelId: Value(embeddingModelId),
      vectorData: Value(vectorData),
      vectorDimensions: Value(vectorDimensions),
      quantization: Value(quantization),
      vectorScale: Value(vectorScale),
      createdAt: Value(createdAt),
    );
  }

  factory DocumentEmbeddingRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentEmbeddingRow(
      id: serializer.fromJson<String>(json['id']),
      chunkId: serializer.fromJson<String>(json['chunkId']),
      embeddingModelId: serializer.fromJson<String>(json['embeddingModelId']),
      vectorData: serializer.fromJson<Uint8List>(json['vectorData']),
      vectorDimensions: serializer.fromJson<int>(json['vectorDimensions']),
      quantization: serializer.fromJson<String>(json['quantization']),
      vectorScale: serializer.fromJson<double>(json['vectorScale']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'chunkId': serializer.toJson<String>(chunkId),
      'embeddingModelId': serializer.toJson<String>(embeddingModelId),
      'vectorData': serializer.toJson<Uint8List>(vectorData),
      'vectorDimensions': serializer.toJson<int>(vectorDimensions),
      'quantization': serializer.toJson<String>(quantization),
      'vectorScale': serializer.toJson<double>(vectorScale),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  DocumentEmbeddingRow copyWith({
    String? id,
    String? chunkId,
    String? embeddingModelId,
    Uint8List? vectorData,
    int? vectorDimensions,
    String? quantization,
    double? vectorScale,
    DateTime? createdAt,
  }) => DocumentEmbeddingRow(
    id: id ?? this.id,
    chunkId: chunkId ?? this.chunkId,
    embeddingModelId: embeddingModelId ?? this.embeddingModelId,
    vectorData: vectorData ?? this.vectorData,
    vectorDimensions: vectorDimensions ?? this.vectorDimensions,
    quantization: quantization ?? this.quantization,
    vectorScale: vectorScale ?? this.vectorScale,
    createdAt: createdAt ?? this.createdAt,
  );
  DocumentEmbeddingRow copyWithCompanion(DocumentEmbeddingsCompanion data) {
    return DocumentEmbeddingRow(
      id: data.id.present ? data.id.value : this.id,
      chunkId: data.chunkId.present ? data.chunkId.value : this.chunkId,
      embeddingModelId: data.embeddingModelId.present ? data.embeddingModelId.value : this.embeddingModelId,
      vectorData: data.vectorData.present ? data.vectorData.value : this.vectorData,
      vectorDimensions: data.vectorDimensions.present ? data.vectorDimensions.value : this.vectorDimensions,
      quantization: data.quantization.present ? data.quantization.value : this.quantization,
      vectorScale: data.vectorScale.present ? data.vectorScale.value : this.vectorScale,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentEmbeddingRow(')
          ..write('id: $id, ')
          ..write('chunkId: $chunkId, ')
          ..write('embeddingModelId: $embeddingModelId, ')
          ..write('vectorData: $vectorData, ')
          ..write('vectorDimensions: $vectorDimensions, ')
          ..write('quantization: $quantization, ')
          ..write('vectorScale: $vectorScale, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    chunkId,
    embeddingModelId,
    $driftBlobEquality.hash(vectorData),
    vectorDimensions,
    quantization,
    vectorScale,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentEmbeddingRow &&
          other.id == this.id &&
          other.chunkId == this.chunkId &&
          other.embeddingModelId == this.embeddingModelId &&
          $driftBlobEquality.equals(other.vectorData, this.vectorData) &&
          other.vectorDimensions == this.vectorDimensions &&
          other.quantization == this.quantization &&
          other.vectorScale == this.vectorScale &&
          other.createdAt == this.createdAt);
}

class DocumentEmbeddingsCompanion extends UpdateCompanion<DocumentEmbeddingRow> {
  final Value<String> id;
  final Value<String> chunkId;
  final Value<String> embeddingModelId;
  final Value<Uint8List> vectorData;
  final Value<int> vectorDimensions;
  final Value<String> quantization;
  final Value<double> vectorScale;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const DocumentEmbeddingsCompanion({
    this.id = const Value.absent(),
    this.chunkId = const Value.absent(),
    this.embeddingModelId = const Value.absent(),
    this.vectorData = const Value.absent(),
    this.vectorDimensions = const Value.absent(),
    this.quantization = const Value.absent(),
    this.vectorScale = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentEmbeddingsCompanion.insert({
    required String id,
    required String chunkId,
    required String embeddingModelId,
    required Uint8List vectorData,
    required int vectorDimensions,
    this.quantization = const Value.absent(),
    this.vectorScale = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       chunkId = Value(chunkId),
       embeddingModelId = Value(embeddingModelId),
       vectorData = Value(vectorData),
       vectorDimensions = Value(vectorDimensions),
       createdAt = Value(createdAt);
  static Insertable<DocumentEmbeddingRow> custom({
    Expression<String>? id,
    Expression<String>? chunkId,
    Expression<String>? embeddingModelId,
    Expression<Uint8List>? vectorData,
    Expression<int>? vectorDimensions,
    Expression<String>? quantization,
    Expression<double>? vectorScale,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (chunkId != null) 'chunk_id': chunkId,
      if (embeddingModelId != null) 'embedding_model_id': embeddingModelId,
      if (vectorData != null) 'vector_data': vectorData,
      if (vectorDimensions != null) 'vector_dimensions': vectorDimensions,
      if (quantization != null) 'quantization': quantization,
      if (vectorScale != null) 'vector_scale': vectorScale,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentEmbeddingsCompanion copyWith({
    Value<String>? id,
    Value<String>? chunkId,
    Value<String>? embeddingModelId,
    Value<Uint8List>? vectorData,
    Value<int>? vectorDimensions,
    Value<String>? quantization,
    Value<double>? vectorScale,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return DocumentEmbeddingsCompanion(
      id: id ?? this.id,
      chunkId: chunkId ?? this.chunkId,
      embeddingModelId: embeddingModelId ?? this.embeddingModelId,
      vectorData: vectorData ?? this.vectorData,
      vectorDimensions: vectorDimensions ?? this.vectorDimensions,
      quantization: quantization ?? this.quantization,
      vectorScale: vectorScale ?? this.vectorScale,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (chunkId.present) {
      map['chunk_id'] = Variable<String>(chunkId.value);
    }
    if (embeddingModelId.present) {
      map['embedding_model_id'] = Variable<String>(embeddingModelId.value);
    }
    if (vectorData.present) {
      map['vector_data'] = Variable<Uint8List>(vectorData.value);
    }
    if (vectorDimensions.present) {
      map['vector_dimensions'] = Variable<int>(vectorDimensions.value);
    }
    if (quantization.present) {
      map['quantization'] = Variable<String>(quantization.value);
    }
    if (vectorScale.present) {
      map['vector_scale'] = Variable<double>(vectorScale.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentEmbeddingsCompanion(')
          ..write('id: $id, ')
          ..write('chunkId: $chunkId, ')
          ..write('embeddingModelId: $embeddingModelId, ')
          ..write('vectorData: $vectorData, ')
          ..write('vectorDimensions: $vectorDimensions, ')
          ..write('quantization: $quantization, ')
          ..write('vectorScale: $vectorScale, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ProviderConfigurationsTable extends ProviderConfigurations with TableInfo<$ProviderConfigurationsTable, ProviderConfigurationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProviderConfigurationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _providerTypeMeta = const VerificationMeta('providerType');
  @override
  late final GeneratedColumn<String> providerType = GeneratedColumn<String>(
    'provider_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endpointMeta = const VerificationMeta('endpoint');
  @override
  late final GeneratedColumn<String> endpoint = GeneratedColumn<String>(
    'endpoint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _encryptedApiKeyReferenceMeta = const VerificationMeta('encryptedApiKeyReference');
  @override
  late final GeneratedColumn<String> encryptedApiKeyReference = GeneratedColumn<String>(
    'encrypted_api_key_reference',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _modelIdentifierMeta = const VerificationMeta('modelIdentifier');
  @override
  late final GeneratedColumn<String> modelIdentifier = GeneratedColumn<String>(
    'model_identifier',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _configurationJsonMeta = const VerificationMeta('configurationJson');
  @override
  late final GeneratedColumn<String> configurationJson = GeneratedColumn<String>(
    'configuration_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta('enabled');
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("enabled" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _isDefaultMeta = const VerificationMeta('isDefault');
  @override
  late final GeneratedColumn<bool> isDefault = GeneratedColumn<bool>(
    'is_default',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_default" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    providerType,
    name,
    endpoint,
    encryptedApiKeyReference,
    modelIdentifier,
    configurationJson,
    enabled,
    isDefault,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'provider_configurations';
  @override
  VerificationContext validateIntegrity(Insertable<ProviderConfigurationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('provider_type')) {
      context.handle(_providerTypeMeta, providerType.isAcceptableOrUnknown(data['provider_type']!, _providerTypeMeta));
    } else if (isInserting) {
      context.missing(_providerTypeMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('endpoint')) {
      context.handle(_endpointMeta, endpoint.isAcceptableOrUnknown(data['endpoint']!, _endpointMeta));
    } else if (isInserting) {
      context.missing(_endpointMeta);
    }
    if (data.containsKey('encrypted_api_key_reference')) {
      context.handle(
        _encryptedApiKeyReferenceMeta,
        encryptedApiKeyReference.isAcceptableOrUnknown(data['encrypted_api_key_reference']!, _encryptedApiKeyReferenceMeta),
      );
    }
    if (data.containsKey('model_identifier')) {
      context.handle(_modelIdentifierMeta, modelIdentifier.isAcceptableOrUnknown(data['model_identifier']!, _modelIdentifierMeta));
    } else if (isInserting) {
      context.missing(_modelIdentifierMeta);
    }
    if (data.containsKey('configuration_json')) {
      context.handle(_configurationJsonMeta, configurationJson.isAcceptableOrUnknown(data['configuration_json']!, _configurationJsonMeta));
    }
    if (data.containsKey('enabled')) {
      context.handle(_enabledMeta, enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta));
    }
    if (data.containsKey('is_default')) {
      context.handle(_isDefaultMeta, isDefault.isAcceptableOrUnknown(data['is_default']!, _isDefaultMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ProviderConfigurationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProviderConfigurationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      providerType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}provider_type'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      endpoint: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}endpoint'])!,
      encryptedApiKeyReference: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}encrypted_api_key_reference'],
      ),
      modelIdentifier: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_identifier'])!,
      configurationJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}configuration_json'])!,
      enabled: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}enabled'])!,
      isDefault: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_default'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $ProviderConfigurationsTable createAlias(String alias) {
    return $ProviderConfigurationsTable(attachedDatabase, alias);
  }
}

class ProviderConfigurationRow extends DataClass implements Insertable<ProviderConfigurationRow> {
  final String id;
  final String providerType;
  final String name;
  final String endpoint;
  final String? encryptedApiKeyReference;
  final String modelIdentifier;
  final String configurationJson;
  final bool enabled;
  final bool isDefault;
  final DateTime createdAt;
  final DateTime updatedAt;
  const ProviderConfigurationRow({
    required this.id,
    required this.providerType,
    required this.name,
    required this.endpoint,
    this.encryptedApiKeyReference,
    required this.modelIdentifier,
    required this.configurationJson,
    required this.enabled,
    required this.isDefault,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['provider_type'] = Variable<String>(providerType);
    map['name'] = Variable<String>(name);
    map['endpoint'] = Variable<String>(endpoint);
    if (!nullToAbsent || encryptedApiKeyReference != null) {
      map['encrypted_api_key_reference'] = Variable<String>(encryptedApiKeyReference);
    }
    map['model_identifier'] = Variable<String>(modelIdentifier);
    map['configuration_json'] = Variable<String>(configurationJson);
    map['enabled'] = Variable<bool>(enabled);
    map['is_default'] = Variable<bool>(isDefault);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ProviderConfigurationsCompanion toCompanion(bool nullToAbsent) {
    return ProviderConfigurationsCompanion(
      id: Value(id),
      providerType: Value(providerType),
      name: Value(name),
      endpoint: Value(endpoint),
      encryptedApiKeyReference: encryptedApiKeyReference == null && nullToAbsent ? const Value.absent() : Value(encryptedApiKeyReference),
      modelIdentifier: Value(modelIdentifier),
      configurationJson: Value(configurationJson),
      enabled: Value(enabled),
      isDefault: Value(isDefault),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ProviderConfigurationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProviderConfigurationRow(
      id: serializer.fromJson<String>(json['id']),
      providerType: serializer.fromJson<String>(json['providerType']),
      name: serializer.fromJson<String>(json['name']),
      endpoint: serializer.fromJson<String>(json['endpoint']),
      encryptedApiKeyReference: serializer.fromJson<String?>(json['encryptedApiKeyReference']),
      modelIdentifier: serializer.fromJson<String>(json['modelIdentifier']),
      configurationJson: serializer.fromJson<String>(json['configurationJson']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      isDefault: serializer.fromJson<bool>(json['isDefault']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'providerType': serializer.toJson<String>(providerType),
      'name': serializer.toJson<String>(name),
      'endpoint': serializer.toJson<String>(endpoint),
      'encryptedApiKeyReference': serializer.toJson<String?>(encryptedApiKeyReference),
      'modelIdentifier': serializer.toJson<String>(modelIdentifier),
      'configurationJson': serializer.toJson<String>(configurationJson),
      'enabled': serializer.toJson<bool>(enabled),
      'isDefault': serializer.toJson<bool>(isDefault),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ProviderConfigurationRow copyWith({
    String? id,
    String? providerType,
    String? name,
    String? endpoint,
    Value<String?> encryptedApiKeyReference = const Value.absent(),
    String? modelIdentifier,
    String? configurationJson,
    bool? enabled,
    bool? isDefault,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => ProviderConfigurationRow(
    id: id ?? this.id,
    providerType: providerType ?? this.providerType,
    name: name ?? this.name,
    endpoint: endpoint ?? this.endpoint,
    encryptedApiKeyReference: encryptedApiKeyReference.present ? encryptedApiKeyReference.value : this.encryptedApiKeyReference,
    modelIdentifier: modelIdentifier ?? this.modelIdentifier,
    configurationJson: configurationJson ?? this.configurationJson,
    enabled: enabled ?? this.enabled,
    isDefault: isDefault ?? this.isDefault,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ProviderConfigurationRow copyWithCompanion(ProviderConfigurationsCompanion data) {
    return ProviderConfigurationRow(
      id: data.id.present ? data.id.value : this.id,
      providerType: data.providerType.present ? data.providerType.value : this.providerType,
      name: data.name.present ? data.name.value : this.name,
      endpoint: data.endpoint.present ? data.endpoint.value : this.endpoint,
      encryptedApiKeyReference: data.encryptedApiKeyReference.present ? data.encryptedApiKeyReference.value : this.encryptedApiKeyReference,
      modelIdentifier: data.modelIdentifier.present ? data.modelIdentifier.value : this.modelIdentifier,
      configurationJson: data.configurationJson.present ? data.configurationJson.value : this.configurationJson,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      isDefault: data.isDefault.present ? data.isDefault.value : this.isDefault,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProviderConfigurationRow(')
          ..write('id: $id, ')
          ..write('providerType: $providerType, ')
          ..write('name: $name, ')
          ..write('endpoint: $endpoint, ')
          ..write('encryptedApiKeyReference: $encryptedApiKeyReference, ')
          ..write('modelIdentifier: $modelIdentifier, ')
          ..write('configurationJson: $configurationJson, ')
          ..write('enabled: $enabled, ')
          ..write('isDefault: $isDefault, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    providerType,
    name,
    endpoint,
    encryptedApiKeyReference,
    modelIdentifier,
    configurationJson,
    enabled,
    isDefault,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProviderConfigurationRow &&
          other.id == this.id &&
          other.providerType == this.providerType &&
          other.name == this.name &&
          other.endpoint == this.endpoint &&
          other.encryptedApiKeyReference == this.encryptedApiKeyReference &&
          other.modelIdentifier == this.modelIdentifier &&
          other.configurationJson == this.configurationJson &&
          other.enabled == this.enabled &&
          other.isDefault == this.isDefault &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ProviderConfigurationsCompanion extends UpdateCompanion<ProviderConfigurationRow> {
  final Value<String> id;
  final Value<String> providerType;
  final Value<String> name;
  final Value<String> endpoint;
  final Value<String?> encryptedApiKeyReference;
  final Value<String> modelIdentifier;
  final Value<String> configurationJson;
  final Value<bool> enabled;
  final Value<bool> isDefault;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ProviderConfigurationsCompanion({
    this.id = const Value.absent(),
    this.providerType = const Value.absent(),
    this.name = const Value.absent(),
    this.endpoint = const Value.absent(),
    this.encryptedApiKeyReference = const Value.absent(),
    this.modelIdentifier = const Value.absent(),
    this.configurationJson = const Value.absent(),
    this.enabled = const Value.absent(),
    this.isDefault = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ProviderConfigurationsCompanion.insert({
    required String id,
    required String providerType,
    required String name,
    required String endpoint,
    this.encryptedApiKeyReference = const Value.absent(),
    required String modelIdentifier,
    this.configurationJson = const Value.absent(),
    this.enabled = const Value.absent(),
    this.isDefault = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       providerType = Value(providerType),
       name = Value(name),
       endpoint = Value(endpoint),
       modelIdentifier = Value(modelIdentifier),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<ProviderConfigurationRow> custom({
    Expression<String>? id,
    Expression<String>? providerType,
    Expression<String>? name,
    Expression<String>? endpoint,
    Expression<String>? encryptedApiKeyReference,
    Expression<String>? modelIdentifier,
    Expression<String>? configurationJson,
    Expression<bool>? enabled,
    Expression<bool>? isDefault,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (providerType != null) 'provider_type': providerType,
      if (name != null) 'name': name,
      if (endpoint != null) 'endpoint': endpoint,
      if (encryptedApiKeyReference != null) 'encrypted_api_key_reference': encryptedApiKeyReference,
      if (modelIdentifier != null) 'model_identifier': modelIdentifier,
      if (configurationJson != null) 'configuration_json': configurationJson,
      if (enabled != null) 'enabled': enabled,
      if (isDefault != null) 'is_default': isDefault,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ProviderConfigurationsCompanion copyWith({
    Value<String>? id,
    Value<String>? providerType,
    Value<String>? name,
    Value<String>? endpoint,
    Value<String?>? encryptedApiKeyReference,
    Value<String>? modelIdentifier,
    Value<String>? configurationJson,
    Value<bool>? enabled,
    Value<bool>? isDefault,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return ProviderConfigurationsCompanion(
      id: id ?? this.id,
      providerType: providerType ?? this.providerType,
      name: name ?? this.name,
      endpoint: endpoint ?? this.endpoint,
      encryptedApiKeyReference: encryptedApiKeyReference ?? this.encryptedApiKeyReference,
      modelIdentifier: modelIdentifier ?? this.modelIdentifier,
      configurationJson: configurationJson ?? this.configurationJson,
      enabled: enabled ?? this.enabled,
      isDefault: isDefault ?? this.isDefault,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (providerType.present) {
      map['provider_type'] = Variable<String>(providerType.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (endpoint.present) {
      map['endpoint'] = Variable<String>(endpoint.value);
    }
    if (encryptedApiKeyReference.present) {
      map['encrypted_api_key_reference'] = Variable<String>(encryptedApiKeyReference.value);
    }
    if (modelIdentifier.present) {
      map['model_identifier'] = Variable<String>(modelIdentifier.value);
    }
    if (configurationJson.present) {
      map['configuration_json'] = Variable<String>(configurationJson.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (isDefault.present) {
      map['is_default'] = Variable<bool>(isDefault.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProviderConfigurationsCompanion(')
          ..write('id: $id, ')
          ..write('providerType: $providerType, ')
          ..write('name: $name, ')
          ..write('endpoint: $endpoint, ')
          ..write('encryptedApiKeyReference: $encryptedApiKeyReference, ')
          ..write('modelIdentifier: $modelIdentifier, ')
          ..write('configurationJson: $configurationJson, ')
          ..write('enabled: $enabled, ')
          ..write('isDefault: $isDefault, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentConversationsTable extends AgentConversations with TableInfo<$AgentConversationsTable, AgentConversationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentConversationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _providerIdMeta = const VerificationMeta('providerId');
  @override
  late final GeneratedColumn<String> providerId = GeneratedColumn<String>(
    'provider_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES provider_configurations (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _modelIdMeta = const VerificationMeta('modelId');
  @override
  late final GeneratedColumn<String> modelId = GeneratedColumn<String>(
    'model_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _agentModeMeta = const VerificationMeta('agentMode');
  @override
  late final GeneratedColumn<String> agentMode = GeneratedColumn<String>(
    'agent_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('general_assistant'),
  );
  static const VerificationMeta _retrievalSettingsJsonMeta = const VerificationMeta('retrievalSettingsJson');
  @override
  late final GeneratedColumn<String> retrievalSettingsJson = GeneratedColumn<String>(
    'retrieval_settings_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contextClearedAtMeta = const VerificationMeta('contextClearedAt');
  @override
  late final GeneratedColumn<DateTime> contextClearedAt = GeneratedColumn<DateTime>(
    'context_cleared_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _memorySummaryMeta = const VerificationMeta('memorySummary');
  @override
  late final GeneratedColumn<String> memorySummary = GeneratedColumn<String>(
    'memory_summary',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _memorySummaryUpdatedAtMeta = const VerificationMeta('memorySummaryUpdatedAt');
  @override
  late final GeneratedColumn<DateTime> memorySummaryUpdatedAt = GeneratedColumn<DateTime>(
    'memory_summary_updated_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _memorySummaryUpToSequenceMeta = const VerificationMeta('memorySummaryUpToSequence');
  @override
  late final GeneratedColumn<int> memorySummaryUpToSequence = GeneratedColumn<int>(
    'memory_summary_up_to_sequence',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isPinnedMeta = const VerificationMeta('isPinned');
  @override
  late final GeneratedColumn<bool> isPinned = GeneratedColumn<bool>(
    'is_pinned',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_pinned" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    providerId,
    modelId,
    agentMode,
    retrievalSettingsJson,
    contextClearedAt,
    memorySummary,
    memorySummaryUpdatedAt,
    memorySummaryUpToSequence,
    isPinned,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_conversations';
  @override
  VerificationContext validateIntegrity(Insertable<AgentConversationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('provider_id')) {
      context.handle(_providerIdMeta, providerId.isAcceptableOrUnknown(data['provider_id']!, _providerIdMeta));
    }
    if (data.containsKey('model_id')) {
      context.handle(_modelIdMeta, modelId.isAcceptableOrUnknown(data['model_id']!, _modelIdMeta));
    }
    if (data.containsKey('agent_mode')) {
      context.handle(_agentModeMeta, agentMode.isAcceptableOrUnknown(data['agent_mode']!, _agentModeMeta));
    }
    if (data.containsKey('retrieval_settings_json')) {
      context.handle(
        _retrievalSettingsJsonMeta,
        retrievalSettingsJson.isAcceptableOrUnknown(data['retrieval_settings_json']!, _retrievalSettingsJsonMeta),
      );
    }
    if (data.containsKey('context_cleared_at')) {
      context.handle(_contextClearedAtMeta, contextClearedAt.isAcceptableOrUnknown(data['context_cleared_at']!, _contextClearedAtMeta));
    }
    if (data.containsKey('memory_summary')) {
      context.handle(_memorySummaryMeta, memorySummary.isAcceptableOrUnknown(data['memory_summary']!, _memorySummaryMeta));
    }
    if (data.containsKey('memory_summary_updated_at')) {
      context.handle(
        _memorySummaryUpdatedAtMeta,
        memorySummaryUpdatedAt.isAcceptableOrUnknown(data['memory_summary_updated_at']!, _memorySummaryUpdatedAtMeta),
      );
    }
    if (data.containsKey('memory_summary_up_to_sequence')) {
      context.handle(
        _memorySummaryUpToSequenceMeta,
        memorySummaryUpToSequence.isAcceptableOrUnknown(data['memory_summary_up_to_sequence']!, _memorySummaryUpToSequenceMeta),
      );
    }
    if (data.containsKey('is_pinned')) {
      context.handle(_isPinnedMeta, isPinned.isAcceptableOrUnknown(data['is_pinned']!, _isPinnedMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentConversationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentConversationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      providerId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}provider_id']),
      modelId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}model_id']),
      agentMode: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}agent_mode'])!,
      retrievalSettingsJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}retrieval_settings_json']),
      contextClearedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}context_cleared_at']),
      memorySummary: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}memory_summary']),
      memorySummaryUpdatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}memory_summary_updated_at']),
      memorySummaryUpToSequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}memory_summary_up_to_sequence'],
      ),
      isPinned: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_pinned'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $AgentConversationsTable createAlias(String alias) {
    return $AgentConversationsTable(attachedDatabase, alias);
  }
}

class AgentConversationRow extends DataClass implements Insertable<AgentConversationRow> {
  final String id;
  final String title;
  final String? providerId;
  final String? modelId;
  final String agentMode;

  /// Per-conversation scoped RAG retrieval settings JSON introduced in Schema v6.
  final String? retrievalSettingsJson;
  final DateTime? contextClearedAt;

  /// Persisted rolling summary of older turns aged out of the active window.
  final String? memorySummary;
  final DateTime? memorySummaryUpdatedAt;
  final int? memorySummaryUpToSequence;

  /// Whether this conversation is pinned to the top of the sidebar.
  final bool isPinned;
  final DateTime createdAt;
  final DateTime updatedAt;
  const AgentConversationRow({
    required this.id,
    required this.title,
    this.providerId,
    this.modelId,
    required this.agentMode,
    this.retrievalSettingsJson,
    this.contextClearedAt,
    this.memorySummary,
    this.memorySummaryUpdatedAt,
    this.memorySummaryUpToSequence,
    required this.isPinned,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || providerId != null) {
      map['provider_id'] = Variable<String>(providerId);
    }
    if (!nullToAbsent || modelId != null) {
      map['model_id'] = Variable<String>(modelId);
    }
    map['agent_mode'] = Variable<String>(agentMode);
    if (!nullToAbsent || retrievalSettingsJson != null) {
      map['retrieval_settings_json'] = Variable<String>(retrievalSettingsJson);
    }
    if (!nullToAbsent || contextClearedAt != null) {
      map['context_cleared_at'] = Variable<DateTime>(contextClearedAt);
    }
    if (!nullToAbsent || memorySummary != null) {
      map['memory_summary'] = Variable<String>(memorySummary);
    }
    if (!nullToAbsent || memorySummaryUpdatedAt != null) {
      map['memory_summary_updated_at'] = Variable<DateTime>(memorySummaryUpdatedAt);
    }
    if (!nullToAbsent || memorySummaryUpToSequence != null) {
      map['memory_summary_up_to_sequence'] = Variable<int>(memorySummaryUpToSequence);
    }
    map['is_pinned'] = Variable<bool>(isPinned);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AgentConversationsCompanion toCompanion(bool nullToAbsent) {
    return AgentConversationsCompanion(
      id: Value(id),
      title: Value(title),
      providerId: providerId == null && nullToAbsent ? const Value.absent() : Value(providerId),
      modelId: modelId == null && nullToAbsent ? const Value.absent() : Value(modelId),
      agentMode: Value(agentMode),
      retrievalSettingsJson: retrievalSettingsJson == null && nullToAbsent ? const Value.absent() : Value(retrievalSettingsJson),
      contextClearedAt: contextClearedAt == null && nullToAbsent ? const Value.absent() : Value(contextClearedAt),
      memorySummary: memorySummary == null && nullToAbsent ? const Value.absent() : Value(memorySummary),
      memorySummaryUpdatedAt: memorySummaryUpdatedAt == null && nullToAbsent ? const Value.absent() : Value(memorySummaryUpdatedAt),
      memorySummaryUpToSequence: memorySummaryUpToSequence == null && nullToAbsent
          ? const Value.absent()
          : Value(memorySummaryUpToSequence),
      isPinned: Value(isPinned),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AgentConversationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentConversationRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      providerId: serializer.fromJson<String?>(json['providerId']),
      modelId: serializer.fromJson<String?>(json['modelId']),
      agentMode: serializer.fromJson<String>(json['agentMode']),
      retrievalSettingsJson: serializer.fromJson<String?>(json['retrievalSettingsJson']),
      contextClearedAt: serializer.fromJson<DateTime?>(json['contextClearedAt']),
      memorySummary: serializer.fromJson<String?>(json['memorySummary']),
      memorySummaryUpdatedAt: serializer.fromJson<DateTime?>(json['memorySummaryUpdatedAt']),
      memorySummaryUpToSequence: serializer.fromJson<int?>(json['memorySummaryUpToSequence']),
      isPinned: serializer.fromJson<bool>(json['isPinned']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'providerId': serializer.toJson<String?>(providerId),
      'modelId': serializer.toJson<String?>(modelId),
      'agentMode': serializer.toJson<String>(agentMode),
      'retrievalSettingsJson': serializer.toJson<String?>(retrievalSettingsJson),
      'contextClearedAt': serializer.toJson<DateTime?>(contextClearedAt),
      'memorySummary': serializer.toJson<String?>(memorySummary),
      'memorySummaryUpdatedAt': serializer.toJson<DateTime?>(memorySummaryUpdatedAt),
      'memorySummaryUpToSequence': serializer.toJson<int?>(memorySummaryUpToSequence),
      'isPinned': serializer.toJson<bool>(isPinned),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AgentConversationRow copyWith({
    String? id,
    String? title,
    Value<String?> providerId = const Value.absent(),
    Value<String?> modelId = const Value.absent(),
    String? agentMode,
    Value<String?> retrievalSettingsJson = const Value.absent(),
    Value<DateTime?> contextClearedAt = const Value.absent(),
    Value<String?> memorySummary = const Value.absent(),
    Value<DateTime?> memorySummaryUpdatedAt = const Value.absent(),
    Value<int?> memorySummaryUpToSequence = const Value.absent(),
    bool? isPinned,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => AgentConversationRow(
    id: id ?? this.id,
    title: title ?? this.title,
    providerId: providerId.present ? providerId.value : this.providerId,
    modelId: modelId.present ? modelId.value : this.modelId,
    agentMode: agentMode ?? this.agentMode,
    retrievalSettingsJson: retrievalSettingsJson.present ? retrievalSettingsJson.value : this.retrievalSettingsJson,
    contextClearedAt: contextClearedAt.present ? contextClearedAt.value : this.contextClearedAt,
    memorySummary: memorySummary.present ? memorySummary.value : this.memorySummary,
    memorySummaryUpdatedAt: memorySummaryUpdatedAt.present ? memorySummaryUpdatedAt.value : this.memorySummaryUpdatedAt,
    memorySummaryUpToSequence: memorySummaryUpToSequence.present ? memorySummaryUpToSequence.value : this.memorySummaryUpToSequence,
    isPinned: isPinned ?? this.isPinned,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AgentConversationRow copyWithCompanion(AgentConversationsCompanion data) {
    return AgentConversationRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      providerId: data.providerId.present ? data.providerId.value : this.providerId,
      modelId: data.modelId.present ? data.modelId.value : this.modelId,
      agentMode: data.agentMode.present ? data.agentMode.value : this.agentMode,
      retrievalSettingsJson: data.retrievalSettingsJson.present ? data.retrievalSettingsJson.value : this.retrievalSettingsJson,
      contextClearedAt: data.contextClearedAt.present ? data.contextClearedAt.value : this.contextClearedAt,
      memorySummary: data.memorySummary.present ? data.memorySummary.value : this.memorySummary,
      memorySummaryUpdatedAt: data.memorySummaryUpdatedAt.present ? data.memorySummaryUpdatedAt.value : this.memorySummaryUpdatedAt,
      memorySummaryUpToSequence: data.memorySummaryUpToSequence.present
          ? data.memorySummaryUpToSequence.value
          : this.memorySummaryUpToSequence,
      isPinned: data.isPinned.present ? data.isPinned.value : this.isPinned,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentConversationRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('providerId: $providerId, ')
          ..write('modelId: $modelId, ')
          ..write('agentMode: $agentMode, ')
          ..write('retrievalSettingsJson: $retrievalSettingsJson, ')
          ..write('contextClearedAt: $contextClearedAt, ')
          ..write('memorySummary: $memorySummary, ')
          ..write('memorySummaryUpdatedAt: $memorySummaryUpdatedAt, ')
          ..write('memorySummaryUpToSequence: $memorySummaryUpToSequence, ')
          ..write('isPinned: $isPinned, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    providerId,
    modelId,
    agentMode,
    retrievalSettingsJson,
    contextClearedAt,
    memorySummary,
    memorySummaryUpdatedAt,
    memorySummaryUpToSequence,
    isPinned,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentConversationRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.providerId == this.providerId &&
          other.modelId == this.modelId &&
          other.agentMode == this.agentMode &&
          other.retrievalSettingsJson == this.retrievalSettingsJson &&
          other.contextClearedAt == this.contextClearedAt &&
          other.memorySummary == this.memorySummary &&
          other.memorySummaryUpdatedAt == this.memorySummaryUpdatedAt &&
          other.memorySummaryUpToSequence == this.memorySummaryUpToSequence &&
          other.isPinned == this.isPinned &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AgentConversationsCompanion extends UpdateCompanion<AgentConversationRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String?> providerId;
  final Value<String?> modelId;
  final Value<String> agentMode;
  final Value<String?> retrievalSettingsJson;
  final Value<DateTime?> contextClearedAt;
  final Value<String?> memorySummary;
  final Value<DateTime?> memorySummaryUpdatedAt;
  final Value<int?> memorySummaryUpToSequence;
  final Value<bool> isPinned;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const AgentConversationsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.providerId = const Value.absent(),
    this.modelId = const Value.absent(),
    this.agentMode = const Value.absent(),
    this.retrievalSettingsJson = const Value.absent(),
    this.contextClearedAt = const Value.absent(),
    this.memorySummary = const Value.absent(),
    this.memorySummaryUpdatedAt = const Value.absent(),
    this.memorySummaryUpToSequence = const Value.absent(),
    this.isPinned = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentConversationsCompanion.insert({
    required String id,
    required String title,
    this.providerId = const Value.absent(),
    this.modelId = const Value.absent(),
    this.agentMode = const Value.absent(),
    this.retrievalSettingsJson = const Value.absent(),
    this.contextClearedAt = const Value.absent(),
    this.memorySummary = const Value.absent(),
    this.memorySummaryUpdatedAt = const Value.absent(),
    this.memorySummaryUpToSequence = const Value.absent(),
    this.isPinned = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<AgentConversationRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? providerId,
    Expression<String>? modelId,
    Expression<String>? agentMode,
    Expression<String>? retrievalSettingsJson,
    Expression<DateTime>? contextClearedAt,
    Expression<String>? memorySummary,
    Expression<DateTime>? memorySummaryUpdatedAt,
    Expression<int>? memorySummaryUpToSequence,
    Expression<bool>? isPinned,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (providerId != null) 'provider_id': providerId,
      if (modelId != null) 'model_id': modelId,
      if (agentMode != null) 'agent_mode': agentMode,
      if (retrievalSettingsJson != null) 'retrieval_settings_json': retrievalSettingsJson,
      if (contextClearedAt != null) 'context_cleared_at': contextClearedAt,
      if (memorySummary != null) 'memory_summary': memorySummary,
      if (memorySummaryUpdatedAt != null) 'memory_summary_updated_at': memorySummaryUpdatedAt,
      if (memorySummaryUpToSequence != null) 'memory_summary_up_to_sequence': memorySummaryUpToSequence,
      if (isPinned != null) 'is_pinned': isPinned,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentConversationsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String?>? providerId,
    Value<String?>? modelId,
    Value<String>? agentMode,
    Value<String?>? retrievalSettingsJson,
    Value<DateTime?>? contextClearedAt,
    Value<String?>? memorySummary,
    Value<DateTime?>? memorySummaryUpdatedAt,
    Value<int?>? memorySummaryUpToSequence,
    Value<bool>? isPinned,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return AgentConversationsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      providerId: providerId ?? this.providerId,
      modelId: modelId ?? this.modelId,
      agentMode: agentMode ?? this.agentMode,
      retrievalSettingsJson: retrievalSettingsJson ?? this.retrievalSettingsJson,
      contextClearedAt: contextClearedAt ?? this.contextClearedAt,
      memorySummary: memorySummary ?? this.memorySummary,
      memorySummaryUpdatedAt: memorySummaryUpdatedAt ?? this.memorySummaryUpdatedAt,
      memorySummaryUpToSequence: memorySummaryUpToSequence ?? this.memorySummaryUpToSequence,
      isPinned: isPinned ?? this.isPinned,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (providerId.present) {
      map['provider_id'] = Variable<String>(providerId.value);
    }
    if (modelId.present) {
      map['model_id'] = Variable<String>(modelId.value);
    }
    if (agentMode.present) {
      map['agent_mode'] = Variable<String>(agentMode.value);
    }
    if (retrievalSettingsJson.present) {
      map['retrieval_settings_json'] = Variable<String>(retrievalSettingsJson.value);
    }
    if (contextClearedAt.present) {
      map['context_cleared_at'] = Variable<DateTime>(contextClearedAt.value);
    }
    if (memorySummary.present) {
      map['memory_summary'] = Variable<String>(memorySummary.value);
    }
    if (memorySummaryUpdatedAt.present) {
      map['memory_summary_updated_at'] = Variable<DateTime>(memorySummaryUpdatedAt.value);
    }
    if (memorySummaryUpToSequence.present) {
      map['memory_summary_up_to_sequence'] = Variable<int>(memorySummaryUpToSequence.value);
    }
    if (isPinned.present) {
      map['is_pinned'] = Variable<bool>(isPinned.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentConversationsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('providerId: $providerId, ')
          ..write('modelId: $modelId, ')
          ..write('agentMode: $agentMode, ')
          ..write('retrievalSettingsJson: $retrievalSettingsJson, ')
          ..write('contextClearedAt: $contextClearedAt, ')
          ..write('memorySummary: $memorySummary, ')
          ..write('memorySummaryUpdatedAt: $memorySummaryUpdatedAt, ')
          ..write('memorySummaryUpToSequence: $memorySummaryUpToSequence, ')
          ..write('isPinned: $isPinned, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentMessagesTable extends AgentMessages with TableInfo<$AgentMessagesTable, AgentMessageRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentMessagesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta('conversationId');
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES agent_conversations (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sequenceNumberMeta = const VerificationMeta('sequenceNumber');
  @override
  late final GeneratedColumn<int> sequenceNumber = GeneratedColumn<int>(
    'sequence_number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _parentMessageIdMeta = const VerificationMeta('parentMessageId');
  @override
  late final GeneratedColumn<String> parentMessageId = GeneratedColumn<String>(
    'parent_message_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _branchLabelMeta = const VerificationMeta('branchLabel');
  @override
  late final GeneratedColumn<String> branchLabel = GeneratedColumn<String>(
    'branch_label',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _tokenUsageMetadataMeta = const VerificationMeta('tokenUsageMetadata');
  @override
  late final GeneratedColumn<String> tokenUsageMetadata = GeneratedColumn<String>(
    'token_usage_metadata',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _toolActivityJsonMeta = const VerificationMeta('toolActivityJson');
  @override
  late final GeneratedColumn<String> toolActivityJson = GeneratedColumn<String>(
    'tool_activity_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _isErrorMeta = const VerificationMeta('isError');
  @override
  late final GeneratedColumn<bool> isError = GeneratedColumn<bool>(
    'is_error',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_error" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    role,
    content,
    createdAt,
    sequenceNumber,
    parentMessageId,
    branchLabel,
    tokenUsageMetadata,
    toolActivityJson,
    isError,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_messages';
  @override
  VerificationContext validateIntegrity(Insertable<AgentMessageRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('conversation_id')) {
      context.handle(_conversationIdMeta, conversationId.isAcceptableOrUnknown(data['conversation_id']!, _conversationIdMeta));
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('role')) {
      context.handle(_roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta, content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('sequence_number')) {
      context.handle(_sequenceNumberMeta, sequenceNumber.isAcceptableOrUnknown(data['sequence_number']!, _sequenceNumberMeta));
    }
    if (data.containsKey('parent_message_id')) {
      context.handle(_parentMessageIdMeta, parentMessageId.isAcceptableOrUnknown(data['parent_message_id']!, _parentMessageIdMeta));
    }
    if (data.containsKey('branch_label')) {
      context.handle(_branchLabelMeta, branchLabel.isAcceptableOrUnknown(data['branch_label']!, _branchLabelMeta));
    }
    if (data.containsKey('token_usage_metadata')) {
      context.handle(
        _tokenUsageMetadataMeta,
        tokenUsageMetadata.isAcceptableOrUnknown(data['token_usage_metadata']!, _tokenUsageMetadataMeta),
      );
    }
    if (data.containsKey('tool_activity_json')) {
      context.handle(_toolActivityJsonMeta, toolActivityJson.isAcceptableOrUnknown(data['tool_activity_json']!, _toolActivityJsonMeta));
    }
    if (data.containsKey('is_error')) {
      context.handle(_isErrorMeta, isError.isAcceptableOrUnknown(data['is_error']!, _isErrorMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentMessageRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentMessageRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      conversationId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}conversation_id'])!,
      role: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      content: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      sequenceNumber: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}sequence_number'])!,
      parentMessageId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}parent_message_id']),
      branchLabel: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}branch_label']),
      tokenUsageMetadata: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}token_usage_metadata']),
      toolActivityJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}tool_activity_json']),
      isError: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_error'])!,
    );
  }

  @override
  $AgentMessagesTable createAlias(String alias) {
    return $AgentMessagesTable(attachedDatabase, alias);
  }
}

class AgentMessageRow extends DataClass implements Insertable<AgentMessageRow> {
  final String id;
  final String conversationId;
  final String role;
  final String content;
  final DateTime createdAt;

  /// Monotonic per-conversation ordering tie-breaker introduced in Schema v7.
  final int sequenceNumber;

  /// Nullable parent message ID enabling conversation branching on edit/regenerate.
  final String? parentMessageId;

  /// Optional human-readable branch label.
  final String? branchLabel;
  final String? tokenUsageMetadata;

  /// Persisted JSON array of [AgentToolActivityRecord] steps introduced in Schema v6.
  final String? toolActivityJson;
  final bool isError;
  const AgentMessageRow({
    required this.id,
    required this.conversationId,
    required this.role,
    required this.content,
    required this.createdAt,
    required this.sequenceNumber,
    this.parentMessageId,
    this.branchLabel,
    this.tokenUsageMetadata,
    this.toolActivityJson,
    required this.isError,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['role'] = Variable<String>(role);
    map['content'] = Variable<String>(content);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['sequence_number'] = Variable<int>(sequenceNumber);
    if (!nullToAbsent || parentMessageId != null) {
      map['parent_message_id'] = Variable<String>(parentMessageId);
    }
    if (!nullToAbsent || branchLabel != null) {
      map['branch_label'] = Variable<String>(branchLabel);
    }
    if (!nullToAbsent || tokenUsageMetadata != null) {
      map['token_usage_metadata'] = Variable<String>(tokenUsageMetadata);
    }
    if (!nullToAbsent || toolActivityJson != null) {
      map['tool_activity_json'] = Variable<String>(toolActivityJson);
    }
    map['is_error'] = Variable<bool>(isError);
    return map;
  }

  AgentMessagesCompanion toCompanion(bool nullToAbsent) {
    return AgentMessagesCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      role: Value(role),
      content: Value(content),
      createdAt: Value(createdAt),
      sequenceNumber: Value(sequenceNumber),
      parentMessageId: parentMessageId == null && nullToAbsent ? const Value.absent() : Value(parentMessageId),
      branchLabel: branchLabel == null && nullToAbsent ? const Value.absent() : Value(branchLabel),
      tokenUsageMetadata: tokenUsageMetadata == null && nullToAbsent ? const Value.absent() : Value(tokenUsageMetadata),
      toolActivityJson: toolActivityJson == null && nullToAbsent ? const Value.absent() : Value(toolActivityJson),
      isError: Value(isError),
    );
  }

  factory AgentMessageRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentMessageRow(
      id: serializer.fromJson<String>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      role: serializer.fromJson<String>(json['role']),
      content: serializer.fromJson<String>(json['content']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      sequenceNumber: serializer.fromJson<int>(json['sequenceNumber']),
      parentMessageId: serializer.fromJson<String?>(json['parentMessageId']),
      branchLabel: serializer.fromJson<String?>(json['branchLabel']),
      tokenUsageMetadata: serializer.fromJson<String?>(json['tokenUsageMetadata']),
      toolActivityJson: serializer.fromJson<String?>(json['toolActivityJson']),
      isError: serializer.fromJson<bool>(json['isError']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'role': serializer.toJson<String>(role),
      'content': serializer.toJson<String>(content),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'sequenceNumber': serializer.toJson<int>(sequenceNumber),
      'parentMessageId': serializer.toJson<String?>(parentMessageId),
      'branchLabel': serializer.toJson<String?>(branchLabel),
      'tokenUsageMetadata': serializer.toJson<String?>(tokenUsageMetadata),
      'toolActivityJson': serializer.toJson<String?>(toolActivityJson),
      'isError': serializer.toJson<bool>(isError),
    };
  }

  AgentMessageRow copyWith({
    String? id,
    String? conversationId,
    String? role,
    String? content,
    DateTime? createdAt,
    int? sequenceNumber,
    Value<String?> parentMessageId = const Value.absent(),
    Value<String?> branchLabel = const Value.absent(),
    Value<String?> tokenUsageMetadata = const Value.absent(),
    Value<String?> toolActivityJson = const Value.absent(),
    bool? isError,
  }) => AgentMessageRow(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    role: role ?? this.role,
    content: content ?? this.content,
    createdAt: createdAt ?? this.createdAt,
    sequenceNumber: sequenceNumber ?? this.sequenceNumber,
    parentMessageId: parentMessageId.present ? parentMessageId.value : this.parentMessageId,
    branchLabel: branchLabel.present ? branchLabel.value : this.branchLabel,
    tokenUsageMetadata: tokenUsageMetadata.present ? tokenUsageMetadata.value : this.tokenUsageMetadata,
    toolActivityJson: toolActivityJson.present ? toolActivityJson.value : this.toolActivityJson,
    isError: isError ?? this.isError,
  );
  AgentMessageRow copyWithCompanion(AgentMessagesCompanion data) {
    return AgentMessageRow(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present ? data.conversationId.value : this.conversationId,
      role: data.role.present ? data.role.value : this.role,
      content: data.content.present ? data.content.value : this.content,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      sequenceNumber: data.sequenceNumber.present ? data.sequenceNumber.value : this.sequenceNumber,
      parentMessageId: data.parentMessageId.present ? data.parentMessageId.value : this.parentMessageId,
      branchLabel: data.branchLabel.present ? data.branchLabel.value : this.branchLabel,
      tokenUsageMetadata: data.tokenUsageMetadata.present ? data.tokenUsageMetadata.value : this.tokenUsageMetadata,
      toolActivityJson: data.toolActivityJson.present ? data.toolActivityJson.value : this.toolActivityJson,
      isError: data.isError.present ? data.isError.value : this.isError,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentMessageRow(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt, ')
          ..write('sequenceNumber: $sequenceNumber, ')
          ..write('parentMessageId: $parentMessageId, ')
          ..write('branchLabel: $branchLabel, ')
          ..write('tokenUsageMetadata: $tokenUsageMetadata, ')
          ..write('toolActivityJson: $toolActivityJson, ')
          ..write('isError: $isError')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    role,
    content,
    createdAt,
    sequenceNumber,
    parentMessageId,
    branchLabel,
    tokenUsageMetadata,
    toolActivityJson,
    isError,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentMessageRow &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.role == this.role &&
          other.content == this.content &&
          other.createdAt == this.createdAt &&
          other.sequenceNumber == this.sequenceNumber &&
          other.parentMessageId == this.parentMessageId &&
          other.branchLabel == this.branchLabel &&
          other.tokenUsageMetadata == this.tokenUsageMetadata &&
          other.toolActivityJson == this.toolActivityJson &&
          other.isError == this.isError);
}

class AgentMessagesCompanion extends UpdateCompanion<AgentMessageRow> {
  final Value<String> id;
  final Value<String> conversationId;
  final Value<String> role;
  final Value<String> content;
  final Value<DateTime> createdAt;
  final Value<int> sequenceNumber;
  final Value<String?> parentMessageId;
  final Value<String?> branchLabel;
  final Value<String?> tokenUsageMetadata;
  final Value<String?> toolActivityJson;
  final Value<bool> isError;
  final Value<int> rowid;
  const AgentMessagesCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.role = const Value.absent(),
    this.content = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.sequenceNumber = const Value.absent(),
    this.parentMessageId = const Value.absent(),
    this.branchLabel = const Value.absent(),
    this.tokenUsageMetadata = const Value.absent(),
    this.toolActivityJson = const Value.absent(),
    this.isError = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentMessagesCompanion.insert({
    required String id,
    required String conversationId,
    required String role,
    required String content,
    required DateTime createdAt,
    this.sequenceNumber = const Value.absent(),
    this.parentMessageId = const Value.absent(),
    this.branchLabel = const Value.absent(),
    this.tokenUsageMetadata = const Value.absent(),
    this.toolActivityJson = const Value.absent(),
    this.isError = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       conversationId = Value(conversationId),
       role = Value(role),
       content = Value(content),
       createdAt = Value(createdAt);
  static Insertable<AgentMessageRow> custom({
    Expression<String>? id,
    Expression<String>? conversationId,
    Expression<String>? role,
    Expression<String>? content,
    Expression<DateTime>? createdAt,
    Expression<int>? sequenceNumber,
    Expression<String>? parentMessageId,
    Expression<String>? branchLabel,
    Expression<String>? tokenUsageMetadata,
    Expression<String>? toolActivityJson,
    Expression<bool>? isError,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (role != null) 'role': role,
      if (content != null) 'content': content,
      if (createdAt != null) 'created_at': createdAt,
      if (sequenceNumber != null) 'sequence_number': sequenceNumber,
      if (parentMessageId != null) 'parent_message_id': parentMessageId,
      if (branchLabel != null) 'branch_label': branchLabel,
      if (tokenUsageMetadata != null) 'token_usage_metadata': tokenUsageMetadata,
      if (toolActivityJson != null) 'tool_activity_json': toolActivityJson,
      if (isError != null) 'is_error': isError,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentMessagesCompanion copyWith({
    Value<String>? id,
    Value<String>? conversationId,
    Value<String>? role,
    Value<String>? content,
    Value<DateTime>? createdAt,
    Value<int>? sequenceNumber,
    Value<String?>? parentMessageId,
    Value<String?>? branchLabel,
    Value<String?>? tokenUsageMetadata,
    Value<String?>? toolActivityJson,
    Value<bool>? isError,
    Value<int>? rowid,
  }) {
    return AgentMessagesCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      role: role ?? this.role,
      content: content ?? this.content,
      createdAt: createdAt ?? this.createdAt,
      sequenceNumber: sequenceNumber ?? this.sequenceNumber,
      parentMessageId: parentMessageId ?? this.parentMessageId,
      branchLabel: branchLabel ?? this.branchLabel,
      tokenUsageMetadata: tokenUsageMetadata ?? this.tokenUsageMetadata,
      toolActivityJson: toolActivityJson ?? this.toolActivityJson,
      isError: isError ?? this.isError,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (sequenceNumber.present) {
      map['sequence_number'] = Variable<int>(sequenceNumber.value);
    }
    if (parentMessageId.present) {
      map['parent_message_id'] = Variable<String>(parentMessageId.value);
    }
    if (branchLabel.present) {
      map['branch_label'] = Variable<String>(branchLabel.value);
    }
    if (tokenUsageMetadata.present) {
      map['token_usage_metadata'] = Variable<String>(tokenUsageMetadata.value);
    }
    if (toolActivityJson.present) {
      map['tool_activity_json'] = Variable<String>(toolActivityJson.value);
    }
    if (isError.present) {
      map['is_error'] = Variable<bool>(isError.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentMessagesCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('role: $role, ')
          ..write('content: $content, ')
          ..write('createdAt: $createdAt, ')
          ..write('sequenceNumber: $sequenceNumber, ')
          ..write('parentMessageId: $parentMessageId, ')
          ..write('branchLabel: $branchLabel, ')
          ..write('tokenUsageMetadata: $tokenUsageMetadata, ')
          ..write('toolActivityJson: $toolActivityJson, ')
          ..write('isError: $isError, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentCitationsTable extends AgentCitations with TableInfo<$AgentCitationsTable, AgentCitationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentCitationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _messageIdMeta = const VerificationMeta('messageId');
  @override
  late final GeneratedColumn<String> messageId = GeneratedColumn<String>(
    'message_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES agent_messages (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _chunkIdMeta = const VerificationMeta('chunkId');
  @override
  late final GeneratedColumn<String> chunkId = GeneratedColumn<String>(
    'chunk_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES document_chunks (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _citationOrderMeta = const VerificationMeta('citationOrder');
  @override
  late final GeneratedColumn<int> citationOrder = GeneratedColumn<int>(
    'citation_order',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, messageId, documentId, chunkId, citationOrder];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_citations';
  @override
  VerificationContext validateIntegrity(Insertable<AgentCitationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('message_id')) {
      context.handle(_messageIdMeta, messageId.isAcceptableOrUnknown(data['message_id']!, _messageIdMeta));
    } else if (isInserting) {
      context.missing(_messageIdMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('chunk_id')) {
      context.handle(_chunkIdMeta, chunkId.isAcceptableOrUnknown(data['chunk_id']!, _chunkIdMeta));
    } else if (isInserting) {
      context.missing(_chunkIdMeta);
    }
    if (data.containsKey('citation_order')) {
      context.handle(_citationOrderMeta, citationOrder.isAcceptableOrUnknown(data['citation_order']!, _citationOrderMeta));
    } else if (isInserting) {
      context.missing(_citationOrderMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentCitationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentCitationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      messageId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}message_id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      chunkId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}chunk_id'])!,
      citationOrder: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}citation_order'])!,
    );
  }

  @override
  $AgentCitationsTable createAlias(String alias) {
    return $AgentCitationsTable(attachedDatabase, alias);
  }
}

class AgentCitationRow extends DataClass implements Insertable<AgentCitationRow> {
  final String id;
  final String messageId;
  final String documentId;
  final String chunkId;
  final int citationOrder;
  const AgentCitationRow({
    required this.id,
    required this.messageId,
    required this.documentId,
    required this.chunkId,
    required this.citationOrder,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['message_id'] = Variable<String>(messageId);
    map['document_id'] = Variable<String>(documentId);
    map['chunk_id'] = Variable<String>(chunkId);
    map['citation_order'] = Variable<int>(citationOrder);
    return map;
  }

  AgentCitationsCompanion toCompanion(bool nullToAbsent) {
    return AgentCitationsCompanion(
      id: Value(id),
      messageId: Value(messageId),
      documentId: Value(documentId),
      chunkId: Value(chunkId),
      citationOrder: Value(citationOrder),
    );
  }

  factory AgentCitationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentCitationRow(
      id: serializer.fromJson<String>(json['id']),
      messageId: serializer.fromJson<String>(json['messageId']),
      documentId: serializer.fromJson<String>(json['documentId']),
      chunkId: serializer.fromJson<String>(json['chunkId']),
      citationOrder: serializer.fromJson<int>(json['citationOrder']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'messageId': serializer.toJson<String>(messageId),
      'documentId': serializer.toJson<String>(documentId),
      'chunkId': serializer.toJson<String>(chunkId),
      'citationOrder': serializer.toJson<int>(citationOrder),
    };
  }

  AgentCitationRow copyWith({String? id, String? messageId, String? documentId, String? chunkId, int? citationOrder}) => AgentCitationRow(
    id: id ?? this.id,
    messageId: messageId ?? this.messageId,
    documentId: documentId ?? this.documentId,
    chunkId: chunkId ?? this.chunkId,
    citationOrder: citationOrder ?? this.citationOrder,
  );
  AgentCitationRow copyWithCompanion(AgentCitationsCompanion data) {
    return AgentCitationRow(
      id: data.id.present ? data.id.value : this.id,
      messageId: data.messageId.present ? data.messageId.value : this.messageId,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      chunkId: data.chunkId.present ? data.chunkId.value : this.chunkId,
      citationOrder: data.citationOrder.present ? data.citationOrder.value : this.citationOrder,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentCitationRow(')
          ..write('id: $id, ')
          ..write('messageId: $messageId, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('citationOrder: $citationOrder')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, messageId, documentId, chunkId, citationOrder);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentCitationRow &&
          other.id == this.id &&
          other.messageId == this.messageId &&
          other.documentId == this.documentId &&
          other.chunkId == this.chunkId &&
          other.citationOrder == this.citationOrder);
}

class AgentCitationsCompanion extends UpdateCompanion<AgentCitationRow> {
  final Value<String> id;
  final Value<String> messageId;
  final Value<String> documentId;
  final Value<String> chunkId;
  final Value<int> citationOrder;
  final Value<int> rowid;
  const AgentCitationsCompanion({
    this.id = const Value.absent(),
    this.messageId = const Value.absent(),
    this.documentId = const Value.absent(),
    this.chunkId = const Value.absent(),
    this.citationOrder = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentCitationsCompanion.insert({
    required String id,
    required String messageId,
    required String documentId,
    required String chunkId,
    required int citationOrder,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       messageId = Value(messageId),
       documentId = Value(documentId),
       chunkId = Value(chunkId),
       citationOrder = Value(citationOrder);
  static Insertable<AgentCitationRow> custom({
    Expression<String>? id,
    Expression<String>? messageId,
    Expression<String>? documentId,
    Expression<String>? chunkId,
    Expression<int>? citationOrder,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (messageId != null) 'message_id': messageId,
      if (documentId != null) 'document_id': documentId,
      if (chunkId != null) 'chunk_id': chunkId,
      if (citationOrder != null) 'citation_order': citationOrder,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentCitationsCompanion copyWith({
    Value<String>? id,
    Value<String>? messageId,
    Value<String>? documentId,
    Value<String>? chunkId,
    Value<int>? citationOrder,
    Value<int>? rowid,
  }) {
    return AgentCitationsCompanion(
      id: id ?? this.id,
      messageId: messageId ?? this.messageId,
      documentId: documentId ?? this.documentId,
      chunkId: chunkId ?? this.chunkId,
      citationOrder: citationOrder ?? this.citationOrder,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (messageId.present) {
      map['message_id'] = Variable<String>(messageId.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (chunkId.present) {
      map['chunk_id'] = Variable<String>(chunkId.value);
    }
    if (citationOrder.present) {
      map['citation_order'] = Variable<int>(citationOrder.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentCitationsCompanion(')
          ..write('id: $id, ')
          ..write('messageId: $messageId, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('citationOrder: $citationOrder, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ModelDownloadTasksTable extends ModelDownloadTasks with TableInfo<$ModelDownloadTasksTable, ModelDownloadTaskRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ModelDownloadTasksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta('displayName');
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _roleMeta = const VerificationMeta('role');
  @override
  late final GeneratedColumn<String> role = GeneratedColumn<String>(
    'role',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _formatMeta = const VerificationMeta('format');
  @override
  late final GeneratedColumn<String> format = GeneratedColumn<String>(
    'format',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceUrlMeta = const VerificationMeta('sourceUrl');
  @override
  late final GeneratedColumn<String> sourceUrl = GeneratedColumn<String>(
    'source_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _destinationPathMeta = const VerificationMeta('destinationPath');
  @override
  late final GeneratedColumn<String> destinationPath = GeneratedColumn<String>(
    'destination_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _expectedSha256Meta = const VerificationMeta('expectedSha256');
  @override
  late final GeneratedColumn<String> expectedSha256 = GeneratedColumn<String>(
    'expected_sha256',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _downloadedBytesMeta = const VerificationMeta('downloadedBytes');
  @override
  late final GeneratedColumn<int> downloadedBytes = GeneratedColumn<int>(
    'downloaded_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _totalBytesMeta = const VerificationMeta('totalBytes');
  @override
  late final GeneratedColumn<int> totalBytes = GeneratedColumn<int>(
    'total_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('idle'),
  );
  static const VerificationMeta _errorMessageMeta = const VerificationMeta('errorMessage');
  @override
  late final GeneratedColumn<String> errorMessage = GeneratedColumn<String>(
    'error_message',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    displayName,
    role,
    format,
    sourceUrl,
    destinationPath,
    expectedSha256,
    downloadedBytes,
    totalBytes,
    status,
    errorMessage,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'model_download_tasks';
  @override
  VerificationContext validateIntegrity(Insertable<ModelDownloadTaskRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(_displayNameMeta, displayName.isAcceptableOrUnknown(data['display_name']!, _displayNameMeta));
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('role')) {
      context.handle(_roleMeta, role.isAcceptableOrUnknown(data['role']!, _roleMeta));
    } else if (isInserting) {
      context.missing(_roleMeta);
    }
    if (data.containsKey('format')) {
      context.handle(_formatMeta, format.isAcceptableOrUnknown(data['format']!, _formatMeta));
    } else if (isInserting) {
      context.missing(_formatMeta);
    }
    if (data.containsKey('source_url')) {
      context.handle(_sourceUrlMeta, sourceUrl.isAcceptableOrUnknown(data['source_url']!, _sourceUrlMeta));
    } else if (isInserting) {
      context.missing(_sourceUrlMeta);
    }
    if (data.containsKey('destination_path')) {
      context.handle(_destinationPathMeta, destinationPath.isAcceptableOrUnknown(data['destination_path']!, _destinationPathMeta));
    } else if (isInserting) {
      context.missing(_destinationPathMeta);
    }
    if (data.containsKey('expected_sha256')) {
      context.handle(_expectedSha256Meta, expectedSha256.isAcceptableOrUnknown(data['expected_sha256']!, _expectedSha256Meta));
    }
    if (data.containsKey('downloaded_bytes')) {
      context.handle(_downloadedBytesMeta, downloadedBytes.isAcceptableOrUnknown(data['downloaded_bytes']!, _downloadedBytesMeta));
    }
    if (data.containsKey('total_bytes')) {
      context.handle(_totalBytesMeta, totalBytes.isAcceptableOrUnknown(data['total_bytes']!, _totalBytesMeta));
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    }
    if (data.containsKey('error_message')) {
      context.handle(_errorMessageMeta, errorMessage.isAcceptableOrUnknown(data['error_message']!, _errorMessageMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ModelDownloadTaskRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ModelDownloadTaskRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      displayName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}display_name'])!,
      role: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}role'])!,
      format: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}format'])!,
      sourceUrl: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}source_url'])!,
      destinationPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}destination_path'])!,
      expectedSha256: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}expected_sha256']),
      downloadedBytes: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}downloaded_bytes'])!,
      totalBytes: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}total_bytes'])!,
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      errorMessage: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}error_message']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $ModelDownloadTasksTable createAlias(String alias) {
    return $ModelDownloadTasksTable(attachedDatabase, alias);
  }
}

class ModelDownloadTaskRow extends DataClass implements Insertable<ModelDownloadTaskRow> {
  final String id;
  final String displayName;
  final String role;
  final String format;
  final String sourceUrl;
  final String destinationPath;
  final String? expectedSha256;
  final int downloadedBytes;
  final int totalBytes;
  final String status;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;
  const ModelDownloadTaskRow({
    required this.id,
    required this.displayName,
    required this.role,
    required this.format,
    required this.sourceUrl,
    required this.destinationPath,
    this.expectedSha256,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.status,
    this.errorMessage,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['display_name'] = Variable<String>(displayName);
    map['role'] = Variable<String>(role);
    map['format'] = Variable<String>(format);
    map['source_url'] = Variable<String>(sourceUrl);
    map['destination_path'] = Variable<String>(destinationPath);
    if (!nullToAbsent || expectedSha256 != null) {
      map['expected_sha256'] = Variable<String>(expectedSha256);
    }
    map['downloaded_bytes'] = Variable<int>(downloadedBytes);
    map['total_bytes'] = Variable<int>(totalBytes);
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || errorMessage != null) {
      map['error_message'] = Variable<String>(errorMessage);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ModelDownloadTasksCompanion toCompanion(bool nullToAbsent) {
    return ModelDownloadTasksCompanion(
      id: Value(id),
      displayName: Value(displayName),
      role: Value(role),
      format: Value(format),
      sourceUrl: Value(sourceUrl),
      destinationPath: Value(destinationPath),
      expectedSha256: expectedSha256 == null && nullToAbsent ? const Value.absent() : Value(expectedSha256),
      downloadedBytes: Value(downloadedBytes),
      totalBytes: Value(totalBytes),
      status: Value(status),
      errorMessage: errorMessage == null && nullToAbsent ? const Value.absent() : Value(errorMessage),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ModelDownloadTaskRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ModelDownloadTaskRow(
      id: serializer.fromJson<String>(json['id']),
      displayName: serializer.fromJson<String>(json['displayName']),
      role: serializer.fromJson<String>(json['role']),
      format: serializer.fromJson<String>(json['format']),
      sourceUrl: serializer.fromJson<String>(json['sourceUrl']),
      destinationPath: serializer.fromJson<String>(json['destinationPath']),
      expectedSha256: serializer.fromJson<String?>(json['expectedSha256']),
      downloadedBytes: serializer.fromJson<int>(json['downloadedBytes']),
      totalBytes: serializer.fromJson<int>(json['totalBytes']),
      status: serializer.fromJson<String>(json['status']),
      errorMessage: serializer.fromJson<String?>(json['errorMessage']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'displayName': serializer.toJson<String>(displayName),
      'role': serializer.toJson<String>(role),
      'format': serializer.toJson<String>(format),
      'sourceUrl': serializer.toJson<String>(sourceUrl),
      'destinationPath': serializer.toJson<String>(destinationPath),
      'expectedSha256': serializer.toJson<String?>(expectedSha256),
      'downloadedBytes': serializer.toJson<int>(downloadedBytes),
      'totalBytes': serializer.toJson<int>(totalBytes),
      'status': serializer.toJson<String>(status),
      'errorMessage': serializer.toJson<String?>(errorMessage),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ModelDownloadTaskRow copyWith({
    String? id,
    String? displayName,
    String? role,
    String? format,
    String? sourceUrl,
    String? destinationPath,
    Value<String?> expectedSha256 = const Value.absent(),
    int? downloadedBytes,
    int? totalBytes,
    String? status,
    Value<String?> errorMessage = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => ModelDownloadTaskRow(
    id: id ?? this.id,
    displayName: displayName ?? this.displayName,
    role: role ?? this.role,
    format: format ?? this.format,
    sourceUrl: sourceUrl ?? this.sourceUrl,
    destinationPath: destinationPath ?? this.destinationPath,
    expectedSha256: expectedSha256.present ? expectedSha256.value : this.expectedSha256,
    downloadedBytes: downloadedBytes ?? this.downloadedBytes,
    totalBytes: totalBytes ?? this.totalBytes,
    status: status ?? this.status,
    errorMessage: errorMessage.present ? errorMessage.value : this.errorMessage,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ModelDownloadTaskRow copyWithCompanion(ModelDownloadTasksCompanion data) {
    return ModelDownloadTaskRow(
      id: data.id.present ? data.id.value : this.id,
      displayName: data.displayName.present ? data.displayName.value : this.displayName,
      role: data.role.present ? data.role.value : this.role,
      format: data.format.present ? data.format.value : this.format,
      sourceUrl: data.sourceUrl.present ? data.sourceUrl.value : this.sourceUrl,
      destinationPath: data.destinationPath.present ? data.destinationPath.value : this.destinationPath,
      expectedSha256: data.expectedSha256.present ? data.expectedSha256.value : this.expectedSha256,
      downloadedBytes: data.downloadedBytes.present ? data.downloadedBytes.value : this.downloadedBytes,
      totalBytes: data.totalBytes.present ? data.totalBytes.value : this.totalBytes,
      status: data.status.present ? data.status.value : this.status,
      errorMessage: data.errorMessage.present ? data.errorMessage.value : this.errorMessage,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ModelDownloadTaskRow(')
          ..write('id: $id, ')
          ..write('displayName: $displayName, ')
          ..write('role: $role, ')
          ..write('format: $format, ')
          ..write('sourceUrl: $sourceUrl, ')
          ..write('destinationPath: $destinationPath, ')
          ..write('expectedSha256: $expectedSha256, ')
          ..write('downloadedBytes: $downloadedBytes, ')
          ..write('totalBytes: $totalBytes, ')
          ..write('status: $status, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    displayName,
    role,
    format,
    sourceUrl,
    destinationPath,
    expectedSha256,
    downloadedBytes,
    totalBytes,
    status,
    errorMessage,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ModelDownloadTaskRow &&
          other.id == this.id &&
          other.displayName == this.displayName &&
          other.role == this.role &&
          other.format == this.format &&
          other.sourceUrl == this.sourceUrl &&
          other.destinationPath == this.destinationPath &&
          other.expectedSha256 == this.expectedSha256 &&
          other.downloadedBytes == this.downloadedBytes &&
          other.totalBytes == this.totalBytes &&
          other.status == this.status &&
          other.errorMessage == this.errorMessage &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ModelDownloadTasksCompanion extends UpdateCompanion<ModelDownloadTaskRow> {
  final Value<String> id;
  final Value<String> displayName;
  final Value<String> role;
  final Value<String> format;
  final Value<String> sourceUrl;
  final Value<String> destinationPath;
  final Value<String?> expectedSha256;
  final Value<int> downloadedBytes;
  final Value<int> totalBytes;
  final Value<String> status;
  final Value<String?> errorMessage;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ModelDownloadTasksCompanion({
    this.id = const Value.absent(),
    this.displayName = const Value.absent(),
    this.role = const Value.absent(),
    this.format = const Value.absent(),
    this.sourceUrl = const Value.absent(),
    this.destinationPath = const Value.absent(),
    this.expectedSha256 = const Value.absent(),
    this.downloadedBytes = const Value.absent(),
    this.totalBytes = const Value.absent(),
    this.status = const Value.absent(),
    this.errorMessage = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ModelDownloadTasksCompanion.insert({
    required String id,
    required String displayName,
    required String role,
    required String format,
    required String sourceUrl,
    required String destinationPath,
    this.expectedSha256 = const Value.absent(),
    this.downloadedBytes = const Value.absent(),
    this.totalBytes = const Value.absent(),
    this.status = const Value.absent(),
    this.errorMessage = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       displayName = Value(displayName),
       role = Value(role),
       format = Value(format),
       sourceUrl = Value(sourceUrl),
       destinationPath = Value(destinationPath),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<ModelDownloadTaskRow> custom({
    Expression<String>? id,
    Expression<String>? displayName,
    Expression<String>? role,
    Expression<String>? format,
    Expression<String>? sourceUrl,
    Expression<String>? destinationPath,
    Expression<String>? expectedSha256,
    Expression<int>? downloadedBytes,
    Expression<int>? totalBytes,
    Expression<String>? status,
    Expression<String>? errorMessage,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (displayName != null) 'display_name': displayName,
      if (role != null) 'role': role,
      if (format != null) 'format': format,
      if (sourceUrl != null) 'source_url': sourceUrl,
      if (destinationPath != null) 'destination_path': destinationPath,
      if (expectedSha256 != null) 'expected_sha256': expectedSha256,
      if (downloadedBytes != null) 'downloaded_bytes': downloadedBytes,
      if (totalBytes != null) 'total_bytes': totalBytes,
      if (status != null) 'status': status,
      if (errorMessage != null) 'error_message': errorMessage,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ModelDownloadTasksCompanion copyWith({
    Value<String>? id,
    Value<String>? displayName,
    Value<String>? role,
    Value<String>? format,
    Value<String>? sourceUrl,
    Value<String>? destinationPath,
    Value<String?>? expectedSha256,
    Value<int>? downloadedBytes,
    Value<int>? totalBytes,
    Value<String>? status,
    Value<String?>? errorMessage,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return ModelDownloadTasksCompanion(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      role: role ?? this.role,
      format: format ?? this.format,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      destinationPath: destinationPath ?? this.destinationPath,
      expectedSha256: expectedSha256 ?? this.expectedSha256,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      status: status ?? this.status,
      errorMessage: errorMessage ?? this.errorMessage,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (role.present) {
      map['role'] = Variable<String>(role.value);
    }
    if (format.present) {
      map['format'] = Variable<String>(format.value);
    }
    if (sourceUrl.present) {
      map['source_url'] = Variable<String>(sourceUrl.value);
    }
    if (destinationPath.present) {
      map['destination_path'] = Variable<String>(destinationPath.value);
    }
    if (expectedSha256.present) {
      map['expected_sha256'] = Variable<String>(expectedSha256.value);
    }
    if (downloadedBytes.present) {
      map['downloaded_bytes'] = Variable<int>(downloadedBytes.value);
    }
    if (totalBytes.present) {
      map['total_bytes'] = Variable<int>(totalBytes.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (errorMessage.present) {
      map['error_message'] = Variable<String>(errorMessage.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ModelDownloadTasksCompanion(')
          ..write('id: $id, ')
          ..write('displayName: $displayName, ')
          ..write('role: $role, ')
          ..write('format: $format, ')
          ..write('sourceUrl: $sourceUrl, ')
          ..write('destinationPath: $destinationPath, ')
          ..write('expectedSha256: $expectedSha256, ')
          ..write('downloadedBytes: $downloadedBytes, ')
          ..write('totalBytes: $totalBytes, ')
          ..write('status: $status, ')
          ..write('errorMessage: $errorMessage, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AgentMemoriesTable extends AgentMemories with TableInfo<$AgentMemoriesTable, AgentMemoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AgentMemoriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _categoryMeta = const VerificationMeta('category');
  @override
  late final GeneratedColumn<String> category = GeneratedColumn<String>(
    'category',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('fact'),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta('content');
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _enabledMeta = const VerificationMeta('enabled');
  @override
  late final GeneratedColumn<bool> enabled = GeneratedColumn<bool>(
    'enabled',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("enabled" IN (0, 1))'),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _sourceConversationIdMeta = const VerificationMeta('sourceConversationId');
  @override
  late final GeneratedColumn<String> sourceConversationId = GeneratedColumn<String>(
    'source_conversation_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES agent_conversations (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, category, title, content, enabled, sourceConversationId, createdAt, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'agent_memories';
  @override
  VerificationContext validateIntegrity(Insertable<AgentMemoryRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('category')) {
      context.handle(_categoryMeta, category.isAcceptableOrUnknown(data['category']!, _categoryMeta));
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    }
    if (data.containsKey('content')) {
      context.handle(_contentMeta, content.isAcceptableOrUnknown(data['content']!, _contentMeta));
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('enabled')) {
      context.handle(_enabledMeta, enabled.isAcceptableOrUnknown(data['enabled']!, _enabledMeta));
    }
    if (data.containsKey('source_conversation_id')) {
      context.handle(
        _sourceConversationIdMeta,
        sourceConversationId.isAcceptableOrUnknown(data['source_conversation_id']!, _sourceConversationIdMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AgentMemoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AgentMemoryRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      category: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}category'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title']),
      content: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}content'])!,
      enabled: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}enabled'])!,
      sourceConversationId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}source_conversation_id']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $AgentMemoriesTable createAlias(String alias) {
    return $AgentMemoriesTable(attachedDatabase, alias);
  }
}

class AgentMemoryRow extends DataClass implements Insertable<AgentMemoryRow> {
  final String id;
  final String category;
  final String? title;
  final String content;
  final bool enabled;
  final String? sourceConversationId;
  final DateTime createdAt;
  final DateTime updatedAt;
  const AgentMemoryRow({
    required this.id,
    required this.category,
    this.title,
    required this.content,
    required this.enabled,
    this.sourceConversationId,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['category'] = Variable<String>(category);
    if (!nullToAbsent || title != null) {
      map['title'] = Variable<String>(title);
    }
    map['content'] = Variable<String>(content);
    map['enabled'] = Variable<bool>(enabled);
    if (!nullToAbsent || sourceConversationId != null) {
      map['source_conversation_id'] = Variable<String>(sourceConversationId);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  AgentMemoriesCompanion toCompanion(bool nullToAbsent) {
    return AgentMemoriesCompanion(
      id: Value(id),
      category: Value(category),
      title: title == null && nullToAbsent ? const Value.absent() : Value(title),
      content: Value(content),
      enabled: Value(enabled),
      sourceConversationId: sourceConversationId == null && nullToAbsent ? const Value.absent() : Value(sourceConversationId),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AgentMemoryRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AgentMemoryRow(
      id: serializer.fromJson<String>(json['id']),
      category: serializer.fromJson<String>(json['category']),
      title: serializer.fromJson<String?>(json['title']),
      content: serializer.fromJson<String>(json['content']),
      enabled: serializer.fromJson<bool>(json['enabled']),
      sourceConversationId: serializer.fromJson<String?>(json['sourceConversationId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'category': serializer.toJson<String>(category),
      'title': serializer.toJson<String?>(title),
      'content': serializer.toJson<String>(content),
      'enabled': serializer.toJson<bool>(enabled),
      'sourceConversationId': serializer.toJson<String?>(sourceConversationId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  AgentMemoryRow copyWith({
    String? id,
    String? category,
    Value<String?> title = const Value.absent(),
    String? content,
    bool? enabled,
    Value<String?> sourceConversationId = const Value.absent(),
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => AgentMemoryRow(
    id: id ?? this.id,
    category: category ?? this.category,
    title: title.present ? title.value : this.title,
    content: content ?? this.content,
    enabled: enabled ?? this.enabled,
    sourceConversationId: sourceConversationId.present ? sourceConversationId.value : this.sourceConversationId,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AgentMemoryRow copyWithCompanion(AgentMemoriesCompanion data) {
    return AgentMemoryRow(
      id: data.id.present ? data.id.value : this.id,
      category: data.category.present ? data.category.value : this.category,
      title: data.title.present ? data.title.value : this.title,
      content: data.content.present ? data.content.value : this.content,
      enabled: data.enabled.present ? data.enabled.value : this.enabled,
      sourceConversationId: data.sourceConversationId.present ? data.sourceConversationId.value : this.sourceConversationId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AgentMemoryRow(')
          ..write('id: $id, ')
          ..write('category: $category, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('enabled: $enabled, ')
          ..write('sourceConversationId: $sourceConversationId, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, category, title, content, enabled, sourceConversationId, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AgentMemoryRow &&
          other.id == this.id &&
          other.category == this.category &&
          other.title == this.title &&
          other.content == this.content &&
          other.enabled == this.enabled &&
          other.sourceConversationId == this.sourceConversationId &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AgentMemoriesCompanion extends UpdateCompanion<AgentMemoryRow> {
  final Value<String> id;
  final Value<String> category;
  final Value<String?> title;
  final Value<String> content;
  final Value<bool> enabled;
  final Value<String?> sourceConversationId;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const AgentMemoriesCompanion({
    this.id = const Value.absent(),
    this.category = const Value.absent(),
    this.title = const Value.absent(),
    this.content = const Value.absent(),
    this.enabled = const Value.absent(),
    this.sourceConversationId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AgentMemoriesCompanion.insert({
    required String id,
    this.category = const Value.absent(),
    this.title = const Value.absent(),
    required String content,
    this.enabled = const Value.absent(),
    this.sourceConversationId = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       content = Value(content),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<AgentMemoryRow> custom({
    Expression<String>? id,
    Expression<String>? category,
    Expression<String>? title,
    Expression<String>? content,
    Expression<bool>? enabled,
    Expression<String>? sourceConversationId,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (category != null) 'category': category,
      if (title != null) 'title': title,
      if (content != null) 'content': content,
      if (enabled != null) 'enabled': enabled,
      if (sourceConversationId != null) 'source_conversation_id': sourceConversationId,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AgentMemoriesCompanion copyWith({
    Value<String>? id,
    Value<String>? category,
    Value<String?>? title,
    Value<String>? content,
    Value<bool>? enabled,
    Value<String?>? sourceConversationId,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return AgentMemoriesCompanion(
      id: id ?? this.id,
      category: category ?? this.category,
      title: title ?? this.title,
      content: content ?? this.content,
      enabled: enabled ?? this.enabled,
      sourceConversationId: sourceConversationId ?? this.sourceConversationId,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (category.present) {
      map['category'] = Variable<String>(category.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (enabled.present) {
      map['enabled'] = Variable<bool>(enabled.value);
    }
    if (sourceConversationId.present) {
      map['source_conversation_id'] = Variable<String>(sourceConversationId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AgentMemoriesCompanion(')
          ..write('id: $id, ')
          ..write('category: $category, ')
          ..write('title: $title, ')
          ..write('content: $content, ')
          ..write('enabled: $enabled, ')
          ..write('sourceConversationId: $sourceConversationId, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SavedSearchesTable extends SavedSearches with TableInfo<$SavedSearchesTable, SavedSearchRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SavedSearchesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rawQueryMeta = const VerificationMeta('rawQuery');
  @override
  late final GeneratedColumn<String> rawQuery = GeneratedColumn<String>(
    'raw_query',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _filterJsonMeta = const VerificationMeta('filterJson');
  @override
  late final GeneratedColumn<String> filterJson = GeneratedColumn<String>(
    'filter_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _searchModeMeta = const VerificationMeta('searchMode');
  @override
  late final GeneratedColumn<String> searchMode = GeneratedColumn<String>(
    'search_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('hybrid'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, rawQuery, filterJson, searchMode, createdAt, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'saved_searches';
  @override
  VerificationContext validateIntegrity(Insertable<SavedSearchRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('raw_query')) {
      context.handle(_rawQueryMeta, rawQuery.isAcceptableOrUnknown(data['raw_query']!, _rawQueryMeta));
    } else if (isInserting) {
      context.missing(_rawQueryMeta);
    }
    if (data.containsKey('filter_json')) {
      context.handle(_filterJsonMeta, filterJson.isAcceptableOrUnknown(data['filter_json']!, _filterJsonMeta));
    }
    if (data.containsKey('search_mode')) {
      context.handle(_searchModeMeta, searchMode.isAcceptableOrUnknown(data['search_mode']!, _searchModeMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SavedSearchRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SavedSearchRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      rawQuery: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}raw_query'])!,
      filterJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}filter_json'])!,
      searchMode: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}search_mode'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $SavedSearchesTable createAlias(String alias) {
    return $SavedSearchesTable(attachedDatabase, alias);
  }
}

class SavedSearchRow extends DataClass implements Insertable<SavedSearchRow> {
  final String id;
  final String name;
  final String rawQuery;
  final String filterJson;
  final String searchMode;
  final DateTime createdAt;
  final DateTime updatedAt;
  const SavedSearchRow({
    required this.id,
    required this.name,
    required this.rawQuery,
    required this.filterJson,
    required this.searchMode,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['raw_query'] = Variable<String>(rawQuery);
    map['filter_json'] = Variable<String>(filterJson);
    map['search_mode'] = Variable<String>(searchMode);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  SavedSearchesCompanion toCompanion(bool nullToAbsent) {
    return SavedSearchesCompanion(
      id: Value(id),
      name: Value(name),
      rawQuery: Value(rawQuery),
      filterJson: Value(filterJson),
      searchMode: Value(searchMode),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory SavedSearchRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SavedSearchRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      rawQuery: serializer.fromJson<String>(json['rawQuery']),
      filterJson: serializer.fromJson<String>(json['filterJson']),
      searchMode: serializer.fromJson<String>(json['searchMode']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'rawQuery': serializer.toJson<String>(rawQuery),
      'filterJson': serializer.toJson<String>(filterJson),
      'searchMode': serializer.toJson<String>(searchMode),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  SavedSearchRow copyWith({
    String? id,
    String? name,
    String? rawQuery,
    String? filterJson,
    String? searchMode,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => SavedSearchRow(
    id: id ?? this.id,
    name: name ?? this.name,
    rawQuery: rawQuery ?? this.rawQuery,
    filterJson: filterJson ?? this.filterJson,
    searchMode: searchMode ?? this.searchMode,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  SavedSearchRow copyWithCompanion(SavedSearchesCompanion data) {
    return SavedSearchRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      rawQuery: data.rawQuery.present ? data.rawQuery.value : this.rawQuery,
      filterJson: data.filterJson.present ? data.filterJson.value : this.filterJson,
      searchMode: data.searchMode.present ? data.searchMode.value : this.searchMode,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SavedSearchRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('rawQuery: $rawQuery, ')
          ..write('filterJson: $filterJson, ')
          ..write('searchMode: $searchMode, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, rawQuery, filterJson, searchMode, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SavedSearchRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.rawQuery == this.rawQuery &&
          other.filterJson == this.filterJson &&
          other.searchMode == this.searchMode &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class SavedSearchesCompanion extends UpdateCompanion<SavedSearchRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> rawQuery;
  final Value<String> filterJson;
  final Value<String> searchMode;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const SavedSearchesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.rawQuery = const Value.absent(),
    this.filterJson = const Value.absent(),
    this.searchMode = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SavedSearchesCompanion.insert({
    required String id,
    required String name,
    required String rawQuery,
    this.filterJson = const Value.absent(),
    this.searchMode = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       rawQuery = Value(rawQuery),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<SavedSearchRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? rawQuery,
    Expression<String>? filterJson,
    Expression<String>? searchMode,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (rawQuery != null) 'raw_query': rawQuery,
      if (filterJson != null) 'filter_json': filterJson,
      if (searchMode != null) 'search_mode': searchMode,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SavedSearchesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? rawQuery,
    Value<String>? filterJson,
    Value<String>? searchMode,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return SavedSearchesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      rawQuery: rawQuery ?? this.rawQuery,
      filterJson: filterJson ?? this.filterJson,
      searchMode: searchMode ?? this.searchMode,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (rawQuery.present) {
      map['raw_query'] = Variable<String>(rawQuery.value);
    }
    if (filterJson.present) {
      map['filter_json'] = Variable<String>(filterJson.value);
    }
    if (searchMode.present) {
      map['search_mode'] = Variable<String>(searchMode.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SavedSearchesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('rawQuery: $rawQuery, ')
          ..write('filterJson: $filterJson, ')
          ..write('searchMode: $searchMode, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TagsTable extends Tags with TableInfo<$TagsTable, TagRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TagsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _parentIdMeta = const VerificationMeta('parentId');
  @override
  late final GeneratedColumn<String> parentId = GeneratedColumn<String>(
    'parent_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES tags (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _colorTokenMeta = const VerificationMeta('colorToken');
  @override
  late final GeneratedColumn<String> colorToken = GeneratedColumn<String>(
    'color_token',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('neutral'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, parentId, colorToken, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tags';
  @override
  VerificationContext validateIntegrity(Insertable<TagRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('parent_id')) {
      context.handle(_parentIdMeta, parentId.isAcceptableOrUnknown(data['parent_id']!, _parentIdMeta));
    }
    if (data.containsKey('color_token')) {
      context.handle(_colorTokenMeta, colorToken.isAcceptableOrUnknown(data['color_token']!, _colorTokenMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TagRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TagRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      parentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}parent_id']),
      colorToken: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}color_token'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $TagsTable createAlias(String alias) {
    return $TagsTable(attachedDatabase, alias);
  }
}

class TagRow extends DataClass implements Insertable<TagRow> {
  final String id;
  final String name;
  final String? parentId;
  final String colorToken;
  final DateTime createdAt;
  const TagRow({required this.id, required this.name, this.parentId, required this.colorToken, required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    if (!nullToAbsent || parentId != null) {
      map['parent_id'] = Variable<String>(parentId);
    }
    map['color_token'] = Variable<String>(colorToken);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  TagsCompanion toCompanion(bool nullToAbsent) {
    return TagsCompanion(
      id: Value(id),
      name: Value(name),
      parentId: parentId == null && nullToAbsent ? const Value.absent() : Value(parentId),
      colorToken: Value(colorToken),
      createdAt: Value(createdAt),
    );
  }

  factory TagRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TagRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      parentId: serializer.fromJson<String?>(json['parentId']),
      colorToken: serializer.fromJson<String>(json['colorToken']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'parentId': serializer.toJson<String?>(parentId),
      'colorToken': serializer.toJson<String>(colorToken),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  TagRow copyWith({String? id, String? name, Value<String?> parentId = const Value.absent(), String? colorToken, DateTime? createdAt}) =>
      TagRow(
        id: id ?? this.id,
        name: name ?? this.name,
        parentId: parentId.present ? parentId.value : this.parentId,
        colorToken: colorToken ?? this.colorToken,
        createdAt: createdAt ?? this.createdAt,
      );
  TagRow copyWithCompanion(TagsCompanion data) {
    return TagRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      parentId: data.parentId.present ? data.parentId.value : this.parentId,
      colorToken: data.colorToken.present ? data.colorToken.value : this.colorToken,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TagRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('parentId: $parentId, ')
          ..write('colorToken: $colorToken, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, parentId, colorToken, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TagRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.parentId == this.parentId &&
          other.colorToken == this.colorToken &&
          other.createdAt == this.createdAt);
}

class TagsCompanion extends UpdateCompanion<TagRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String?> parentId;
  final Value<String> colorToken;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const TagsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.parentId = const Value.absent(),
    this.colorToken = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TagsCompanion.insert({
    required String id,
    required String name,
    this.parentId = const Value.absent(),
    this.colorToken = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       createdAt = Value(createdAt);
  static Insertable<TagRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? parentId,
    Expression<String>? colorToken,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (parentId != null) 'parent_id': parentId,
      if (colorToken != null) 'color_token': colorToken,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TagsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String?>? parentId,
    Value<String>? colorToken,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return TagsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      parentId: parentId ?? this.parentId,
      colorToken: colorToken ?? this.colorToken,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (parentId.present) {
      map['parent_id'] = Variable<String>(parentId.value);
    }
    if (colorToken.present) {
      map['color_token'] = Variable<String>(colorToken.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TagsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('parentId: $parentId, ')
          ..write('colorToken: $colorToken, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentTagsTable extends DocumentTags with TableInfo<$DocumentTagsTable, DocumentTagRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentTagsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _tagIdMeta = const VerificationMeta('tagId');
  @override
  late final GeneratedColumn<String> tagId = GeneratedColumn<String>(
    'tag_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES tags (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [documentId, tagId, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_tags';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentTagRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('tag_id')) {
      context.handle(_tagIdMeta, tagId.isAcceptableOrUnknown(data['tag_id']!, _tagIdMeta));
    } else if (isInserting) {
      context.missing(_tagIdMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {documentId, tagId};
  @override
  DocumentTagRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentTagRow(
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      tagId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}tag_id'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $DocumentTagsTable createAlias(String alias) {
    return $DocumentTagsTable(attachedDatabase, alias);
  }
}

class DocumentTagRow extends DataClass implements Insertable<DocumentTagRow> {
  final String documentId;
  final String tagId;
  final DateTime createdAt;
  const DocumentTagRow({required this.documentId, required this.tagId, required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['document_id'] = Variable<String>(documentId);
    map['tag_id'] = Variable<String>(tagId);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  DocumentTagsCompanion toCompanion(bool nullToAbsent) {
    return DocumentTagsCompanion(documentId: Value(documentId), tagId: Value(tagId), createdAt: Value(createdAt));
  }

  factory DocumentTagRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentTagRow(
      documentId: serializer.fromJson<String>(json['documentId']),
      tagId: serializer.fromJson<String>(json['tagId']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'documentId': serializer.toJson<String>(documentId),
      'tagId': serializer.toJson<String>(tagId),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  DocumentTagRow copyWith({String? documentId, String? tagId, DateTime? createdAt}) =>
      DocumentTagRow(documentId: documentId ?? this.documentId, tagId: tagId ?? this.tagId, createdAt: createdAt ?? this.createdAt);
  DocumentTagRow copyWithCompanion(DocumentTagsCompanion data) {
    return DocumentTagRow(
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      tagId: data.tagId.present ? data.tagId.value : this.tagId,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentTagRow(')
          ..write('documentId: $documentId, ')
          ..write('tagId: $tagId, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(documentId, tagId, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentTagRow && other.documentId == this.documentId && other.tagId == this.tagId && other.createdAt == this.createdAt);
}

class DocumentTagsCompanion extends UpdateCompanion<DocumentTagRow> {
  final Value<String> documentId;
  final Value<String> tagId;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const DocumentTagsCompanion({
    this.documentId = const Value.absent(),
    this.tagId = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentTagsCompanion.insert({
    required String documentId,
    required String tagId,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : documentId = Value(documentId),
       tagId = Value(tagId),
       createdAt = Value(createdAt);
  static Insertable<DocumentTagRow> custom({
    Expression<String>? documentId,
    Expression<String>? tagId,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (documentId != null) 'document_id': documentId,
      if (tagId != null) 'tag_id': tagId,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentTagsCompanion copyWith({Value<String>? documentId, Value<String>? tagId, Value<DateTime>? createdAt, Value<int>? rowid}) {
    return DocumentTagsCompanion(
      documentId: documentId ?? this.documentId,
      tagId: tagId ?? this.tagId,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (tagId.present) {
      map['tag_id'] = Variable<String>(tagId.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentTagsCompanion(')
          ..write('documentId: $documentId, ')
          ..write('tagId: $tagId, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CollectionsTable extends Collections with TableInfo<$CollectionsTable, CollectionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CollectionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, description, createdAt, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'collections';
  @override
  VerificationContext validateIntegrity(Insertable<CollectionRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('description')) {
      context.handle(_descriptionMeta, description.isAcceptableOrUnknown(data['description']!, _descriptionMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CollectionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CollectionRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      description: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}description'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $CollectionsTable createAlias(String alias) {
    return $CollectionsTable(attachedDatabase, alias);
  }
}

class CollectionRow extends DataClass implements Insertable<CollectionRow> {
  final String id;
  final String name;
  final String description;
  final DateTime createdAt;
  final DateTime updatedAt;
  const CollectionRow({required this.id, required this.name, required this.description, required this.createdAt, required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['description'] = Variable<String>(description);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  CollectionsCompanion toCompanion(bool nullToAbsent) {
    return CollectionsCompanion(
      id: Value(id),
      name: Value(name),
      description: Value(description),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory CollectionRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CollectionRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      description: serializer.fromJson<String>(json['description']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'description': serializer.toJson<String>(description),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  CollectionRow copyWith({String? id, String? name, String? description, DateTime? createdAt, DateTime? updatedAt}) => CollectionRow(
    id: id ?? this.id,
    name: name ?? this.name,
    description: description ?? this.description,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  CollectionRow copyWithCompanion(CollectionsCompanion data) {
    return CollectionRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      description: data.description.present ? data.description.value : this.description,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CollectionRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, description, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CollectionRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.description == this.description &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class CollectionsCompanion extends UpdateCompanion<CollectionRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> description;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const CollectionsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.description = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CollectionsCompanion.insert({
    required String id,
    required String name,
    this.description = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<CollectionRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? description,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CollectionsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? description,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return CollectionsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CollectionsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('description: $description, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CollectionDocumentsTable extends CollectionDocuments with TableInfo<$CollectionDocumentsTable, CollectionDocumentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CollectionDocumentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _collectionIdMeta = const VerificationMeta('collectionId');
  @override
  late final GeneratedColumn<String> collectionId = GeneratedColumn<String>(
    'collection_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES collections (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta('addedAt');
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [collectionId, documentId, addedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'collection_documents';
  @override
  VerificationContext validateIntegrity(Insertable<CollectionDocumentRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('collection_id')) {
      context.handle(_collectionIdMeta, collectionId.isAcceptableOrUnknown(data['collection_id']!, _collectionIdMeta));
    } else if (isInserting) {
      context.missing(_collectionIdMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('added_at')) {
      context.handle(_addedAtMeta, addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta));
    } else if (isInserting) {
      context.missing(_addedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {collectionId, documentId};
  @override
  CollectionDocumentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CollectionDocumentRow(
      collectionId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}collection_id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      addedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}added_at'])!,
    );
  }

  @override
  $CollectionDocumentsTable createAlias(String alias) {
    return $CollectionDocumentsTable(attachedDatabase, alias);
  }
}

class CollectionDocumentRow extends DataClass implements Insertable<CollectionDocumentRow> {
  final String collectionId;
  final String documentId;
  final DateTime addedAt;
  const CollectionDocumentRow({required this.collectionId, required this.documentId, required this.addedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['collection_id'] = Variable<String>(collectionId);
    map['document_id'] = Variable<String>(documentId);
    map['added_at'] = Variable<DateTime>(addedAt);
    return map;
  }

  CollectionDocumentsCompanion toCompanion(bool nullToAbsent) {
    return CollectionDocumentsCompanion(collectionId: Value(collectionId), documentId: Value(documentId), addedAt: Value(addedAt));
  }

  factory CollectionDocumentRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CollectionDocumentRow(
      collectionId: serializer.fromJson<String>(json['collectionId']),
      documentId: serializer.fromJson<String>(json['documentId']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'collectionId': serializer.toJson<String>(collectionId),
      'documentId': serializer.toJson<String>(documentId),
      'addedAt': serializer.toJson<DateTime>(addedAt),
    };
  }

  CollectionDocumentRow copyWith({String? collectionId, String? documentId, DateTime? addedAt}) => CollectionDocumentRow(
    collectionId: collectionId ?? this.collectionId,
    documentId: documentId ?? this.documentId,
    addedAt: addedAt ?? this.addedAt,
  );
  CollectionDocumentRow copyWithCompanion(CollectionDocumentsCompanion data) {
    return CollectionDocumentRow(
      collectionId: data.collectionId.present ? data.collectionId.value : this.collectionId,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CollectionDocumentRow(')
          ..write('collectionId: $collectionId, ')
          ..write('documentId: $documentId, ')
          ..write('addedAt: $addedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(collectionId, documentId, addedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CollectionDocumentRow &&
          other.collectionId == this.collectionId &&
          other.documentId == this.documentId &&
          other.addedAt == this.addedAt);
}

class CollectionDocumentsCompanion extends UpdateCompanion<CollectionDocumentRow> {
  final Value<String> collectionId;
  final Value<String> documentId;
  final Value<DateTime> addedAt;
  final Value<int> rowid;
  const CollectionDocumentsCompanion({
    this.collectionId = const Value.absent(),
    this.documentId = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CollectionDocumentsCompanion.insert({
    required String collectionId,
    required String documentId,
    required DateTime addedAt,
    this.rowid = const Value.absent(),
  }) : collectionId = Value(collectionId),
       documentId = Value(documentId),
       addedAt = Value(addedAt);
  static Insertable<CollectionDocumentRow> custom({
    Expression<String>? collectionId,
    Expression<String>? documentId,
    Expression<DateTime>? addedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (collectionId != null) 'collection_id': collectionId,
      if (documentId != null) 'document_id': documentId,
      if (addedAt != null) 'added_at': addedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CollectionDocumentsCompanion copyWith({
    Value<String>? collectionId,
    Value<String>? documentId,
    Value<DateTime>? addedAt,
    Value<int>? rowid,
  }) {
    return CollectionDocumentsCompanion(
      collectionId: collectionId ?? this.collectionId,
      documentId: documentId ?? this.documentId,
      addedAt: addedAt ?? this.addedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (collectionId.present) {
      map['collection_id'] = Variable<String>(collectionId.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CollectionDocumentsCompanion(')
          ..write('collectionId: $collectionId, ')
          ..write('documentId: $documentId, ')
          ..write('addedAt: $addedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentBookmarksTable extends DocumentBookmarks with TableInfo<$DocumentBookmarksTable, DocumentBookmarkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentBookmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _labelMeta = const VerificationMeta('label');
  @override
  late final GeneratedColumn<String> label = GeneratedColumn<String>(
    'label',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _anchorJsonMeta = const VerificationMeta('anchorJson');
  @override
  late final GeneratedColumn<String> anchorJson = GeneratedColumn<String>(
    'anchor_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, documentId, label, anchorJson, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_bookmarks';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentBookmarkRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('label')) {
      context.handle(_labelMeta, label.isAcceptableOrUnknown(data['label']!, _labelMeta));
    } else if (isInserting) {
      context.missing(_labelMeta);
    }
    if (data.containsKey('anchor_json')) {
      context.handle(_anchorJsonMeta, anchorJson.isAcceptableOrUnknown(data['anchor_json']!, _anchorJsonMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DocumentBookmarkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentBookmarkRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      label: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}label'])!,
      anchorJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}anchor_json'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $DocumentBookmarksTable createAlias(String alias) {
    return $DocumentBookmarksTable(attachedDatabase, alias);
  }
}

class DocumentBookmarkRow extends DataClass implements Insertable<DocumentBookmarkRow> {
  final String id;
  final String documentId;
  final String label;
  final String anchorJson;
  final DateTime createdAt;
  const DocumentBookmarkRow({
    required this.id,
    required this.documentId,
    required this.label,
    required this.anchorJson,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['document_id'] = Variable<String>(documentId);
    map['label'] = Variable<String>(label);
    map['anchor_json'] = Variable<String>(anchorJson);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  DocumentBookmarksCompanion toCompanion(bool nullToAbsent) {
    return DocumentBookmarksCompanion(
      id: Value(id),
      documentId: Value(documentId),
      label: Value(label),
      anchorJson: Value(anchorJson),
      createdAt: Value(createdAt),
    );
  }

  factory DocumentBookmarkRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentBookmarkRow(
      id: serializer.fromJson<String>(json['id']),
      documentId: serializer.fromJson<String>(json['documentId']),
      label: serializer.fromJson<String>(json['label']),
      anchorJson: serializer.fromJson<String>(json['anchorJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'documentId': serializer.toJson<String>(documentId),
      'label': serializer.toJson<String>(label),
      'anchorJson': serializer.toJson<String>(anchorJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  DocumentBookmarkRow copyWith({String? id, String? documentId, String? label, String? anchorJson, DateTime? createdAt}) =>
      DocumentBookmarkRow(
        id: id ?? this.id,
        documentId: documentId ?? this.documentId,
        label: label ?? this.label,
        anchorJson: anchorJson ?? this.anchorJson,
        createdAt: createdAt ?? this.createdAt,
      );
  DocumentBookmarkRow copyWithCompanion(DocumentBookmarksCompanion data) {
    return DocumentBookmarkRow(
      id: data.id.present ? data.id.value : this.id,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      label: data.label.present ? data.label.value : this.label,
      anchorJson: data.anchorJson.present ? data.anchorJson.value : this.anchorJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentBookmarkRow(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('label: $label, ')
          ..write('anchorJson: $anchorJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, documentId, label, anchorJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentBookmarkRow &&
          other.id == this.id &&
          other.documentId == this.documentId &&
          other.label == this.label &&
          other.anchorJson == this.anchorJson &&
          other.createdAt == this.createdAt);
}

class DocumentBookmarksCompanion extends UpdateCompanion<DocumentBookmarkRow> {
  final Value<String> id;
  final Value<String> documentId;
  final Value<String> label;
  final Value<String> anchorJson;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const DocumentBookmarksCompanion({
    this.id = const Value.absent(),
    this.documentId = const Value.absent(),
    this.label = const Value.absent(),
    this.anchorJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentBookmarksCompanion.insert({
    required String id,
    required String documentId,
    required String label,
    this.anchorJson = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       documentId = Value(documentId),
       label = Value(label),
       createdAt = Value(createdAt);
  static Insertable<DocumentBookmarkRow> custom({
    Expression<String>? id,
    Expression<String>? documentId,
    Expression<String>? label,
    Expression<String>? anchorJson,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (documentId != null) 'document_id': documentId,
      if (label != null) 'label': label,
      if (anchorJson != null) 'anchor_json': anchorJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentBookmarksCompanion copyWith({
    Value<String>? id,
    Value<String>? documentId,
    Value<String>? label,
    Value<String>? anchorJson,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return DocumentBookmarksCompanion(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      label: label ?? this.label,
      anchorJson: anchorJson ?? this.anchorJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (label.present) {
      map['label'] = Variable<String>(label.value);
    }
    if (anchorJson.present) {
      map['anchor_json'] = Variable<String>(anchorJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentBookmarksCompanion(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('label: $label, ')
          ..write('anchorJson: $anchorJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentAnnotationsTable extends DocumentAnnotations with TableInfo<$DocumentAnnotationsTable, DocumentAnnotationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentAnnotationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _chunkIdMeta = const VerificationMeta('chunkId');
  @override
  late final GeneratedColumn<String> chunkId = GeneratedColumn<String>(
    'chunk_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES document_chunks (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('highlight'),
  );
  static const VerificationMeta _quoteTextMeta = const VerificationMeta('quoteText');
  @override
  late final GeneratedColumn<String> quoteText = GeneratedColumn<String>(
    'quote_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _noteMarkdownMeta = const VerificationMeta('noteMarkdown');
  @override
  late final GeneratedColumn<String> noteMarkdown = GeneratedColumn<String>(
    'note_markdown',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _colorTokenMeta = const VerificationMeta('colorToken');
  @override
  late final GeneratedColumn<String> colorToken = GeneratedColumn<String>(
    'color_token',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('amber'),
  );
  static const VerificationMeta _anchorJsonMeta = const VerificationMeta('anchorJson');
  @override
  late final GeneratedColumn<String> anchorJson = GeneratedColumn<String>(
    'anchor_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    documentId,
    chunkId,
    kind,
    quoteText,
    noteMarkdown,
    colorToken,
    anchorJson,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_annotations';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentAnnotationRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('chunk_id')) {
      context.handle(_chunkIdMeta, chunkId.isAcceptableOrUnknown(data['chunk_id']!, _chunkIdMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(_kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    }
    if (data.containsKey('quote_text')) {
      context.handle(_quoteTextMeta, quoteText.isAcceptableOrUnknown(data['quote_text']!, _quoteTextMeta));
    }
    if (data.containsKey('note_markdown')) {
      context.handle(_noteMarkdownMeta, noteMarkdown.isAcceptableOrUnknown(data['note_markdown']!, _noteMarkdownMeta));
    }
    if (data.containsKey('color_token')) {
      context.handle(_colorTokenMeta, colorToken.isAcceptableOrUnknown(data['color_token']!, _colorTokenMeta));
    }
    if (data.containsKey('anchor_json')) {
      context.handle(_anchorJsonMeta, anchorJson.isAcceptableOrUnknown(data['anchor_json']!, _anchorJsonMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DocumentAnnotationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentAnnotationRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      chunkId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}chunk_id']),
      kind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      quoteText: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}quote_text'])!,
      noteMarkdown: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}note_markdown'])!,
      colorToken: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}color_token'])!,
      anchorJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}anchor_json'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $DocumentAnnotationsTable createAlias(String alias) {
    return $DocumentAnnotationsTable(attachedDatabase, alias);
  }
}

class DocumentAnnotationRow extends DataClass implements Insertable<DocumentAnnotationRow> {
  final String id;
  final String documentId;
  final String? chunkId;
  final String kind;
  final String quoteText;
  final String noteMarkdown;
  final String colorToken;
  final String anchorJson;
  final DateTime createdAt;
  final DateTime updatedAt;
  const DocumentAnnotationRow({
    required this.id,
    required this.documentId,
    this.chunkId,
    required this.kind,
    required this.quoteText,
    required this.noteMarkdown,
    required this.colorToken,
    required this.anchorJson,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['document_id'] = Variable<String>(documentId);
    if (!nullToAbsent || chunkId != null) {
      map['chunk_id'] = Variable<String>(chunkId);
    }
    map['kind'] = Variable<String>(kind);
    map['quote_text'] = Variable<String>(quoteText);
    map['note_markdown'] = Variable<String>(noteMarkdown);
    map['color_token'] = Variable<String>(colorToken);
    map['anchor_json'] = Variable<String>(anchorJson);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  DocumentAnnotationsCompanion toCompanion(bool nullToAbsent) {
    return DocumentAnnotationsCompanion(
      id: Value(id),
      documentId: Value(documentId),
      chunkId: chunkId == null && nullToAbsent ? const Value.absent() : Value(chunkId),
      kind: Value(kind),
      quoteText: Value(quoteText),
      noteMarkdown: Value(noteMarkdown),
      colorToken: Value(colorToken),
      anchorJson: Value(anchorJson),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory DocumentAnnotationRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentAnnotationRow(
      id: serializer.fromJson<String>(json['id']),
      documentId: serializer.fromJson<String>(json['documentId']),
      chunkId: serializer.fromJson<String?>(json['chunkId']),
      kind: serializer.fromJson<String>(json['kind']),
      quoteText: serializer.fromJson<String>(json['quoteText']),
      noteMarkdown: serializer.fromJson<String>(json['noteMarkdown']),
      colorToken: serializer.fromJson<String>(json['colorToken']),
      anchorJson: serializer.fromJson<String>(json['anchorJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'documentId': serializer.toJson<String>(documentId),
      'chunkId': serializer.toJson<String?>(chunkId),
      'kind': serializer.toJson<String>(kind),
      'quoteText': serializer.toJson<String>(quoteText),
      'noteMarkdown': serializer.toJson<String>(noteMarkdown),
      'colorToken': serializer.toJson<String>(colorToken),
      'anchorJson': serializer.toJson<String>(anchorJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  DocumentAnnotationRow copyWith({
    String? id,
    String? documentId,
    Value<String?> chunkId = const Value.absent(),
    String? kind,
    String? quoteText,
    String? noteMarkdown,
    String? colorToken,
    String? anchorJson,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => DocumentAnnotationRow(
    id: id ?? this.id,
    documentId: documentId ?? this.documentId,
    chunkId: chunkId.present ? chunkId.value : this.chunkId,
    kind: kind ?? this.kind,
    quoteText: quoteText ?? this.quoteText,
    noteMarkdown: noteMarkdown ?? this.noteMarkdown,
    colorToken: colorToken ?? this.colorToken,
    anchorJson: anchorJson ?? this.anchorJson,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  DocumentAnnotationRow copyWithCompanion(DocumentAnnotationsCompanion data) {
    return DocumentAnnotationRow(
      id: data.id.present ? data.id.value : this.id,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      chunkId: data.chunkId.present ? data.chunkId.value : this.chunkId,
      kind: data.kind.present ? data.kind.value : this.kind,
      quoteText: data.quoteText.present ? data.quoteText.value : this.quoteText,
      noteMarkdown: data.noteMarkdown.present ? data.noteMarkdown.value : this.noteMarkdown,
      colorToken: data.colorToken.present ? data.colorToken.value : this.colorToken,
      anchorJson: data.anchorJson.present ? data.anchorJson.value : this.anchorJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentAnnotationRow(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('kind: $kind, ')
          ..write('quoteText: $quoteText, ')
          ..write('noteMarkdown: $noteMarkdown, ')
          ..write('colorToken: $colorToken, ')
          ..write('anchorJson: $anchorJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, documentId, chunkId, kind, quoteText, noteMarkdown, colorToken, anchorJson, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentAnnotationRow &&
          other.id == this.id &&
          other.documentId == this.documentId &&
          other.chunkId == this.chunkId &&
          other.kind == this.kind &&
          other.quoteText == this.quoteText &&
          other.noteMarkdown == this.noteMarkdown &&
          other.colorToken == this.colorToken &&
          other.anchorJson == this.anchorJson &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class DocumentAnnotationsCompanion extends UpdateCompanion<DocumentAnnotationRow> {
  final Value<String> id;
  final Value<String> documentId;
  final Value<String?> chunkId;
  final Value<String> kind;
  final Value<String> quoteText;
  final Value<String> noteMarkdown;
  final Value<String> colorToken;
  final Value<String> anchorJson;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const DocumentAnnotationsCompanion({
    this.id = const Value.absent(),
    this.documentId = const Value.absent(),
    this.chunkId = const Value.absent(),
    this.kind = const Value.absent(),
    this.quoteText = const Value.absent(),
    this.noteMarkdown = const Value.absent(),
    this.colorToken = const Value.absent(),
    this.anchorJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentAnnotationsCompanion.insert({
    required String id,
    required String documentId,
    this.chunkId = const Value.absent(),
    this.kind = const Value.absent(),
    this.quoteText = const Value.absent(),
    this.noteMarkdown = const Value.absent(),
    this.colorToken = const Value.absent(),
    this.anchorJson = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       documentId = Value(documentId),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<DocumentAnnotationRow> custom({
    Expression<String>? id,
    Expression<String>? documentId,
    Expression<String>? chunkId,
    Expression<String>? kind,
    Expression<String>? quoteText,
    Expression<String>? noteMarkdown,
    Expression<String>? colorToken,
    Expression<String>? anchorJson,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (documentId != null) 'document_id': documentId,
      if (chunkId != null) 'chunk_id': chunkId,
      if (kind != null) 'kind': kind,
      if (quoteText != null) 'quote_text': quoteText,
      if (noteMarkdown != null) 'note_markdown': noteMarkdown,
      if (colorToken != null) 'color_token': colorToken,
      if (anchorJson != null) 'anchor_json': anchorJson,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentAnnotationsCompanion copyWith({
    Value<String>? id,
    Value<String>? documentId,
    Value<String?>? chunkId,
    Value<String>? kind,
    Value<String>? quoteText,
    Value<String>? noteMarkdown,
    Value<String>? colorToken,
    Value<String>? anchorJson,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return DocumentAnnotationsCompanion(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      chunkId: chunkId ?? this.chunkId,
      kind: kind ?? this.kind,
      quoteText: quoteText ?? this.quoteText,
      noteMarkdown: noteMarkdown ?? this.noteMarkdown,
      colorToken: colorToken ?? this.colorToken,
      anchorJson: anchorJson ?? this.anchorJson,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (chunkId.present) {
      map['chunk_id'] = Variable<String>(chunkId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (quoteText.present) {
      map['quote_text'] = Variable<String>(quoteText.value);
    }
    if (noteMarkdown.present) {
      map['note_markdown'] = Variable<String>(noteMarkdown.value);
    }
    if (colorToken.present) {
      map['color_token'] = Variable<String>(colorToken.value);
    }
    if (anchorJson.present) {
      map['anchor_json'] = Variable<String>(anchorJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentAnnotationsCompanion(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('kind: $kind, ')
          ..write('quoteText: $quoteText, ')
          ..write('noteMarkdown: $noteMarkdown, ')
          ..write('colorToken: $colorToken, ')
          ..write('anchorJson: $anchorJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EphemeralAttachmentsTable extends EphemeralAttachments with TableInfo<$EphemeralAttachmentsTable, EphemeralAttachmentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EphemeralAttachmentsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _conversationIdMeta = const VerificationMeta('conversationId');
  @override
  late final GeneratedColumn<String> conversationId = GeneratedColumn<String>(
    'conversation_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES agent_conversations (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta('fileName');
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _mimeTypeMeta = const VerificationMeta('mimeType');
  @override
  late final GeneratedColumn<String> mimeType = GeneratedColumn<String>(
    'mime_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scratchPathMeta = const VerificationMeta('scratchPath');
  @override
  late final GeneratedColumn<String> scratchPath = GeneratedColumn<String>(
    'scratch_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _fileSizeBytesMeta = const VerificationMeta('fileSizeBytes');
  @override
  late final GeneratedColumn<int> fileSizeBytes = GeneratedColumn<int>(
    'file_size_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _chunkCountMeta = const VerificationMeta('chunkCount');
  @override
  late final GeneratedColumn<int> chunkCount = GeneratedColumn<int>(
    'chunk_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _isImageMeta = const VerificationMeta('isImage');
  @override
  late final GeneratedColumn<bool> isImage = GeneratedColumn<bool>(
    'is_image',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_image" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _imageWidthMeta = const VerificationMeta('imageWidth');
  @override
  late final GeneratedColumn<int> imageWidth = GeneratedColumn<int>(
    'image_width',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _imageHeightMeta = const VerificationMeta('imageHeight');
  @override
  late final GeneratedColumn<int> imageHeight = GeneratedColumn<int>(
    'image_height',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    conversationId,
    fileName,
    mimeType,
    scratchPath,
    fileSizeBytes,
    chunkCount,
    isImage,
    imageWidth,
    imageHeight,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'ephemeral_attachments';
  @override
  VerificationContext validateIntegrity(Insertable<EphemeralAttachmentRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('conversation_id')) {
      context.handle(_conversationIdMeta, conversationId.isAcceptableOrUnknown(data['conversation_id']!, _conversationIdMeta));
    } else if (isInserting) {
      context.missing(_conversationIdMeta);
    }
    if (data.containsKey('file_name')) {
      context.handle(_fileNameMeta, fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta));
    } else if (isInserting) {
      context.missing(_fileNameMeta);
    }
    if (data.containsKey('mime_type')) {
      context.handle(_mimeTypeMeta, mimeType.isAcceptableOrUnknown(data['mime_type']!, _mimeTypeMeta));
    } else if (isInserting) {
      context.missing(_mimeTypeMeta);
    }
    if (data.containsKey('scratch_path')) {
      context.handle(_scratchPathMeta, scratchPath.isAcceptableOrUnknown(data['scratch_path']!, _scratchPathMeta));
    } else if (isInserting) {
      context.missing(_scratchPathMeta);
    }
    if (data.containsKey('file_size_bytes')) {
      context.handle(_fileSizeBytesMeta, fileSizeBytes.isAcceptableOrUnknown(data['file_size_bytes']!, _fileSizeBytesMeta));
    }
    if (data.containsKey('chunk_count')) {
      context.handle(_chunkCountMeta, chunkCount.isAcceptableOrUnknown(data['chunk_count']!, _chunkCountMeta));
    }
    if (data.containsKey('is_image')) {
      context.handle(_isImageMeta, isImage.isAcceptableOrUnknown(data['is_image']!, _isImageMeta));
    }
    if (data.containsKey('image_width')) {
      context.handle(_imageWidthMeta, imageWidth.isAcceptableOrUnknown(data['image_width']!, _imageWidthMeta));
    }
    if (data.containsKey('image_height')) {
      context.handle(_imageHeightMeta, imageHeight.isAcceptableOrUnknown(data['image_height']!, _imageHeightMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EphemeralAttachmentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EphemeralAttachmentRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      conversationId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}conversation_id'])!,
      fileName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}file_name'])!,
      mimeType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}mime_type'])!,
      scratchPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}scratch_path'])!,
      fileSizeBytes: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}file_size_bytes'])!,
      chunkCount: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}chunk_count'])!,
      isImage: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_image'])!,
      imageWidth: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}image_width']),
      imageHeight: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}image_height']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $EphemeralAttachmentsTable createAlias(String alias) {
    return $EphemeralAttachmentsTable(attachedDatabase, alias);
  }
}

class EphemeralAttachmentRow extends DataClass implements Insertable<EphemeralAttachmentRow> {
  final String id;
  final String conversationId;
  final String fileName;
  final String mimeType;
  final String scratchPath;
  final int fileSizeBytes;
  final int chunkCount;
  final bool isImage;
  final int? imageWidth;
  final int? imageHeight;
  final DateTime createdAt;
  const EphemeralAttachmentRow({
    required this.id,
    required this.conversationId,
    required this.fileName,
    required this.mimeType,
    required this.scratchPath,
    required this.fileSizeBytes,
    required this.chunkCount,
    required this.isImage,
    this.imageWidth,
    this.imageHeight,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['conversation_id'] = Variable<String>(conversationId);
    map['file_name'] = Variable<String>(fileName);
    map['mime_type'] = Variable<String>(mimeType);
    map['scratch_path'] = Variable<String>(scratchPath);
    map['file_size_bytes'] = Variable<int>(fileSizeBytes);
    map['chunk_count'] = Variable<int>(chunkCount);
    map['is_image'] = Variable<bool>(isImage);
    if (!nullToAbsent || imageWidth != null) {
      map['image_width'] = Variable<int>(imageWidth);
    }
    if (!nullToAbsent || imageHeight != null) {
      map['image_height'] = Variable<int>(imageHeight);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  EphemeralAttachmentsCompanion toCompanion(bool nullToAbsent) {
    return EphemeralAttachmentsCompanion(
      id: Value(id),
      conversationId: Value(conversationId),
      fileName: Value(fileName),
      mimeType: Value(mimeType),
      scratchPath: Value(scratchPath),
      fileSizeBytes: Value(fileSizeBytes),
      chunkCount: Value(chunkCount),
      isImage: Value(isImage),
      imageWidth: imageWidth == null && nullToAbsent ? const Value.absent() : Value(imageWidth),
      imageHeight: imageHeight == null && nullToAbsent ? const Value.absent() : Value(imageHeight),
      createdAt: Value(createdAt),
    );
  }

  factory EphemeralAttachmentRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EphemeralAttachmentRow(
      id: serializer.fromJson<String>(json['id']),
      conversationId: serializer.fromJson<String>(json['conversationId']),
      fileName: serializer.fromJson<String>(json['fileName']),
      mimeType: serializer.fromJson<String>(json['mimeType']),
      scratchPath: serializer.fromJson<String>(json['scratchPath']),
      fileSizeBytes: serializer.fromJson<int>(json['fileSizeBytes']),
      chunkCount: serializer.fromJson<int>(json['chunkCount']),
      isImage: serializer.fromJson<bool>(json['isImage']),
      imageWidth: serializer.fromJson<int?>(json['imageWidth']),
      imageHeight: serializer.fromJson<int?>(json['imageHeight']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'conversationId': serializer.toJson<String>(conversationId),
      'fileName': serializer.toJson<String>(fileName),
      'mimeType': serializer.toJson<String>(mimeType),
      'scratchPath': serializer.toJson<String>(scratchPath),
      'fileSizeBytes': serializer.toJson<int>(fileSizeBytes),
      'chunkCount': serializer.toJson<int>(chunkCount),
      'isImage': serializer.toJson<bool>(isImage),
      'imageWidth': serializer.toJson<int?>(imageWidth),
      'imageHeight': serializer.toJson<int?>(imageHeight),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  EphemeralAttachmentRow copyWith({
    String? id,
    String? conversationId,
    String? fileName,
    String? mimeType,
    String? scratchPath,
    int? fileSizeBytes,
    int? chunkCount,
    bool? isImage,
    Value<int?> imageWidth = const Value.absent(),
    Value<int?> imageHeight = const Value.absent(),
    DateTime? createdAt,
  }) => EphemeralAttachmentRow(
    id: id ?? this.id,
    conversationId: conversationId ?? this.conversationId,
    fileName: fileName ?? this.fileName,
    mimeType: mimeType ?? this.mimeType,
    scratchPath: scratchPath ?? this.scratchPath,
    fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
    chunkCount: chunkCount ?? this.chunkCount,
    isImage: isImage ?? this.isImage,
    imageWidth: imageWidth.present ? imageWidth.value : this.imageWidth,
    imageHeight: imageHeight.present ? imageHeight.value : this.imageHeight,
    createdAt: createdAt ?? this.createdAt,
  );
  EphemeralAttachmentRow copyWithCompanion(EphemeralAttachmentsCompanion data) {
    return EphemeralAttachmentRow(
      id: data.id.present ? data.id.value : this.id,
      conversationId: data.conversationId.present ? data.conversationId.value : this.conversationId,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
      mimeType: data.mimeType.present ? data.mimeType.value : this.mimeType,
      scratchPath: data.scratchPath.present ? data.scratchPath.value : this.scratchPath,
      fileSizeBytes: data.fileSizeBytes.present ? data.fileSizeBytes.value : this.fileSizeBytes,
      chunkCount: data.chunkCount.present ? data.chunkCount.value : this.chunkCount,
      isImage: data.isImage.present ? data.isImage.value : this.isImage,
      imageWidth: data.imageWidth.present ? data.imageWidth.value : this.imageWidth,
      imageHeight: data.imageHeight.present ? data.imageHeight.value : this.imageHeight,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EphemeralAttachmentRow(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('fileName: $fileName, ')
          ..write('mimeType: $mimeType, ')
          ..write('scratchPath: $scratchPath, ')
          ..write('fileSizeBytes: $fileSizeBytes, ')
          ..write('chunkCount: $chunkCount, ')
          ..write('isImage: $isImage, ')
          ..write('imageWidth: $imageWidth, ')
          ..write('imageHeight: $imageHeight, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    conversationId,
    fileName,
    mimeType,
    scratchPath,
    fileSizeBytes,
    chunkCount,
    isImage,
    imageWidth,
    imageHeight,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EphemeralAttachmentRow &&
          other.id == this.id &&
          other.conversationId == this.conversationId &&
          other.fileName == this.fileName &&
          other.mimeType == this.mimeType &&
          other.scratchPath == this.scratchPath &&
          other.fileSizeBytes == this.fileSizeBytes &&
          other.chunkCount == this.chunkCount &&
          other.isImage == this.isImage &&
          other.imageWidth == this.imageWidth &&
          other.imageHeight == this.imageHeight &&
          other.createdAt == this.createdAt);
}

class EphemeralAttachmentsCompanion extends UpdateCompanion<EphemeralAttachmentRow> {
  final Value<String> id;
  final Value<String> conversationId;
  final Value<String> fileName;
  final Value<String> mimeType;
  final Value<String> scratchPath;
  final Value<int> fileSizeBytes;
  final Value<int> chunkCount;
  final Value<bool> isImage;
  final Value<int?> imageWidth;
  final Value<int?> imageHeight;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const EphemeralAttachmentsCompanion({
    this.id = const Value.absent(),
    this.conversationId = const Value.absent(),
    this.fileName = const Value.absent(),
    this.mimeType = const Value.absent(),
    this.scratchPath = const Value.absent(),
    this.fileSizeBytes = const Value.absent(),
    this.chunkCount = const Value.absent(),
    this.isImage = const Value.absent(),
    this.imageWidth = const Value.absent(),
    this.imageHeight = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EphemeralAttachmentsCompanion.insert({
    required String id,
    required String conversationId,
    required String fileName,
    required String mimeType,
    required String scratchPath,
    this.fileSizeBytes = const Value.absent(),
    this.chunkCount = const Value.absent(),
    this.isImage = const Value.absent(),
    this.imageWidth = const Value.absent(),
    this.imageHeight = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       conversationId = Value(conversationId),
       fileName = Value(fileName),
       mimeType = Value(mimeType),
       scratchPath = Value(scratchPath),
       createdAt = Value(createdAt);
  static Insertable<EphemeralAttachmentRow> custom({
    Expression<String>? id,
    Expression<String>? conversationId,
    Expression<String>? fileName,
    Expression<String>? mimeType,
    Expression<String>? scratchPath,
    Expression<int>? fileSizeBytes,
    Expression<int>? chunkCount,
    Expression<bool>? isImage,
    Expression<int>? imageWidth,
    Expression<int>? imageHeight,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (conversationId != null) 'conversation_id': conversationId,
      if (fileName != null) 'file_name': fileName,
      if (mimeType != null) 'mime_type': mimeType,
      if (scratchPath != null) 'scratch_path': scratchPath,
      if (fileSizeBytes != null) 'file_size_bytes': fileSizeBytes,
      if (chunkCount != null) 'chunk_count': chunkCount,
      if (isImage != null) 'is_image': isImage,
      if (imageWidth != null) 'image_width': imageWidth,
      if (imageHeight != null) 'image_height': imageHeight,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EphemeralAttachmentsCompanion copyWith({
    Value<String>? id,
    Value<String>? conversationId,
    Value<String>? fileName,
    Value<String>? mimeType,
    Value<String>? scratchPath,
    Value<int>? fileSizeBytes,
    Value<int>? chunkCount,
    Value<bool>? isImage,
    Value<int?>? imageWidth,
    Value<int?>? imageHeight,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return EphemeralAttachmentsCompanion(
      id: id ?? this.id,
      conversationId: conversationId ?? this.conversationId,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      scratchPath: scratchPath ?? this.scratchPath,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      chunkCount: chunkCount ?? this.chunkCount,
      isImage: isImage ?? this.isImage,
      imageWidth: imageWidth ?? this.imageWidth,
      imageHeight: imageHeight ?? this.imageHeight,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (conversationId.present) {
      map['conversation_id'] = Variable<String>(conversationId.value);
    }
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (mimeType.present) {
      map['mime_type'] = Variable<String>(mimeType.value);
    }
    if (scratchPath.present) {
      map['scratch_path'] = Variable<String>(scratchPath.value);
    }
    if (fileSizeBytes.present) {
      map['file_size_bytes'] = Variable<int>(fileSizeBytes.value);
    }
    if (chunkCount.present) {
      map['chunk_count'] = Variable<int>(chunkCount.value);
    }
    if (isImage.present) {
      map['is_image'] = Variable<bool>(isImage.value);
    }
    if (imageWidth.present) {
      map['image_width'] = Variable<int>(imageWidth.value);
    }
    if (imageHeight.present) {
      map['image_height'] = Variable<int>(imageHeight.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EphemeralAttachmentsCompanion(')
          ..write('id: $id, ')
          ..write('conversationId: $conversationId, ')
          ..write('fileName: $fileName, ')
          ..write('mimeType: $mimeType, ')
          ..write('scratchPath: $scratchPath, ')
          ..write('fileSizeBytes: $fileSizeBytes, ')
          ..write('chunkCount: $chunkCount, ')
          ..write('isImage: $isImage, ')
          ..write('imageWidth: $imageWidth, ')
          ..write('imageHeight: $imageHeight, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $CustomWorkflowsTable extends CustomWorkflows with TableInfo<$CustomWorkflowsTable, CustomWorkflowRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $CustomWorkflowsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta('description');
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _iconNameMeta = const VerificationMeta('iconName');
  @override
  late final GeneratedColumn<String> iconName = GeneratedColumn<String>(
    'icon_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('auto_awesome'),
  );
  static const VerificationMeta _promptTemplateMeta = const VerificationMeta('promptTemplate');
  @override
  late final GeneratedColumn<String> promptTemplate = GeneratedColumn<String>(
    'prompt_template',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _agentModeMeta = const VerificationMeta('agentMode');
  @override
  late final GeneratedColumn<String> agentMode = GeneratedColumn<String>(
    'agent_mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('document_only'),
  );
  static const VerificationMeta _scopeJsonMeta = const VerificationMeta('scopeJson');
  @override
  late final GeneratedColumn<String> scopeJson = GeneratedColumn<String>(
    'scope_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _outputFormatMeta = const VerificationMeta('outputFormat');
  @override
  late final GeneratedColumn<String> outputFormat = GeneratedColumn<String>(
    'output_format',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('markdown'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    description,
    iconName,
    promptTemplate,
    agentMode,
    scopeJson,
    outputFormat,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'custom_workflows';
  @override
  VerificationContext validateIntegrity(Insertable<CustomWorkflowRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(_descriptionMeta, description.isAcceptableOrUnknown(data['description']!, _descriptionMeta));
    }
    if (data.containsKey('icon_name')) {
      context.handle(_iconNameMeta, iconName.isAcceptableOrUnknown(data['icon_name']!, _iconNameMeta));
    }
    if (data.containsKey('prompt_template')) {
      context.handle(_promptTemplateMeta, promptTemplate.isAcceptableOrUnknown(data['prompt_template']!, _promptTemplateMeta));
    } else if (isInserting) {
      context.missing(_promptTemplateMeta);
    }
    if (data.containsKey('agent_mode')) {
      context.handle(_agentModeMeta, agentMode.isAcceptableOrUnknown(data['agent_mode']!, _agentModeMeta));
    }
    if (data.containsKey('scope_json')) {
      context.handle(_scopeJsonMeta, scopeJson.isAcceptableOrUnknown(data['scope_json']!, _scopeJsonMeta));
    }
    if (data.containsKey('output_format')) {
      context.handle(_outputFormatMeta, outputFormat.isAcceptableOrUnknown(data['output_format']!, _outputFormatMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  CustomWorkflowRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return CustomWorkflowRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      description: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}description'])!,
      iconName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}icon_name'])!,
      promptTemplate: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}prompt_template'])!,
      agentMode: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}agent_mode'])!,
      scopeJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}scope_json'])!,
      outputFormat: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}output_format'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $CustomWorkflowsTable createAlias(String alias) {
    return $CustomWorkflowsTable(attachedDatabase, alias);
  }
}

class CustomWorkflowRow extends DataClass implements Insertable<CustomWorkflowRow> {
  final String id;
  final String title;
  final String description;
  final String iconName;
  final String promptTemplate;
  final String agentMode;
  final String scopeJson;
  final String outputFormat;
  final DateTime createdAt;
  final DateTime updatedAt;
  const CustomWorkflowRow({
    required this.id,
    required this.title,
    required this.description,
    required this.iconName,
    required this.promptTemplate,
    required this.agentMode,
    required this.scopeJson,
    required this.outputFormat,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['description'] = Variable<String>(description);
    map['icon_name'] = Variable<String>(iconName);
    map['prompt_template'] = Variable<String>(promptTemplate);
    map['agent_mode'] = Variable<String>(agentMode);
    map['scope_json'] = Variable<String>(scopeJson);
    map['output_format'] = Variable<String>(outputFormat);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  CustomWorkflowsCompanion toCompanion(bool nullToAbsent) {
    return CustomWorkflowsCompanion(
      id: Value(id),
      title: Value(title),
      description: Value(description),
      iconName: Value(iconName),
      promptTemplate: Value(promptTemplate),
      agentMode: Value(agentMode),
      scopeJson: Value(scopeJson),
      outputFormat: Value(outputFormat),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory CustomWorkflowRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return CustomWorkflowRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String>(json['description']),
      iconName: serializer.fromJson<String>(json['iconName']),
      promptTemplate: serializer.fromJson<String>(json['promptTemplate']),
      agentMode: serializer.fromJson<String>(json['agentMode']),
      scopeJson: serializer.fromJson<String>(json['scopeJson']),
      outputFormat: serializer.fromJson<String>(json['outputFormat']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String>(description),
      'iconName': serializer.toJson<String>(iconName),
      'promptTemplate': serializer.toJson<String>(promptTemplate),
      'agentMode': serializer.toJson<String>(agentMode),
      'scopeJson': serializer.toJson<String>(scopeJson),
      'outputFormat': serializer.toJson<String>(outputFormat),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  CustomWorkflowRow copyWith({
    String? id,
    String? title,
    String? description,
    String? iconName,
    String? promptTemplate,
    String? agentMode,
    String? scopeJson,
    String? outputFormat,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => CustomWorkflowRow(
    id: id ?? this.id,
    title: title ?? this.title,
    description: description ?? this.description,
    iconName: iconName ?? this.iconName,
    promptTemplate: promptTemplate ?? this.promptTemplate,
    agentMode: agentMode ?? this.agentMode,
    scopeJson: scopeJson ?? this.scopeJson,
    outputFormat: outputFormat ?? this.outputFormat,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  CustomWorkflowRow copyWithCompanion(CustomWorkflowsCompanion data) {
    return CustomWorkflowRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present ? data.description.value : this.description,
      iconName: data.iconName.present ? data.iconName.value : this.iconName,
      promptTemplate: data.promptTemplate.present ? data.promptTemplate.value : this.promptTemplate,
      agentMode: data.agentMode.present ? data.agentMode.value : this.agentMode,
      scopeJson: data.scopeJson.present ? data.scopeJson.value : this.scopeJson,
      outputFormat: data.outputFormat.present ? data.outputFormat.value : this.outputFormat,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('CustomWorkflowRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('iconName: $iconName, ')
          ..write('promptTemplate: $promptTemplate, ')
          ..write('agentMode: $agentMode, ')
          ..write('scopeJson: $scopeJson, ')
          ..write('outputFormat: $outputFormat, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, title, description, iconName, promptTemplate, agentMode, scopeJson, outputFormat, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CustomWorkflowRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.description == this.description &&
          other.iconName == this.iconName &&
          other.promptTemplate == this.promptTemplate &&
          other.agentMode == this.agentMode &&
          other.scopeJson == this.scopeJson &&
          other.outputFormat == this.outputFormat &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class CustomWorkflowsCompanion extends UpdateCompanion<CustomWorkflowRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String> description;
  final Value<String> iconName;
  final Value<String> promptTemplate;
  final Value<String> agentMode;
  final Value<String> scopeJson;
  final Value<String> outputFormat;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const CustomWorkflowsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.description = const Value.absent(),
    this.iconName = const Value.absent(),
    this.promptTemplate = const Value.absent(),
    this.agentMode = const Value.absent(),
    this.scopeJson = const Value.absent(),
    this.outputFormat = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  CustomWorkflowsCompanion.insert({
    required String id,
    required String title,
    this.description = const Value.absent(),
    this.iconName = const Value.absent(),
    required String promptTemplate,
    this.agentMode = const Value.absent(),
    this.scopeJson = const Value.absent(),
    this.outputFormat = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       promptTemplate = Value(promptTemplate),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<CustomWorkflowRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? description,
    Expression<String>? iconName,
    Expression<String>? promptTemplate,
    Expression<String>? agentMode,
    Expression<String>? scopeJson,
    Expression<String>? outputFormat,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (iconName != null) 'icon_name': iconName,
      if (promptTemplate != null) 'prompt_template': promptTemplate,
      if (agentMode != null) 'agent_mode': agentMode,
      if (scopeJson != null) 'scope_json': scopeJson,
      if (outputFormat != null) 'output_format': outputFormat,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  CustomWorkflowsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String>? description,
    Value<String>? iconName,
    Value<String>? promptTemplate,
    Value<String>? agentMode,
    Value<String>? scopeJson,
    Value<String>? outputFormat,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return CustomWorkflowsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      iconName: iconName ?? this.iconName,
      promptTemplate: promptTemplate ?? this.promptTemplate,
      agentMode: agentMode ?? this.agentMode,
      scopeJson: scopeJson ?? this.scopeJson,
      outputFormat: outputFormat ?? this.outputFormat,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (iconName.present) {
      map['icon_name'] = Variable<String>(iconName.value);
    }
    if (promptTemplate.present) {
      map['prompt_template'] = Variable<String>(promptTemplate.value);
    }
    if (agentMode.present) {
      map['agent_mode'] = Variable<String>(agentMode.value);
    }
    if (scopeJson.present) {
      map['scope_json'] = Variable<String>(scopeJson.value);
    }
    if (outputFormat.present) {
      map['output_format'] = Variable<String>(outputFormat.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('CustomWorkflowsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('iconName: $iconName, ')
          ..write('promptTemplate: $promptTemplate, ')
          ..write('agentMode: $agentMode, ')
          ..write('scopeJson: $scopeJson, ')
          ..write('outputFormat: $outputFormat, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StudyFlashcardsTable extends StudyFlashcards with TableInfo<$StudyFlashcardsTable, StudyFlashcardRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StudyFlashcardsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _chunkIdMeta = const VerificationMeta('chunkId');
  @override
  late final GeneratedColumn<String> chunkId = GeneratedColumn<String>(
    'chunk_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES document_chunks (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _frontMeta = const VerificationMeta('front');
  @override
  late final GeneratedColumn<String> front = GeneratedColumn<String>(
    'front',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _backMeta = const VerificationMeta('back');
  @override
  late final GeneratedColumn<String> back = GeneratedColumn<String>(
    'back',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _hintMeta = const VerificationMeta('hint');
  @override
  late final GeneratedColumn<String> hint = GeneratedColumn<String>(
    'hint',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _dueAtMeta = const VerificationMeta('dueAt');
  @override
  late final GeneratedColumn<DateTime> dueAt = GeneratedColumn<DateTime>(
    'due_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _easeFactorMeta = const VerificationMeta('easeFactor');
  @override
  late final GeneratedColumn<double> easeFactor = GeneratedColumn<double>(
    'ease_factor',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(2.5),
  );
  static const VerificationMeta _intervalDaysMeta = const VerificationMeta('intervalDays');
  @override
  late final GeneratedColumn<int> intervalDays = GeneratedColumn<int>(
    'interval_days',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _repetitionsMeta = const VerificationMeta('repetitions');
  @override
  late final GeneratedColumn<int> repetitions = GeneratedColumn<int>(
    'repetitions',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    documentId,
    chunkId,
    front,
    back,
    hint,
    dueAt,
    easeFactor,
    intervalDays,
    repetitions,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'study_flashcards';
  @override
  VerificationContext validateIntegrity(Insertable<StudyFlashcardRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('chunk_id')) {
      context.handle(_chunkIdMeta, chunkId.isAcceptableOrUnknown(data['chunk_id']!, _chunkIdMeta));
    }
    if (data.containsKey('front')) {
      context.handle(_frontMeta, front.isAcceptableOrUnknown(data['front']!, _frontMeta));
    } else if (isInserting) {
      context.missing(_frontMeta);
    }
    if (data.containsKey('back')) {
      context.handle(_backMeta, back.isAcceptableOrUnknown(data['back']!, _backMeta));
    } else if (isInserting) {
      context.missing(_backMeta);
    }
    if (data.containsKey('hint')) {
      context.handle(_hintMeta, hint.isAcceptableOrUnknown(data['hint']!, _hintMeta));
    }
    if (data.containsKey('due_at')) {
      context.handle(_dueAtMeta, dueAt.isAcceptableOrUnknown(data['due_at']!, _dueAtMeta));
    } else if (isInserting) {
      context.missing(_dueAtMeta);
    }
    if (data.containsKey('ease_factor')) {
      context.handle(_easeFactorMeta, easeFactor.isAcceptableOrUnknown(data['ease_factor']!, _easeFactorMeta));
    }
    if (data.containsKey('interval_days')) {
      context.handle(_intervalDaysMeta, intervalDays.isAcceptableOrUnknown(data['interval_days']!, _intervalDaysMeta));
    }
    if (data.containsKey('repetitions')) {
      context.handle(_repetitionsMeta, repetitions.isAcceptableOrUnknown(data['repetitions']!, _repetitionsMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  StudyFlashcardRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StudyFlashcardRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      chunkId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}chunk_id']),
      front: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}front'])!,
      back: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}back'])!,
      hint: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}hint']),
      dueAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}due_at'])!,
      easeFactor: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}ease_factor'])!,
      intervalDays: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}interval_days'])!,
      repetitions: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}repetitions'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $StudyFlashcardsTable createAlias(String alias) {
    return $StudyFlashcardsTable(attachedDatabase, alias);
  }
}

class StudyFlashcardRow extends DataClass implements Insertable<StudyFlashcardRow> {
  final String id;
  final String documentId;
  final String? chunkId;
  final String front;
  final String back;
  final String? hint;
  final DateTime dueAt;
  final double easeFactor;
  final int intervalDays;
  final int repetitions;
  final DateTime createdAt;
  final DateTime updatedAt;
  const StudyFlashcardRow({
    required this.id,
    required this.documentId,
    this.chunkId,
    required this.front,
    required this.back,
    this.hint,
    required this.dueAt,
    required this.easeFactor,
    required this.intervalDays,
    required this.repetitions,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['document_id'] = Variable<String>(documentId);
    if (!nullToAbsent || chunkId != null) {
      map['chunk_id'] = Variable<String>(chunkId);
    }
    map['front'] = Variable<String>(front);
    map['back'] = Variable<String>(back);
    if (!nullToAbsent || hint != null) {
      map['hint'] = Variable<String>(hint);
    }
    map['due_at'] = Variable<DateTime>(dueAt);
    map['ease_factor'] = Variable<double>(easeFactor);
    map['interval_days'] = Variable<int>(intervalDays);
    map['repetitions'] = Variable<int>(repetitions);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  StudyFlashcardsCompanion toCompanion(bool nullToAbsent) {
    return StudyFlashcardsCompanion(
      id: Value(id),
      documentId: Value(documentId),
      chunkId: chunkId == null && nullToAbsent ? const Value.absent() : Value(chunkId),
      front: Value(front),
      back: Value(back),
      hint: hint == null && nullToAbsent ? const Value.absent() : Value(hint),
      dueAt: Value(dueAt),
      easeFactor: Value(easeFactor),
      intervalDays: Value(intervalDays),
      repetitions: Value(repetitions),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory StudyFlashcardRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StudyFlashcardRow(
      id: serializer.fromJson<String>(json['id']),
      documentId: serializer.fromJson<String>(json['documentId']),
      chunkId: serializer.fromJson<String?>(json['chunkId']),
      front: serializer.fromJson<String>(json['front']),
      back: serializer.fromJson<String>(json['back']),
      hint: serializer.fromJson<String?>(json['hint']),
      dueAt: serializer.fromJson<DateTime>(json['dueAt']),
      easeFactor: serializer.fromJson<double>(json['easeFactor']),
      intervalDays: serializer.fromJson<int>(json['intervalDays']),
      repetitions: serializer.fromJson<int>(json['repetitions']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'documentId': serializer.toJson<String>(documentId),
      'chunkId': serializer.toJson<String?>(chunkId),
      'front': serializer.toJson<String>(front),
      'back': serializer.toJson<String>(back),
      'hint': serializer.toJson<String?>(hint),
      'dueAt': serializer.toJson<DateTime>(dueAt),
      'easeFactor': serializer.toJson<double>(easeFactor),
      'intervalDays': serializer.toJson<int>(intervalDays),
      'repetitions': serializer.toJson<int>(repetitions),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  StudyFlashcardRow copyWith({
    String? id,
    String? documentId,
    Value<String?> chunkId = const Value.absent(),
    String? front,
    String? back,
    Value<String?> hint = const Value.absent(),
    DateTime? dueAt,
    double? easeFactor,
    int? intervalDays,
    int? repetitions,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => StudyFlashcardRow(
    id: id ?? this.id,
    documentId: documentId ?? this.documentId,
    chunkId: chunkId.present ? chunkId.value : this.chunkId,
    front: front ?? this.front,
    back: back ?? this.back,
    hint: hint.present ? hint.value : this.hint,
    dueAt: dueAt ?? this.dueAt,
    easeFactor: easeFactor ?? this.easeFactor,
    intervalDays: intervalDays ?? this.intervalDays,
    repetitions: repetitions ?? this.repetitions,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  StudyFlashcardRow copyWithCompanion(StudyFlashcardsCompanion data) {
    return StudyFlashcardRow(
      id: data.id.present ? data.id.value : this.id,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      chunkId: data.chunkId.present ? data.chunkId.value : this.chunkId,
      front: data.front.present ? data.front.value : this.front,
      back: data.back.present ? data.back.value : this.back,
      hint: data.hint.present ? data.hint.value : this.hint,
      dueAt: data.dueAt.present ? data.dueAt.value : this.dueAt,
      easeFactor: data.easeFactor.present ? data.easeFactor.value : this.easeFactor,
      intervalDays: data.intervalDays.present ? data.intervalDays.value : this.intervalDays,
      repetitions: data.repetitions.present ? data.repetitions.value : this.repetitions,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StudyFlashcardRow(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('front: $front, ')
          ..write('back: $back, ')
          ..write('hint: $hint, ')
          ..write('dueAt: $dueAt, ')
          ..write('easeFactor: $easeFactor, ')
          ..write('intervalDays: $intervalDays, ')
          ..write('repetitions: $repetitions, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, documentId, chunkId, front, back, hint, dueAt, easeFactor, intervalDays, repetitions, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StudyFlashcardRow &&
          other.id == this.id &&
          other.documentId == this.documentId &&
          other.chunkId == this.chunkId &&
          other.front == this.front &&
          other.back == this.back &&
          other.hint == this.hint &&
          other.dueAt == this.dueAt &&
          other.easeFactor == this.easeFactor &&
          other.intervalDays == this.intervalDays &&
          other.repetitions == this.repetitions &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class StudyFlashcardsCompanion extends UpdateCompanion<StudyFlashcardRow> {
  final Value<String> id;
  final Value<String> documentId;
  final Value<String?> chunkId;
  final Value<String> front;
  final Value<String> back;
  final Value<String?> hint;
  final Value<DateTime> dueAt;
  final Value<double> easeFactor;
  final Value<int> intervalDays;
  final Value<int> repetitions;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const StudyFlashcardsCompanion({
    this.id = const Value.absent(),
    this.documentId = const Value.absent(),
    this.chunkId = const Value.absent(),
    this.front = const Value.absent(),
    this.back = const Value.absent(),
    this.hint = const Value.absent(),
    this.dueAt = const Value.absent(),
    this.easeFactor = const Value.absent(),
    this.intervalDays = const Value.absent(),
    this.repetitions = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StudyFlashcardsCompanion.insert({
    required String id,
    required String documentId,
    this.chunkId = const Value.absent(),
    required String front,
    required String back,
    this.hint = const Value.absent(),
    required DateTime dueAt,
    this.easeFactor = const Value.absent(),
    this.intervalDays = const Value.absent(),
    this.repetitions = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       documentId = Value(documentId),
       front = Value(front),
       back = Value(back),
       dueAt = Value(dueAt),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<StudyFlashcardRow> custom({
    Expression<String>? id,
    Expression<String>? documentId,
    Expression<String>? chunkId,
    Expression<String>? front,
    Expression<String>? back,
    Expression<String>? hint,
    Expression<DateTime>? dueAt,
    Expression<double>? easeFactor,
    Expression<int>? intervalDays,
    Expression<int>? repetitions,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (documentId != null) 'document_id': documentId,
      if (chunkId != null) 'chunk_id': chunkId,
      if (front != null) 'front': front,
      if (back != null) 'back': back,
      if (hint != null) 'hint': hint,
      if (dueAt != null) 'due_at': dueAt,
      if (easeFactor != null) 'ease_factor': easeFactor,
      if (intervalDays != null) 'interval_days': intervalDays,
      if (repetitions != null) 'repetitions': repetitions,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StudyFlashcardsCompanion copyWith({
    Value<String>? id,
    Value<String>? documentId,
    Value<String?>? chunkId,
    Value<String>? front,
    Value<String>? back,
    Value<String?>? hint,
    Value<DateTime>? dueAt,
    Value<double>? easeFactor,
    Value<int>? intervalDays,
    Value<int>? repetitions,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return StudyFlashcardsCompanion(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      chunkId: chunkId ?? this.chunkId,
      front: front ?? this.front,
      back: back ?? this.back,
      hint: hint ?? this.hint,
      dueAt: dueAt ?? this.dueAt,
      easeFactor: easeFactor ?? this.easeFactor,
      intervalDays: intervalDays ?? this.intervalDays,
      repetitions: repetitions ?? this.repetitions,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (chunkId.present) {
      map['chunk_id'] = Variable<String>(chunkId.value);
    }
    if (front.present) {
      map['front'] = Variable<String>(front.value);
    }
    if (back.present) {
      map['back'] = Variable<String>(back.value);
    }
    if (hint.present) {
      map['hint'] = Variable<String>(hint.value);
    }
    if (dueAt.present) {
      map['due_at'] = Variable<DateTime>(dueAt.value);
    }
    if (easeFactor.present) {
      map['ease_factor'] = Variable<double>(easeFactor.value);
    }
    if (intervalDays.present) {
      map['interval_days'] = Variable<int>(intervalDays.value);
    }
    if (repetitions.present) {
      map['repetitions'] = Variable<int>(repetitions.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StudyFlashcardsCompanion(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('chunkId: $chunkId, ')
          ..write('front: $front, ')
          ..write('back: $back, ')
          ..write('hint: $hint, ')
          ..write('dueAt: $dueAt, ')
          ..write('easeFactor: $easeFactor, ')
          ..write('intervalDays: $intervalDays, ')
          ..write('repetitions: $repetitions, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $DocumentRevisionSnapshotsTable extends DocumentRevisionSnapshots
    with TableInfo<$DocumentRevisionSnapshotsTable, DocumentRevisionSnapshotRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DocumentRevisionSnapshotsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _documentIdMeta = const VerificationMeta('documentId');
  @override
  late final GeneratedColumn<String> documentId = GeneratedColumn<String>(
    'document_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES indexed_documents (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _contentHashMeta = const VerificationMeta('contentHash');
  @override
  late final GeneratedColumn<String> contentHash = GeneratedColumn<String>(
    'content_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _compressedTextMeta = const VerificationMeta('compressedText');
  @override
  late final GeneratedColumn<Uint8List> compressedText = GeneratedColumn<Uint8List>(
    'compressed_text',
    aliasedName,
    false,
    type: DriftSqlType.blob,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _capturedAtMeta = const VerificationMeta('capturedAt');
  @override
  late final GeneratedColumn<DateTime> capturedAt = GeneratedColumn<DateTime>(
    'captured_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, documentId, contentHash, compressedText, capturedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'document_revision_snapshots';
  @override
  VerificationContext validateIntegrity(Insertable<DocumentRevisionSnapshotRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('document_id')) {
      context.handle(_documentIdMeta, documentId.isAcceptableOrUnknown(data['document_id']!, _documentIdMeta));
    } else if (isInserting) {
      context.missing(_documentIdMeta);
    }
    if (data.containsKey('content_hash')) {
      context.handle(_contentHashMeta, contentHash.isAcceptableOrUnknown(data['content_hash']!, _contentHashMeta));
    } else if (isInserting) {
      context.missing(_contentHashMeta);
    }
    if (data.containsKey('compressed_text')) {
      context.handle(_compressedTextMeta, compressedText.isAcceptableOrUnknown(data['compressed_text']!, _compressedTextMeta));
    } else if (isInserting) {
      context.missing(_compressedTextMeta);
    }
    if (data.containsKey('captured_at')) {
      context.handle(_capturedAtMeta, capturedAt.isAcceptableOrUnknown(data['captured_at']!, _capturedAtMeta));
    } else if (isInserting) {
      context.missing(_capturedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DocumentRevisionSnapshotRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DocumentRevisionSnapshotRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      documentId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}document_id'])!,
      contentHash: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}content_hash'])!,
      compressedText: attachedDatabase.typeMapping.read(DriftSqlType.blob, data['${effectivePrefix}compressed_text'])!,
      capturedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}captured_at'])!,
    );
  }

  @override
  $DocumentRevisionSnapshotsTable createAlias(String alias) {
    return $DocumentRevisionSnapshotsTable(attachedDatabase, alias);
  }
}

class DocumentRevisionSnapshotRow extends DataClass implements Insertable<DocumentRevisionSnapshotRow> {
  final String id;
  final String documentId;
  final String contentHash;
  final Uint8List compressedText;
  final DateTime capturedAt;
  const DocumentRevisionSnapshotRow({
    required this.id,
    required this.documentId,
    required this.contentHash,
    required this.compressedText,
    required this.capturedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['document_id'] = Variable<String>(documentId);
    map['content_hash'] = Variable<String>(contentHash);
    map['compressed_text'] = Variable<Uint8List>(compressedText);
    map['captured_at'] = Variable<DateTime>(capturedAt);
    return map;
  }

  DocumentRevisionSnapshotsCompanion toCompanion(bool nullToAbsent) {
    return DocumentRevisionSnapshotsCompanion(
      id: Value(id),
      documentId: Value(documentId),
      contentHash: Value(contentHash),
      compressedText: Value(compressedText),
      capturedAt: Value(capturedAt),
    );
  }

  factory DocumentRevisionSnapshotRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DocumentRevisionSnapshotRow(
      id: serializer.fromJson<String>(json['id']),
      documentId: serializer.fromJson<String>(json['documentId']),
      contentHash: serializer.fromJson<String>(json['contentHash']),
      compressedText: serializer.fromJson<Uint8List>(json['compressedText']),
      capturedAt: serializer.fromJson<DateTime>(json['capturedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'documentId': serializer.toJson<String>(documentId),
      'contentHash': serializer.toJson<String>(contentHash),
      'compressedText': serializer.toJson<Uint8List>(compressedText),
      'capturedAt': serializer.toJson<DateTime>(capturedAt),
    };
  }

  DocumentRevisionSnapshotRow copyWith({
    String? id,
    String? documentId,
    String? contentHash,
    Uint8List? compressedText,
    DateTime? capturedAt,
  }) => DocumentRevisionSnapshotRow(
    id: id ?? this.id,
    documentId: documentId ?? this.documentId,
    contentHash: contentHash ?? this.contentHash,
    compressedText: compressedText ?? this.compressedText,
    capturedAt: capturedAt ?? this.capturedAt,
  );
  DocumentRevisionSnapshotRow copyWithCompanion(DocumentRevisionSnapshotsCompanion data) {
    return DocumentRevisionSnapshotRow(
      id: data.id.present ? data.id.value : this.id,
      documentId: data.documentId.present ? data.documentId.value : this.documentId,
      contentHash: data.contentHash.present ? data.contentHash.value : this.contentHash,
      compressedText: data.compressedText.present ? data.compressedText.value : this.compressedText,
      capturedAt: data.capturedAt.present ? data.capturedAt.value : this.capturedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DocumentRevisionSnapshotRow(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('contentHash: $contentHash, ')
          ..write('compressedText: $compressedText, ')
          ..write('capturedAt: $capturedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, documentId, contentHash, $driftBlobEquality.hash(compressedText), capturedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DocumentRevisionSnapshotRow &&
          other.id == this.id &&
          other.documentId == this.documentId &&
          other.contentHash == this.contentHash &&
          $driftBlobEquality.equals(other.compressedText, this.compressedText) &&
          other.capturedAt == this.capturedAt);
}

class DocumentRevisionSnapshotsCompanion extends UpdateCompanion<DocumentRevisionSnapshotRow> {
  final Value<String> id;
  final Value<String> documentId;
  final Value<String> contentHash;
  final Value<Uint8List> compressedText;
  final Value<DateTime> capturedAt;
  final Value<int> rowid;
  const DocumentRevisionSnapshotsCompanion({
    this.id = const Value.absent(),
    this.documentId = const Value.absent(),
    this.contentHash = const Value.absent(),
    this.compressedText = const Value.absent(),
    this.capturedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DocumentRevisionSnapshotsCompanion.insert({
    required String id,
    required String documentId,
    required String contentHash,
    required Uint8List compressedText,
    required DateTime capturedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       documentId = Value(documentId),
       contentHash = Value(contentHash),
       compressedText = Value(compressedText),
       capturedAt = Value(capturedAt);
  static Insertable<DocumentRevisionSnapshotRow> custom({
    Expression<String>? id,
    Expression<String>? documentId,
    Expression<String>? contentHash,
    Expression<Uint8List>? compressedText,
    Expression<DateTime>? capturedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (documentId != null) 'document_id': documentId,
      if (contentHash != null) 'content_hash': contentHash,
      if (compressedText != null) 'compressed_text': compressedText,
      if (capturedAt != null) 'captured_at': capturedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DocumentRevisionSnapshotsCompanion copyWith({
    Value<String>? id,
    Value<String>? documentId,
    Value<String>? contentHash,
    Value<Uint8List>? compressedText,
    Value<DateTime>? capturedAt,
    Value<int>? rowid,
  }) {
    return DocumentRevisionSnapshotsCompanion(
      id: id ?? this.id,
      documentId: documentId ?? this.documentId,
      contentHash: contentHash ?? this.contentHash,
      compressedText: compressedText ?? this.compressedText,
      capturedAt: capturedAt ?? this.capturedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (documentId.present) {
      map['document_id'] = Variable<String>(documentId.value);
    }
    if (contentHash.present) {
      map['content_hash'] = Variable<String>(contentHash.value);
    }
    if (compressedText.present) {
      map['compressed_text'] = Variable<Uint8List>(compressedText.value);
    }
    if (capturedAt.present) {
      map['captured_at'] = Variable<DateTime>(capturedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DocumentRevisionSnapshotsCompanion(')
          ..write('id: $id, ')
          ..write('documentId: $documentId, ')
          ..write('contentHash: $contentHash, ')
          ..write('compressedText: $compressedText, ')
          ..write('capturedAt: $capturedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncPeersTable extends SyncPeers with TableInfo<$SyncPeersTable, SyncPeerRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncPeersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _peerIdMeta = const VerificationMeta('peerId');
  @override
  late final GeneratedColumn<String> peerId = GeneratedColumn<String>(
    'peer_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta('displayName');
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _publicKeyHexMeta = const VerificationMeta('publicKeyHex');
  @override
  late final GeneratedColumn<String> publicKeyHex = GeneratedColumn<String>(
    'public_key_hex',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _lastSyncedAtMeta = const VerificationMeta('lastSyncedAt');
  @override
  late final GeneratedColumn<DateTime> lastSyncedAt = GeneratedColumn<DateTime>(
    'last_synced_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [peerId, displayName, publicKeyHex, lastSyncedAt, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_peers';
  @override
  VerificationContext validateIntegrity(Insertable<SyncPeerRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('peer_id')) {
      context.handle(_peerIdMeta, peerId.isAcceptableOrUnknown(data['peer_id']!, _peerIdMeta));
    } else if (isInserting) {
      context.missing(_peerIdMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(_displayNameMeta, displayName.isAcceptableOrUnknown(data['display_name']!, _displayNameMeta));
    } else if (isInserting) {
      context.missing(_displayNameMeta);
    }
    if (data.containsKey('public_key_hex')) {
      context.handle(_publicKeyHexMeta, publicKeyHex.isAcceptableOrUnknown(data['public_key_hex']!, _publicKeyHexMeta));
    } else if (isInserting) {
      context.missing(_publicKeyHexMeta);
    }
    if (data.containsKey('last_synced_at')) {
      context.handle(_lastSyncedAtMeta, lastSyncedAt.isAcceptableOrUnknown(data['last_synced_at']!, _lastSyncedAtMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {peerId};
  @override
  SyncPeerRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncPeerRow(
      peerId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}peer_id'])!,
      displayName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}display_name'])!,
      publicKeyHex: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}public_key_hex'])!,
      lastSyncedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}last_synced_at']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $SyncPeersTable createAlias(String alias) {
    return $SyncPeersTable(attachedDatabase, alias);
  }
}

class SyncPeerRow extends DataClass implements Insertable<SyncPeerRow> {
  final String peerId;
  final String displayName;
  final String publicKeyHex;
  final DateTime? lastSyncedAt;
  final DateTime createdAt;
  const SyncPeerRow({
    required this.peerId,
    required this.displayName,
    required this.publicKeyHex,
    this.lastSyncedAt,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['peer_id'] = Variable<String>(peerId);
    map['display_name'] = Variable<String>(displayName);
    map['public_key_hex'] = Variable<String>(publicKeyHex);
    if (!nullToAbsent || lastSyncedAt != null) {
      map['last_synced_at'] = Variable<DateTime>(lastSyncedAt);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SyncPeersCompanion toCompanion(bool nullToAbsent) {
    return SyncPeersCompanion(
      peerId: Value(peerId),
      displayName: Value(displayName),
      publicKeyHex: Value(publicKeyHex),
      lastSyncedAt: lastSyncedAt == null && nullToAbsent ? const Value.absent() : Value(lastSyncedAt),
      createdAt: Value(createdAt),
    );
  }

  factory SyncPeerRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncPeerRow(
      peerId: serializer.fromJson<String>(json['peerId']),
      displayName: serializer.fromJson<String>(json['displayName']),
      publicKeyHex: serializer.fromJson<String>(json['publicKeyHex']),
      lastSyncedAt: serializer.fromJson<DateTime?>(json['lastSyncedAt']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'peerId': serializer.toJson<String>(peerId),
      'displayName': serializer.toJson<String>(displayName),
      'publicKeyHex': serializer.toJson<String>(publicKeyHex),
      'lastSyncedAt': serializer.toJson<DateTime?>(lastSyncedAt),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SyncPeerRow copyWith({
    String? peerId,
    String? displayName,
    String? publicKeyHex,
    Value<DateTime?> lastSyncedAt = const Value.absent(),
    DateTime? createdAt,
  }) => SyncPeerRow(
    peerId: peerId ?? this.peerId,
    displayName: displayName ?? this.displayName,
    publicKeyHex: publicKeyHex ?? this.publicKeyHex,
    lastSyncedAt: lastSyncedAt.present ? lastSyncedAt.value : this.lastSyncedAt,
    createdAt: createdAt ?? this.createdAt,
  );
  SyncPeerRow copyWithCompanion(SyncPeersCompanion data) {
    return SyncPeerRow(
      peerId: data.peerId.present ? data.peerId.value : this.peerId,
      displayName: data.displayName.present ? data.displayName.value : this.displayName,
      publicKeyHex: data.publicKeyHex.present ? data.publicKeyHex.value : this.publicKeyHex,
      lastSyncedAt: data.lastSyncedAt.present ? data.lastSyncedAt.value : this.lastSyncedAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncPeerRow(')
          ..write('peerId: $peerId, ')
          ..write('displayName: $displayName, ')
          ..write('publicKeyHex: $publicKeyHex, ')
          ..write('lastSyncedAt: $lastSyncedAt, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(peerId, displayName, publicKeyHex, lastSyncedAt, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncPeerRow &&
          other.peerId == this.peerId &&
          other.displayName == this.displayName &&
          other.publicKeyHex == this.publicKeyHex &&
          other.lastSyncedAt == this.lastSyncedAt &&
          other.createdAt == this.createdAt);
}

class SyncPeersCompanion extends UpdateCompanion<SyncPeerRow> {
  final Value<String> peerId;
  final Value<String> displayName;
  final Value<String> publicKeyHex;
  final Value<DateTime?> lastSyncedAt;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const SyncPeersCompanion({
    this.peerId = const Value.absent(),
    this.displayName = const Value.absent(),
    this.publicKeyHex = const Value.absent(),
    this.lastSyncedAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncPeersCompanion.insert({
    required String peerId,
    required String displayName,
    required String publicKeyHex,
    this.lastSyncedAt = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : peerId = Value(peerId),
       displayName = Value(displayName),
       publicKeyHex = Value(publicKeyHex),
       createdAt = Value(createdAt);
  static Insertable<SyncPeerRow> custom({
    Expression<String>? peerId,
    Expression<String>? displayName,
    Expression<String>? publicKeyHex,
    Expression<DateTime>? lastSyncedAt,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (peerId != null) 'peer_id': peerId,
      if (displayName != null) 'display_name': displayName,
      if (publicKeyHex != null) 'public_key_hex': publicKeyHex,
      if (lastSyncedAt != null) 'last_synced_at': lastSyncedAt,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncPeersCompanion copyWith({
    Value<String>? peerId,
    Value<String>? displayName,
    Value<String>? publicKeyHex,
    Value<DateTime?>? lastSyncedAt,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return SyncPeersCompanion(
      peerId: peerId ?? this.peerId,
      displayName: displayName ?? this.displayName,
      publicKeyHex: publicKeyHex ?? this.publicKeyHex,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (peerId.present) {
      map['peer_id'] = Variable<String>(peerId.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (publicKeyHex.present) {
      map['public_key_hex'] = Variable<String>(publicKeyHex.value);
    }
    if (lastSyncedAt.present) {
      map['last_synced_at'] = Variable<DateTime>(lastSyncedAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncPeersCompanion(')
          ..write('peerId: $peerId, ')
          ..write('displayName: $displayName, ')
          ..write('publicKeyHex: $publicKeyHex, ')
          ..write('lastSyncedAt: $lastSyncedAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SyncCrdtOplogTable extends SyncCrdtOplog with TableInfo<$SyncCrdtOplogTable, SyncCrdtOpRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SyncCrdtOplogTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _opIdMeta = const VerificationMeta('opId');
  @override
  late final GeneratedColumn<String> opId = GeneratedColumn<String>(
    'op_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _peerIdMeta = const VerificationMeta('peerId');
  @override
  late final GeneratedColumn<String> peerId = GeneratedColumn<String>(
    'peer_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES sync_peers (peer_id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _hlcTimestampMeta = const VerificationMeta('hlcTimestamp');
  @override
  late final GeneratedColumn<int> hlcTimestamp = GeneratedColumn<int>(
    'hlc_timestamp',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityTypeMeta = const VerificationMeta('entityType');
  @override
  late final GeneratedColumn<String> entityType = GeneratedColumn<String>(
    'entity_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityIdMeta = const VerificationMeta('entityId');
  @override
  late final GeneratedColumn<String> entityId = GeneratedColumn<String>(
    'entity_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadJsonMeta = const VerificationMeta('payloadJson');
  @override
  late final GeneratedColumn<String> payloadJson = GeneratedColumn<String>(
    'payload_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _signatureHexMeta = const VerificationMeta('signatureHex');
  @override
  late final GeneratedColumn<String> signatureHex = GeneratedColumn<String>(
    'signature_hex',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _appliedAtMeta = const VerificationMeta('appliedAt');
  @override
  late final GeneratedColumn<DateTime> appliedAt = GeneratedColumn<DateTime>(
    'applied_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [opId, peerId, hlcTimestamp, entityType, entityId, payloadJson, signatureHex, appliedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'sync_crdt_oplog';
  @override
  VerificationContext validateIntegrity(Insertable<SyncCrdtOpRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('op_id')) {
      context.handle(_opIdMeta, opId.isAcceptableOrUnknown(data['op_id']!, _opIdMeta));
    } else if (isInserting) {
      context.missing(_opIdMeta);
    }
    if (data.containsKey('peer_id')) {
      context.handle(_peerIdMeta, peerId.isAcceptableOrUnknown(data['peer_id']!, _peerIdMeta));
    } else if (isInserting) {
      context.missing(_peerIdMeta);
    }
    if (data.containsKey('hlc_timestamp')) {
      context.handle(_hlcTimestampMeta, hlcTimestamp.isAcceptableOrUnknown(data['hlc_timestamp']!, _hlcTimestampMeta));
    } else if (isInserting) {
      context.missing(_hlcTimestampMeta);
    }
    if (data.containsKey('entity_type')) {
      context.handle(_entityTypeMeta, entityType.isAcceptableOrUnknown(data['entity_type']!, _entityTypeMeta));
    } else if (isInserting) {
      context.missing(_entityTypeMeta);
    }
    if (data.containsKey('entity_id')) {
      context.handle(_entityIdMeta, entityId.isAcceptableOrUnknown(data['entity_id']!, _entityIdMeta));
    } else if (isInserting) {
      context.missing(_entityIdMeta);
    }
    if (data.containsKey('payload_json')) {
      context.handle(_payloadJsonMeta, payloadJson.isAcceptableOrUnknown(data['payload_json']!, _payloadJsonMeta));
    } else if (isInserting) {
      context.missing(_payloadJsonMeta);
    }
    if (data.containsKey('signature_hex')) {
      context.handle(_signatureHexMeta, signatureHex.isAcceptableOrUnknown(data['signature_hex']!, _signatureHexMeta));
    } else if (isInserting) {
      context.missing(_signatureHexMeta);
    }
    if (data.containsKey('applied_at')) {
      context.handle(_appliedAtMeta, appliedAt.isAcceptableOrUnknown(data['applied_at']!, _appliedAtMeta));
    } else if (isInserting) {
      context.missing(_appliedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {opId};
  @override
  SyncCrdtOpRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SyncCrdtOpRow(
      opId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}op_id'])!,
      peerId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}peer_id'])!,
      hlcTimestamp: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}hlc_timestamp'])!,
      entityType: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}entity_type'])!,
      entityId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}entity_id'])!,
      payloadJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}payload_json'])!,
      signatureHex: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}signature_hex'])!,
      appliedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}applied_at'])!,
    );
  }

  @override
  $SyncCrdtOplogTable createAlias(String alias) {
    return $SyncCrdtOplogTable(attachedDatabase, alias);
  }
}

class SyncCrdtOpRow extends DataClass implements Insertable<SyncCrdtOpRow> {
  final String opId;
  final String peerId;
  final int hlcTimestamp;
  final String entityType;
  final String entityId;
  final String payloadJson;
  final String signatureHex;
  final DateTime appliedAt;
  const SyncCrdtOpRow({
    required this.opId,
    required this.peerId,
    required this.hlcTimestamp,
    required this.entityType,
    required this.entityId,
    required this.payloadJson,
    required this.signatureHex,
    required this.appliedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['op_id'] = Variable<String>(opId);
    map['peer_id'] = Variable<String>(peerId);
    map['hlc_timestamp'] = Variable<int>(hlcTimestamp);
    map['entity_type'] = Variable<String>(entityType);
    map['entity_id'] = Variable<String>(entityId);
    map['payload_json'] = Variable<String>(payloadJson);
    map['signature_hex'] = Variable<String>(signatureHex);
    map['applied_at'] = Variable<DateTime>(appliedAt);
    return map;
  }

  SyncCrdtOplogCompanion toCompanion(bool nullToAbsent) {
    return SyncCrdtOplogCompanion(
      opId: Value(opId),
      peerId: Value(peerId),
      hlcTimestamp: Value(hlcTimestamp),
      entityType: Value(entityType),
      entityId: Value(entityId),
      payloadJson: Value(payloadJson),
      signatureHex: Value(signatureHex),
      appliedAt: Value(appliedAt),
    );
  }

  factory SyncCrdtOpRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SyncCrdtOpRow(
      opId: serializer.fromJson<String>(json['opId']),
      peerId: serializer.fromJson<String>(json['peerId']),
      hlcTimestamp: serializer.fromJson<int>(json['hlcTimestamp']),
      entityType: serializer.fromJson<String>(json['entityType']),
      entityId: serializer.fromJson<String>(json['entityId']),
      payloadJson: serializer.fromJson<String>(json['payloadJson']),
      signatureHex: serializer.fromJson<String>(json['signatureHex']),
      appliedAt: serializer.fromJson<DateTime>(json['appliedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'opId': serializer.toJson<String>(opId),
      'peerId': serializer.toJson<String>(peerId),
      'hlcTimestamp': serializer.toJson<int>(hlcTimestamp),
      'entityType': serializer.toJson<String>(entityType),
      'entityId': serializer.toJson<String>(entityId),
      'payloadJson': serializer.toJson<String>(payloadJson),
      'signatureHex': serializer.toJson<String>(signatureHex),
      'appliedAt': serializer.toJson<DateTime>(appliedAt),
    };
  }

  SyncCrdtOpRow copyWith({
    String? opId,
    String? peerId,
    int? hlcTimestamp,
    String? entityType,
    String? entityId,
    String? payloadJson,
    String? signatureHex,
    DateTime? appliedAt,
  }) => SyncCrdtOpRow(
    opId: opId ?? this.opId,
    peerId: peerId ?? this.peerId,
    hlcTimestamp: hlcTimestamp ?? this.hlcTimestamp,
    entityType: entityType ?? this.entityType,
    entityId: entityId ?? this.entityId,
    payloadJson: payloadJson ?? this.payloadJson,
    signatureHex: signatureHex ?? this.signatureHex,
    appliedAt: appliedAt ?? this.appliedAt,
  );
  SyncCrdtOpRow copyWithCompanion(SyncCrdtOplogCompanion data) {
    return SyncCrdtOpRow(
      opId: data.opId.present ? data.opId.value : this.opId,
      peerId: data.peerId.present ? data.peerId.value : this.peerId,
      hlcTimestamp: data.hlcTimestamp.present ? data.hlcTimestamp.value : this.hlcTimestamp,
      entityType: data.entityType.present ? data.entityType.value : this.entityType,
      entityId: data.entityId.present ? data.entityId.value : this.entityId,
      payloadJson: data.payloadJson.present ? data.payloadJson.value : this.payloadJson,
      signatureHex: data.signatureHex.present ? data.signatureHex.value : this.signatureHex,
      appliedAt: data.appliedAt.present ? data.appliedAt.value : this.appliedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SyncCrdtOpRow(')
          ..write('opId: $opId, ')
          ..write('peerId: $peerId, ')
          ..write('hlcTimestamp: $hlcTimestamp, ')
          ..write('entityType: $entityType, ')
          ..write('entityId: $entityId, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('signatureHex: $signatureHex, ')
          ..write('appliedAt: $appliedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(opId, peerId, hlcTimestamp, entityType, entityId, payloadJson, signatureHex, appliedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncCrdtOpRow &&
          other.opId == this.opId &&
          other.peerId == this.peerId &&
          other.hlcTimestamp == this.hlcTimestamp &&
          other.entityType == this.entityType &&
          other.entityId == this.entityId &&
          other.payloadJson == this.payloadJson &&
          other.signatureHex == this.signatureHex &&
          other.appliedAt == this.appliedAt);
}

class SyncCrdtOplogCompanion extends UpdateCompanion<SyncCrdtOpRow> {
  final Value<String> opId;
  final Value<String> peerId;
  final Value<int> hlcTimestamp;
  final Value<String> entityType;
  final Value<String> entityId;
  final Value<String> payloadJson;
  final Value<String> signatureHex;
  final Value<DateTime> appliedAt;
  final Value<int> rowid;
  const SyncCrdtOplogCompanion({
    this.opId = const Value.absent(),
    this.peerId = const Value.absent(),
    this.hlcTimestamp = const Value.absent(),
    this.entityType = const Value.absent(),
    this.entityId = const Value.absent(),
    this.payloadJson = const Value.absent(),
    this.signatureHex = const Value.absent(),
    this.appliedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SyncCrdtOplogCompanion.insert({
    required String opId,
    required String peerId,
    required int hlcTimestamp,
    required String entityType,
    required String entityId,
    required String payloadJson,
    required String signatureHex,
    required DateTime appliedAt,
    this.rowid = const Value.absent(),
  }) : opId = Value(opId),
       peerId = Value(peerId),
       hlcTimestamp = Value(hlcTimestamp),
       entityType = Value(entityType),
       entityId = Value(entityId),
       payloadJson = Value(payloadJson),
       signatureHex = Value(signatureHex),
       appliedAt = Value(appliedAt);
  static Insertable<SyncCrdtOpRow> custom({
    Expression<String>? opId,
    Expression<String>? peerId,
    Expression<int>? hlcTimestamp,
    Expression<String>? entityType,
    Expression<String>? entityId,
    Expression<String>? payloadJson,
    Expression<String>? signatureHex,
    Expression<DateTime>? appliedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (opId != null) 'op_id': opId,
      if (peerId != null) 'peer_id': peerId,
      if (hlcTimestamp != null) 'hlc_timestamp': hlcTimestamp,
      if (entityType != null) 'entity_type': entityType,
      if (entityId != null) 'entity_id': entityId,
      if (payloadJson != null) 'payload_json': payloadJson,
      if (signatureHex != null) 'signature_hex': signatureHex,
      if (appliedAt != null) 'applied_at': appliedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SyncCrdtOplogCompanion copyWith({
    Value<String>? opId,
    Value<String>? peerId,
    Value<int>? hlcTimestamp,
    Value<String>? entityType,
    Value<String>? entityId,
    Value<String>? payloadJson,
    Value<String>? signatureHex,
    Value<DateTime>? appliedAt,
    Value<int>? rowid,
  }) {
    return SyncCrdtOplogCompanion(
      opId: opId ?? this.opId,
      peerId: peerId ?? this.peerId,
      hlcTimestamp: hlcTimestamp ?? this.hlcTimestamp,
      entityType: entityType ?? this.entityType,
      entityId: entityId ?? this.entityId,
      payloadJson: payloadJson ?? this.payloadJson,
      signatureHex: signatureHex ?? this.signatureHex,
      appliedAt: appliedAt ?? this.appliedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (opId.present) {
      map['op_id'] = Variable<String>(opId.value);
    }
    if (peerId.present) {
      map['peer_id'] = Variable<String>(peerId.value);
    }
    if (hlcTimestamp.present) {
      map['hlc_timestamp'] = Variable<int>(hlcTimestamp.value);
    }
    if (entityType.present) {
      map['entity_type'] = Variable<String>(entityType.value);
    }
    if (entityId.present) {
      map['entity_id'] = Variable<String>(entityId.value);
    }
    if (payloadJson.present) {
      map['payload_json'] = Variable<String>(payloadJson.value);
    }
    if (signatureHex.present) {
      map['signature_hex'] = Variable<String>(signatureHex.value);
    }
    if (appliedAt.present) {
      map['applied_at'] = Variable<DateTime>(appliedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SyncCrdtOplogCompanion(')
          ..write('opId: $opId, ')
          ..write('peerId: $peerId, ')
          ..write('hlcTimestamp: $hlcTimestamp, ')
          ..write('entityType: $entityType, ')
          ..write('entityId: $entityId, ')
          ..write('payloadJson: $payloadJson, ')
          ..write('signatureHex: $signatureHex, ')
          ..write('appliedAt: $appliedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$FolioDatabase extends GeneratedDatabase {
  _$FolioDatabase(QueryExecutor e) : super(e);
  $FolioDatabaseManager get managers => $FolioDatabaseManager(this);
  late final $IndexedFoldersTable indexedFolders = $IndexedFoldersTable(this);
  late final $FolderExclusionsTable folderExclusions = $FolderExclusionsTable(this);
  late final $IndexedDocumentsTable indexedDocuments = $IndexedDocumentsTable(this);
  late final $DocumentChunksTable documentChunks = $DocumentChunksTable(this);
  late final $SearchHistoryEntriesTable searchHistoryEntries = $SearchHistoryEntriesTable(this);
  late final $IndexingJobsTable indexingJobs = $IndexingJobsTable(this);
  late final $DocumentReadingStatesTable documentReadingStates = $DocumentReadingStatesTable(this);
  late final $ModelAssetsTable modelAssets = $ModelAssetsTable(this);
  late final $ModelConfigurationsTable modelConfigurations = $ModelConfigurationsTable(this);
  late final $DocumentEmbeddingsTable documentEmbeddings = $DocumentEmbeddingsTable(this);
  late final $ProviderConfigurationsTable providerConfigurations = $ProviderConfigurationsTable(this);
  late final $AgentConversationsTable agentConversations = $AgentConversationsTable(this);
  late final $AgentMessagesTable agentMessages = $AgentMessagesTable(this);
  late final $AgentCitationsTable agentCitations = $AgentCitationsTable(this);
  late final $ModelDownloadTasksTable modelDownloadTasks = $ModelDownloadTasksTable(this);
  late final $AgentMemoriesTable agentMemories = $AgentMemoriesTable(this);
  late final $SavedSearchesTable savedSearches = $SavedSearchesTable(this);
  late final $TagsTable tags = $TagsTable(this);
  late final $DocumentTagsTable documentTags = $DocumentTagsTable(this);
  late final $CollectionsTable collections = $CollectionsTable(this);
  late final $CollectionDocumentsTable collectionDocuments = $CollectionDocumentsTable(this);
  late final $DocumentBookmarksTable documentBookmarks = $DocumentBookmarksTable(this);
  late final $DocumentAnnotationsTable documentAnnotations = $DocumentAnnotationsTable(this);
  late final $EphemeralAttachmentsTable ephemeralAttachments = $EphemeralAttachmentsTable(this);
  late final $CustomWorkflowsTable customWorkflows = $CustomWorkflowsTable(this);
  late final $StudyFlashcardsTable studyFlashcards = $StudyFlashcardsTable(this);
  late final $DocumentRevisionSnapshotsTable documentRevisionSnapshots = $DocumentRevisionSnapshotsTable(this);
  late final $SyncPeersTable syncPeers = $SyncPeersTable(this);
  late final $SyncCrdtOplogTable syncCrdtOplog = $SyncCrdtOplogTable(this);
  late final FoldersDao foldersDao = FoldersDao(this as FolioDatabase);
  late final DocumentsDao documentsDao = DocumentsDao(this as FolioDatabase);
  late final ChunksDao chunksDao = ChunksDao(this as FolioDatabase);
  late final SearchHistoryDao searchHistoryDao = SearchHistoryDao(this as FolioDatabase);
  late final SavedSearchesDao savedSearchesDao = SavedSearchesDao(this as FolioDatabase);
  late final IndexingJobsDao indexingJobsDao = IndexingJobsDao(this as FolioDatabase);
  late final ReadingStatesDao readingStatesDao = ReadingStatesDao(this as FolioDatabase);
  late final ModelsDao modelsDao = ModelsDao(this as FolioDatabase);
  late final EmbeddingsDao embeddingsDao = EmbeddingsDao(this as FolioDatabase);
  late final ProvidersDao providersDao = ProvidersDao(this as FolioDatabase);
  late final ConversationsDao conversationsDao = ConversationsDao(this as FolioDatabase);
  late final MemoriesDao memoriesDao = MemoriesDao(this as FolioDatabase);
  late final KnowledgeDao knowledgeDao = KnowledgeDao(this as FolioDatabase);
  late final WorkflowsStudyDao workflowsStudyDao = WorkflowsStudyDao(this as FolioDatabase);
  late final RevisionsSyncDao revisionsSyncDao = RevisionsSyncDao(this as FolioDatabase);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    indexedFolders,
    folderExclusions,
    indexedDocuments,
    documentChunks,
    searchHistoryEntries,
    indexingJobs,
    documentReadingStates,
    modelAssets,
    modelConfigurations,
    documentEmbeddings,
    providerConfigurations,
    agentConversations,
    agentMessages,
    agentCitations,
    modelDownloadTasks,
    agentMemories,
    savedSearches,
    tags,
    documentTags,
    collections,
    collectionDocuments,
    documentBookmarks,
    documentAnnotations,
    ephemeralAttachments,
    customWorkflows,
    studyFlashcards,
    documentRevisionSnapshots,
    syncPeers,
    syncCrdtOplog,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_folders', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('folder_exclusions', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_folders', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('indexed_documents', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_chunks', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_folders', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('indexing_jobs', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_reading_states', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('model_assets', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('model_configurations', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('document_chunks', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_embeddings', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('model_assets', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_embeddings', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('provider_configurations', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_conversations', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('agent_conversations', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_messages', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('agent_messages', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_citations', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_citations', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('document_chunks', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_citations', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('agent_conversations', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('agent_memories', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('tags', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('tags', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_tags', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('tags', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_tags', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('collections', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('collection_documents', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('collection_documents', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_bookmarks', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_annotations', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('document_chunks', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_annotations', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('agent_conversations', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('ephemeral_attachments', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('study_flashcards', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('document_chunks', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('study_flashcards', kind: UpdateKind.update)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('indexed_documents', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('document_revision_snapshots', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('sync_peers', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('sync_crdt_oplog', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$IndexedFoldersTableCreateCompanionBuilder =
    IndexedFoldersCompanion Function({
      required String id,
      required String displayName,
      required String platformLocator,
      required String locatorKind,
      Value<bool> enabled,
      required DateTime createdAt,
      Value<DateTime?> lastScannedAt,
      Value<int> rowid,
    });
typedef $$IndexedFoldersTableUpdateCompanionBuilder =
    IndexedFoldersCompanion Function({
      Value<String> id,
      Value<String> displayName,
      Value<String> platformLocator,
      Value<String> locatorKind,
      Value<bool> enabled,
      Value<DateTime> createdAt,
      Value<DateTime?> lastScannedAt,
      Value<int> rowid,
    });

final class $$IndexedFoldersTableReferences extends BaseReferences<_$FolioDatabase, $IndexedFoldersTable, IndexedFolderRow> {
  $$IndexedFoldersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$FolderExclusionsTable, List<FolderExclusionRow>> _folderExclusionsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.folderExclusions, aliasName: 'indexed_folders__id__folder_exclusions__folder_id');

  $$FolderExclusionsTableProcessedTableManager get folderExclusionsRefs {
    final manager = $$FolderExclusionsTableTableManager(
      $_db,
      $_db.folderExclusions,
    ).filter((f) => f.folderId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_folderExclusionsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$IndexedDocumentsTable, List<IndexedDocumentRow>> _indexedDocumentsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.indexedDocuments, aliasName: 'indexed_folders__id__indexed_documents__folder_id');

  $$IndexedDocumentsTableProcessedTableManager get indexedDocumentsRefs {
    final manager = $$IndexedDocumentsTableTableManager(
      $_db,
      $_db.indexedDocuments,
    ).filter((f) => f.folderId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_indexedDocumentsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$IndexingJobsTable, List<IndexingJobRow>> _indexingJobsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.indexingJobs, aliasName: 'indexed_folders__id__indexing_jobs__folder_id');

  $$IndexingJobsTableProcessedTableManager get indexingJobsRefs {
    final manager = $$IndexingJobsTableTableManager(
      $_db,
      $_db.indexingJobs,
    ).filter((f) => f.folderId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_indexingJobsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$IndexedFoldersTableFilterComposer extends Composer<_$FolioDatabase, $IndexedFoldersTable> {
  $$IndexedFoldersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get platformLocator =>
      $composableBuilder(column: $table.platformLocator, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get lastScannedAt => $composableBuilder(column: $table.lastScannedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> folderExclusionsRefs(Expression<bool> Function($$FolderExclusionsTableFilterComposer f) f) {
    final $$FolderExclusionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.folderExclusions,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$FolderExclusionsTableFilterComposer(
        $db: $db,
        $table: $db.folderExclusions,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> indexedDocumentsRefs(Expression<bool> Function($$IndexedDocumentsTableFilterComposer f) f) {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> indexingJobsRefs(Expression<bool> Function($$IndexingJobsTableFilterComposer f) f) {
    final $$IndexingJobsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.indexingJobs,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexingJobsTableFilterComposer(
        $db: $db,
        $table: $db.indexingJobs,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$IndexedFoldersTableOrderingComposer extends Composer<_$FolioDatabase, $IndexedFoldersTable> {
  $$IndexedFoldersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get platformLocator =>
      $composableBuilder(column: $table.platformLocator, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get lastScannedAt =>
      $composableBuilder(column: $table.lastScannedAt, builder: (column) => ColumnOrderings(column));
}

class $$IndexedFoldersTableAnnotationComposer extends Composer<_$FolioDatabase, $IndexedFoldersTable> {
  $$IndexedFoldersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => column);

  GeneratedColumn<String> get platformLocator => $composableBuilder(column: $table.platformLocator, builder: (column) => column);

  GeneratedColumn<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => column);

  GeneratedColumn<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get lastScannedAt => $composableBuilder(column: $table.lastScannedAt, builder: (column) => column);

  Expression<T> folderExclusionsRefs<T extends Object>(Expression<T> Function($$FolderExclusionsTableAnnotationComposer a) f) {
    final $$FolderExclusionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.folderExclusions,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$FolderExclusionsTableAnnotationComposer(
            $db: $db,
            $table: $db.folderExclusions,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> indexedDocumentsRefs<T extends Object>(Expression<T> Function($$IndexedDocumentsTableAnnotationComposer a) f) {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> indexingJobsRefs<T extends Object>(Expression<T> Function($$IndexingJobsTableAnnotationComposer a) f) {
    final $$IndexingJobsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.indexingJobs,
      getReferencedColumn: (t) => t.folderId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexingJobsTableAnnotationComposer(
        $db: $db,
        $table: $db.indexingJobs,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$IndexedFoldersTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $IndexedFoldersTable,
          IndexedFolderRow,
          $$IndexedFoldersTableFilterComposer,
          $$IndexedFoldersTableOrderingComposer,
          $$IndexedFoldersTableAnnotationComposer,
          $$IndexedFoldersTableCreateCompanionBuilder,
          $$IndexedFoldersTableUpdateCompanionBuilder,
          (IndexedFolderRow, $$IndexedFoldersTableReferences),
          IndexedFolderRow,
          PrefetchHooks Function({bool folderExclusionsRefs, bool indexedDocumentsRefs, bool indexingJobsRefs})
        > {
  $$IndexedFoldersTableTableManager(_$FolioDatabase db, $IndexedFoldersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$IndexedFoldersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$IndexedFoldersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$IndexedFoldersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<String> platformLocator = const Value.absent(),
                Value<String> locatorKind = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime?> lastScannedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexedFoldersCompanion(
                id: id,
                displayName: displayName,
                platformLocator: platformLocator,
                locatorKind: locatorKind,
                enabled: enabled,
                createdAt: createdAt,
                lastScannedAt: lastScannedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String displayName,
                required String platformLocator,
                required String locatorKind,
                Value<bool> enabled = const Value.absent(),
                required DateTime createdAt,
                Value<DateTime?> lastScannedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexedFoldersCompanion.insert(
                id: id,
                displayName: displayName,
                platformLocator: platformLocator,
                locatorKind: locatorKind,
                enabled: enabled,
                createdAt: createdAt,
                lastScannedAt: lastScannedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$IndexedFoldersTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({folderExclusionsRefs = false, indexedDocumentsRefs = false, indexingJobsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (folderExclusionsRefs) db.folderExclusions,
                if (indexedDocumentsRefs) db.indexedDocuments,
                if (indexingJobsRefs) db.indexingJobs,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (folderExclusionsRefs)
                    await $_getPrefetchedData<IndexedFolderRow, $IndexedFoldersTable, FolderExclusionRow>(
                      currentTable: table,
                      referencedTable: $$IndexedFoldersTableReferences._folderExclusionsRefsTable(db),
                      managerFromTypedResult: (p0) => $$IndexedFoldersTableReferences(db, table, p0).folderExclusionsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.folderId == item.id),
                      typedResults: items,
                    ),
                  if (indexedDocumentsRefs)
                    await $_getPrefetchedData<IndexedFolderRow, $IndexedFoldersTable, IndexedDocumentRow>(
                      currentTable: table,
                      referencedTable: $$IndexedFoldersTableReferences._indexedDocumentsRefsTable(db),
                      managerFromTypedResult: (p0) => $$IndexedFoldersTableReferences(db, table, p0).indexedDocumentsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.folderId == item.id),
                      typedResults: items,
                    ),
                  if (indexingJobsRefs)
                    await $_getPrefetchedData<IndexedFolderRow, $IndexedFoldersTable, IndexingJobRow>(
                      currentTable: table,
                      referencedTable: $$IndexedFoldersTableReferences._indexingJobsRefsTable(db),
                      managerFromTypedResult: (p0) => $$IndexedFoldersTableReferences(db, table, p0).indexingJobsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.folderId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$IndexedFoldersTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $IndexedFoldersTable,
      IndexedFolderRow,
      $$IndexedFoldersTableFilterComposer,
      $$IndexedFoldersTableOrderingComposer,
      $$IndexedFoldersTableAnnotationComposer,
      $$IndexedFoldersTableCreateCompanionBuilder,
      $$IndexedFoldersTableUpdateCompanionBuilder,
      (IndexedFolderRow, $$IndexedFoldersTableReferences),
      IndexedFolderRow,
      PrefetchHooks Function({bool folderExclusionsRefs, bool indexedDocumentsRefs, bool indexingJobsRefs})
    >;
typedef $$FolderExclusionsTableCreateCompanionBuilder =
    FolderExclusionsCompanion Function({
      required String id,
      required String folderId,
      required String pattern,
      Value<bool> isDirectory,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$FolderExclusionsTableUpdateCompanionBuilder =
    FolderExclusionsCompanion Function({
      Value<String> id,
      Value<String> folderId,
      Value<String> pattern,
      Value<bool> isDirectory,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$FolderExclusionsTableReferences extends BaseReferences<_$FolioDatabase, $FolderExclusionsTable, FolderExclusionRow> {
  $$FolderExclusionsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedFoldersTable _folderIdTable(_$FolioDatabase db) =>
      db.indexedFolders.createAlias('folder_exclusions__folder_id__indexed_folders__id');

  $$IndexedFoldersTableProcessedTableManager get folderId {
    final $_column = $_itemColumn<String>('folder_id')!;

    final manager = $$IndexedFoldersTableTableManager($_db, $_db.indexedFolders).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_folderIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$FolderExclusionsTableFilterComposer extends Composer<_$FolioDatabase, $FolderExclusionsTable> {
  $$FolderExclusionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get pattern => $composableBuilder(column: $table.pattern, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isDirectory => $composableBuilder(column: $table.isDirectory, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$IndexedFoldersTableFilterComposer get folderId {
    final $$IndexedFoldersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableFilterComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$FolderExclusionsTableOrderingComposer extends Composer<_$FolioDatabase, $FolderExclusionsTable> {
  $$FolderExclusionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get pattern => $composableBuilder(column: $table.pattern, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isDirectory => $composableBuilder(column: $table.isDirectory, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$IndexedFoldersTableOrderingComposer get folderId {
    final $$IndexedFoldersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableOrderingComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$FolderExclusionsTableAnnotationComposer extends Composer<_$FolioDatabase, $FolderExclusionsTable> {
  $$FolderExclusionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get pattern => $composableBuilder(column: $table.pattern, builder: (column) => column);

  GeneratedColumn<bool> get isDirectory => $composableBuilder(column: $table.isDirectory, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$IndexedFoldersTableAnnotationComposer get folderId {
    final $$IndexedFoldersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedFoldersTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedFolders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$FolderExclusionsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $FolderExclusionsTable,
          FolderExclusionRow,
          $$FolderExclusionsTableFilterComposer,
          $$FolderExclusionsTableOrderingComposer,
          $$FolderExclusionsTableAnnotationComposer,
          $$FolderExclusionsTableCreateCompanionBuilder,
          $$FolderExclusionsTableUpdateCompanionBuilder,
          (FolderExclusionRow, $$FolderExclusionsTableReferences),
          FolderExclusionRow,
          PrefetchHooks Function({bool folderId})
        > {
  $$FolderExclusionsTableTableManager(_$FolioDatabase db, $FolderExclusionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$FolderExclusionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$FolderExclusionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$FolderExclusionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> folderId = const Value.absent(),
                Value<String> pattern = const Value.absent(),
                Value<bool> isDirectory = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => FolderExclusionsCompanion(
                id: id,
                folderId: folderId,
                pattern: pattern,
                isDirectory: isDirectory,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String folderId,
                required String pattern,
                Value<bool> isDirectory = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => FolderExclusionsCompanion.insert(
                id: id,
                folderId: folderId,
                pattern: pattern,
                isDirectory: isDirectory,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$FolderExclusionsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({folderId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (folderId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.folderId,
                                referencedTable: $$FolderExclusionsTableReferences._folderIdTable(db),
                                referencedColumn: $$FolderExclusionsTableReferences._folderIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$FolderExclusionsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $FolderExclusionsTable,
      FolderExclusionRow,
      $$FolderExclusionsTableFilterComposer,
      $$FolderExclusionsTableOrderingComposer,
      $$FolderExclusionsTableAnnotationComposer,
      $$FolderExclusionsTableCreateCompanionBuilder,
      $$FolderExclusionsTableUpdateCompanionBuilder,
      (FolderExclusionRow, $$FolderExclusionsTableReferences),
      FolderExclusionRow,
      PrefetchHooks Function({bool folderId})
    >;
typedef $$IndexedDocumentsTableCreateCompanionBuilder =
    IndexedDocumentsCompanion Function({
      required String id,
      required String folderId,
      required String documentLocator,
      required String locatorKind,
      Value<String?> rootTreeUri,
      required String relativePath,
      required String fileName,
      required String mimeType,
      required int fileSize,
      required DateTime lastModified,
      Value<String?> contentHash,
      Value<String> extractionStatus,
      Value<DateTime?> lastIndexedAt,
      Value<String?> errorMessage,
      Value<int> rowid,
    });
typedef $$IndexedDocumentsTableUpdateCompanionBuilder =
    IndexedDocumentsCompanion Function({
      Value<String> id,
      Value<String> folderId,
      Value<String> documentLocator,
      Value<String> locatorKind,
      Value<String?> rootTreeUri,
      Value<String> relativePath,
      Value<String> fileName,
      Value<String> mimeType,
      Value<int> fileSize,
      Value<DateTime> lastModified,
      Value<String?> contentHash,
      Value<String> extractionStatus,
      Value<DateTime?> lastIndexedAt,
      Value<String?> errorMessage,
      Value<int> rowid,
    });

final class $$IndexedDocumentsTableReferences extends BaseReferences<_$FolioDatabase, $IndexedDocumentsTable, IndexedDocumentRow> {
  $$IndexedDocumentsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedFoldersTable _folderIdTable(_$FolioDatabase db) =>
      db.indexedFolders.createAlias('indexed_documents__folder_id__indexed_folders__id');

  $$IndexedFoldersTableProcessedTableManager get folderId {
    final $_column = $_itemColumn<String>('folder_id')!;

    final manager = $$IndexedFoldersTableTableManager($_db, $_db.indexedFolders).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_folderIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$DocumentChunksTable, List<DocumentChunkRow>> _documentChunksRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentChunks, aliasName: 'indexed_documents__id__document_chunks__document_id');

  $$DocumentChunksTableProcessedTableManager get documentChunksRefs {
    final manager = $$DocumentChunksTableTableManager(
      $_db,
      $_db.documentChunks,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentChunksRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentReadingStatesTable, List<DocumentReadingStateRow>> _documentReadingStatesRefsTable(
    _$FolioDatabase db,
  ) => MultiTypedResultKey.fromTable(db.documentReadingStates, aliasName: 'indexed_documents__id__document_reading_states__document_id');

  $$DocumentReadingStatesTableProcessedTableManager get documentReadingStatesRefs {
    final manager = $$DocumentReadingStatesTableTableManager(
      $_db,
      $_db.documentReadingStates,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentReadingStatesRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$AgentCitationsTable, List<AgentCitationRow>> _agentCitationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentCitations, aliasName: 'indexed_documents__id__agent_citations__document_id');

  $$AgentCitationsTableProcessedTableManager get agentCitationsRefs {
    final manager = $$AgentCitationsTableTableManager(
      $_db,
      $_db.agentCitations,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentCitationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentTagsTable, List<DocumentTagRow>> _documentTagsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentTags, aliasName: 'indexed_documents__id__document_tags__document_id');

  $$DocumentTagsTableProcessedTableManager get documentTagsRefs {
    final manager = $$DocumentTagsTableTableManager(
      $_db,
      $_db.documentTags,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentTagsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$CollectionDocumentsTable, List<CollectionDocumentRow>> _collectionDocumentsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.collectionDocuments, aliasName: 'indexed_documents__id__collection_documents__document_id');

  $$CollectionDocumentsTableProcessedTableManager get collectionDocumentsRefs {
    final manager = $$CollectionDocumentsTableTableManager(
      $_db,
      $_db.collectionDocuments,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_collectionDocumentsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentBookmarksTable, List<DocumentBookmarkRow>> _documentBookmarksRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentBookmarks, aliasName: 'indexed_documents__id__document_bookmarks__document_id');

  $$DocumentBookmarksTableProcessedTableManager get documentBookmarksRefs {
    final manager = $$DocumentBookmarksTableTableManager(
      $_db,
      $_db.documentBookmarks,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentBookmarksRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentAnnotationsTable, List<DocumentAnnotationRow>> _documentAnnotationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentAnnotations, aliasName: 'indexed_documents__id__document_annotations__document_id');

  $$DocumentAnnotationsTableProcessedTableManager get documentAnnotationsRefs {
    final manager = $$DocumentAnnotationsTableTableManager(
      $_db,
      $_db.documentAnnotations,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentAnnotationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$StudyFlashcardsTable, List<StudyFlashcardRow>> _studyFlashcardsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.studyFlashcards, aliasName: 'indexed_documents__id__study_flashcards__document_id');

  $$StudyFlashcardsTableProcessedTableManager get studyFlashcardsRefs {
    final manager = $$StudyFlashcardsTableTableManager(
      $_db,
      $_db.studyFlashcards,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_studyFlashcardsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentRevisionSnapshotsTable, List<DocumentRevisionSnapshotRow>> _documentRevisionSnapshotsRefsTable(
    _$FolioDatabase db,
  ) => MultiTypedResultKey.fromTable(
    db.documentRevisionSnapshots,
    aliasName: 'indexed_documents__id__document_revision_snapshots__document_id',
  );

  $$DocumentRevisionSnapshotsTableProcessedTableManager get documentRevisionSnapshotsRefs {
    final manager = $$DocumentRevisionSnapshotsTableTableManager(
      $_db,
      $_db.documentRevisionSnapshots,
    ).filter((f) => f.documentId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentRevisionSnapshotsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$IndexedDocumentsTableFilterComposer extends Composer<_$FolioDatabase, $IndexedDocumentsTable> {
  $$IndexedDocumentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get documentLocator =>
      $composableBuilder(column: $table.documentLocator, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get rootTreeUri => $composableBuilder(column: $table.rootTreeUri, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get relativePath => $composableBuilder(column: $table.relativePath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get fileSize => $composableBuilder(column: $table.fileSize, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get lastModified => $composableBuilder(column: $table.lastModified, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get extractionStatus =>
      $composableBuilder(column: $table.extractionStatus, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get lastIndexedAt => $composableBuilder(column: $table.lastIndexedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnFilters(column));

  $$IndexedFoldersTableFilterComposer get folderId {
    final $$IndexedFoldersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableFilterComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  Expression<bool> documentChunksRefs(Expression<bool> Function($$DocumentChunksTableFilterComposer f) f) {
    final $$DocumentChunksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableFilterComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> documentReadingStatesRefs(Expression<bool> Function($$DocumentReadingStatesTableFilterComposer f) f) {
    final $$DocumentReadingStatesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentReadingStates,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentReadingStatesTableFilterComposer(
            $db: $db,
            $table: $db.documentReadingStates,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> agentCitationsRefs(Expression<bool> Function($$AgentCitationsTableFilterComposer f) f) {
    final $$AgentCitationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentCitationsTableFilterComposer(
        $db: $db,
        $table: $db.agentCitations,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> documentTagsRefs(Expression<bool> Function($$DocumentTagsTableFilterComposer f) f) {
    final $$DocumentTagsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentTags,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentTagsTableFilterComposer(
        $db: $db,
        $table: $db.documentTags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> collectionDocumentsRefs(Expression<bool> Function($$CollectionDocumentsTableFilterComposer f) f) {
    final $$CollectionDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.collectionDocuments,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CollectionDocumentsTableFilterComposer(
            $db: $db,
            $table: $db.collectionDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> documentBookmarksRefs(Expression<bool> Function($$DocumentBookmarksTableFilterComposer f) f) {
    final $$DocumentBookmarksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentBookmarks,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentBookmarksTableFilterComposer(
        $db: $db,
        $table: $db.documentBookmarks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> documentAnnotationsRefs(Expression<bool> Function($$DocumentAnnotationsTableFilterComposer f) f) {
    final $$DocumentAnnotationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentAnnotations,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentAnnotationsTableFilterComposer(
            $db: $db,
            $table: $db.documentAnnotations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> studyFlashcardsRefs(Expression<bool> Function($$StudyFlashcardsTableFilterComposer f) f) {
    final $$StudyFlashcardsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.studyFlashcards,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$StudyFlashcardsTableFilterComposer(
        $db: $db,
        $table: $db.studyFlashcards,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> documentRevisionSnapshotsRefs(Expression<bool> Function($$DocumentRevisionSnapshotsTableFilterComposer f) f) {
    final $$DocumentRevisionSnapshotsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentRevisionSnapshots,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentRevisionSnapshotsTableFilterComposer(
            $db: $db,
            $table: $db.documentRevisionSnapshots,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$IndexedDocumentsTableOrderingComposer extends Composer<_$FolioDatabase, $IndexedDocumentsTable> {
  $$IndexedDocumentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get documentLocator =>
      $composableBuilder(column: $table.documentLocator, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get rootTreeUri => $composableBuilder(column: $table.rootTreeUri, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get relativePath => $composableBuilder(column: $table.relativePath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get fileSize => $composableBuilder(column: $table.fileSize, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get lastModified =>
      $composableBuilder(column: $table.lastModified, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get extractionStatus =>
      $composableBuilder(column: $table.extractionStatus, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get lastIndexedAt =>
      $composableBuilder(column: $table.lastIndexedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnOrderings(column));

  $$IndexedFoldersTableOrderingComposer get folderId {
    final $$IndexedFoldersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableOrderingComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$IndexedDocumentsTableAnnotationComposer extends Composer<_$FolioDatabase, $IndexedDocumentsTable> {
  $$IndexedDocumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get documentLocator => $composableBuilder(column: $table.documentLocator, builder: (column) => column);

  GeneratedColumn<String> get locatorKind => $composableBuilder(column: $table.locatorKind, builder: (column) => column);

  GeneratedColumn<String> get rootTreeUri => $composableBuilder(column: $table.rootTreeUri, builder: (column) => column);

  GeneratedColumn<String> get relativePath => $composableBuilder(column: $table.relativePath, builder: (column) => column);

  GeneratedColumn<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => column);

  GeneratedColumn<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => column);

  GeneratedColumn<int> get fileSize => $composableBuilder(column: $table.fileSize, builder: (column) => column);

  GeneratedColumn<DateTime> get lastModified => $composableBuilder(column: $table.lastModified, builder: (column) => column);

  GeneratedColumn<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => column);

  GeneratedColumn<String> get extractionStatus => $composableBuilder(column: $table.extractionStatus, builder: (column) => column);

  GeneratedColumn<DateTime> get lastIndexedAt => $composableBuilder(column: $table.lastIndexedAt, builder: (column) => column);

  GeneratedColumn<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => column);

  $$IndexedFoldersTableAnnotationComposer get folderId {
    final $$IndexedFoldersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedFoldersTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedFolders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> documentChunksRefs<T extends Object>(Expression<T> Function($$DocumentChunksTableAnnotationComposer a) f) {
    final $$DocumentChunksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentChunksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentChunks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentReadingStatesRefs<T extends Object>(Expression<T> Function($$DocumentReadingStatesTableAnnotationComposer a) f) {
    final $$DocumentReadingStatesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentReadingStates,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentReadingStatesTableAnnotationComposer(
            $db: $db,
            $table: $db.documentReadingStates,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> agentCitationsRefs<T extends Object>(Expression<T> Function($$AgentCitationsTableAnnotationComposer a) f) {
    final $$AgentCitationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentCitationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentCitations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentTagsRefs<T extends Object>(Expression<T> Function($$DocumentTagsTableAnnotationComposer a) f) {
    final $$DocumentTagsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentTags,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentTagsTableAnnotationComposer(
        $db: $db,
        $table: $db.documentTags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<T> collectionDocumentsRefs<T extends Object>(Expression<T> Function($$CollectionDocumentsTableAnnotationComposer a) f) {
    final $$CollectionDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.collectionDocuments,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CollectionDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.collectionDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentBookmarksRefs<T extends Object>(Expression<T> Function($$DocumentBookmarksTableAnnotationComposer a) f) {
    final $$DocumentBookmarksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentBookmarks,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentBookmarksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentBookmarks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentAnnotationsRefs<T extends Object>(Expression<T> Function($$DocumentAnnotationsTableAnnotationComposer a) f) {
    final $$DocumentAnnotationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentAnnotations,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentAnnotationsTableAnnotationComposer(
            $db: $db,
            $table: $db.documentAnnotations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> studyFlashcardsRefs<T extends Object>(Expression<T> Function($$StudyFlashcardsTableAnnotationComposer a) f) {
    final $$StudyFlashcardsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.studyFlashcards,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$StudyFlashcardsTableAnnotationComposer(
            $db: $db,
            $table: $db.studyFlashcards,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentRevisionSnapshotsRefs<T extends Object>(
    Expression<T> Function($$DocumentRevisionSnapshotsTableAnnotationComposer a) f,
  ) {
    final $$DocumentRevisionSnapshotsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentRevisionSnapshots,
      getReferencedColumn: (t) => t.documentId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentRevisionSnapshotsTableAnnotationComposer(
            $db: $db,
            $table: $db.documentRevisionSnapshots,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$IndexedDocumentsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $IndexedDocumentsTable,
          IndexedDocumentRow,
          $$IndexedDocumentsTableFilterComposer,
          $$IndexedDocumentsTableOrderingComposer,
          $$IndexedDocumentsTableAnnotationComposer,
          $$IndexedDocumentsTableCreateCompanionBuilder,
          $$IndexedDocumentsTableUpdateCompanionBuilder,
          (IndexedDocumentRow, $$IndexedDocumentsTableReferences),
          IndexedDocumentRow,
          PrefetchHooks Function({
            bool folderId,
            bool documentChunksRefs,
            bool documentReadingStatesRefs,
            bool agentCitationsRefs,
            bool documentTagsRefs,
            bool collectionDocumentsRefs,
            bool documentBookmarksRefs,
            bool documentAnnotationsRefs,
            bool studyFlashcardsRefs,
            bool documentRevisionSnapshotsRefs,
          })
        > {
  $$IndexedDocumentsTableTableManager(_$FolioDatabase db, $IndexedDocumentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$IndexedDocumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$IndexedDocumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$IndexedDocumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> folderId = const Value.absent(),
                Value<String> documentLocator = const Value.absent(),
                Value<String> locatorKind = const Value.absent(),
                Value<String?> rootTreeUri = const Value.absent(),
                Value<String> relativePath = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<String> mimeType = const Value.absent(),
                Value<int> fileSize = const Value.absent(),
                Value<DateTime> lastModified = const Value.absent(),
                Value<String?> contentHash = const Value.absent(),
                Value<String> extractionStatus = const Value.absent(),
                Value<DateTime?> lastIndexedAt = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexedDocumentsCompanion(
                id: id,
                folderId: folderId,
                documentLocator: documentLocator,
                locatorKind: locatorKind,
                rootTreeUri: rootTreeUri,
                relativePath: relativePath,
                fileName: fileName,
                mimeType: mimeType,
                fileSize: fileSize,
                lastModified: lastModified,
                contentHash: contentHash,
                extractionStatus: extractionStatus,
                lastIndexedAt: lastIndexedAt,
                errorMessage: errorMessage,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String folderId,
                required String documentLocator,
                required String locatorKind,
                Value<String?> rootTreeUri = const Value.absent(),
                required String relativePath,
                required String fileName,
                required String mimeType,
                required int fileSize,
                required DateTime lastModified,
                Value<String?> contentHash = const Value.absent(),
                Value<String> extractionStatus = const Value.absent(),
                Value<DateTime?> lastIndexedAt = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexedDocumentsCompanion.insert(
                id: id,
                folderId: folderId,
                documentLocator: documentLocator,
                locatorKind: locatorKind,
                rootTreeUri: rootTreeUri,
                relativePath: relativePath,
                fileName: fileName,
                mimeType: mimeType,
                fileSize: fileSize,
                lastModified: lastModified,
                contentHash: contentHash,
                extractionStatus: extractionStatus,
                lastIndexedAt: lastIndexedAt,
                errorMessage: errorMessage,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$IndexedDocumentsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback:
              ({
                folderId = false,
                documentChunksRefs = false,
                documentReadingStatesRefs = false,
                agentCitationsRefs = false,
                documentTagsRefs = false,
                collectionDocumentsRefs = false,
                documentBookmarksRefs = false,
                documentAnnotationsRefs = false,
                studyFlashcardsRefs = false,
                documentRevisionSnapshotsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (documentChunksRefs) db.documentChunks,
                    if (documentReadingStatesRefs) db.documentReadingStates,
                    if (agentCitationsRefs) db.agentCitations,
                    if (documentTagsRefs) db.documentTags,
                    if (collectionDocumentsRefs) db.collectionDocuments,
                    if (documentBookmarksRefs) db.documentBookmarks,
                    if (documentAnnotationsRefs) db.documentAnnotations,
                    if (studyFlashcardsRefs) db.studyFlashcards,
                    if (documentRevisionSnapshotsRefs) db.documentRevisionSnapshots,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (folderId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.folderId,
                                    referencedTable: $$IndexedDocumentsTableReferences._folderIdTable(db),
                                    referencedColumn: $$IndexedDocumentsTableReferences._folderIdTable(db).id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (documentChunksRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentChunkRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentChunksRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentChunksRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (documentReadingStatesRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentReadingStateRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentReadingStatesRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentReadingStatesRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (agentCitationsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, AgentCitationRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._agentCitationsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).agentCitationsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (documentTagsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentTagRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentTagsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentTagsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (collectionDocumentsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, CollectionDocumentRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._collectionDocumentsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).collectionDocumentsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (documentBookmarksRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentBookmarkRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentBookmarksRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentBookmarksRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (documentAnnotationsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentAnnotationRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentAnnotationsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentAnnotationsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (studyFlashcardsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, StudyFlashcardRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._studyFlashcardsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).studyFlashcardsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                      if (documentRevisionSnapshotsRefs)
                        await $_getPrefetchedData<IndexedDocumentRow, $IndexedDocumentsTable, DocumentRevisionSnapshotRow>(
                          currentTable: table,
                          referencedTable: $$IndexedDocumentsTableReferences._documentRevisionSnapshotsRefsTable(db),
                          managerFromTypedResult: (p0) => $$IndexedDocumentsTableReferences(db, table, p0).documentRevisionSnapshotsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.documentId == item.id),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$IndexedDocumentsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $IndexedDocumentsTable,
      IndexedDocumentRow,
      $$IndexedDocumentsTableFilterComposer,
      $$IndexedDocumentsTableOrderingComposer,
      $$IndexedDocumentsTableAnnotationComposer,
      $$IndexedDocumentsTableCreateCompanionBuilder,
      $$IndexedDocumentsTableUpdateCompanionBuilder,
      (IndexedDocumentRow, $$IndexedDocumentsTableReferences),
      IndexedDocumentRow,
      PrefetchHooks Function({
        bool folderId,
        bool documentChunksRefs,
        bool documentReadingStatesRefs,
        bool agentCitationsRefs,
        bool documentTagsRefs,
        bool collectionDocumentsRefs,
        bool documentBookmarksRefs,
        bool documentAnnotationsRefs,
        bool studyFlashcardsRefs,
        bool documentRevisionSnapshotsRefs,
      })
    >;
typedef $$DocumentChunksTableCreateCompanionBuilder =
    DocumentChunksCompanion Function({
      required String id,
      required String documentId,
      required int chunkIndex,
      required String extractedText,
      Value<int?> pageNumber,
      Value<String?> heading,
      Value<int?> startOffset,
      Value<int?> endOffset,
      Value<String?> locationMetadata,
      Value<int> rowid,
    });
typedef $$DocumentChunksTableUpdateCompanionBuilder =
    DocumentChunksCompanion Function({
      Value<String> id,
      Value<String> documentId,
      Value<int> chunkIndex,
      Value<String> extractedText,
      Value<int?> pageNumber,
      Value<String?> heading,
      Value<int?> startOffset,
      Value<int?> endOffset,
      Value<String?> locationMetadata,
      Value<int> rowid,
    });

final class $$DocumentChunksTableReferences extends BaseReferences<_$FolioDatabase, $DocumentChunksTable, DocumentChunkRow> {
  $$DocumentChunksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_chunks__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$DocumentEmbeddingsTable, List<DocumentEmbeddingRow>> _documentEmbeddingsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentEmbeddings, aliasName: 'document_chunks__id__document_embeddings__chunk_id');

  $$DocumentEmbeddingsTableProcessedTableManager get documentEmbeddingsRefs {
    final manager = $$DocumentEmbeddingsTableTableManager(
      $_db,
      $_db.documentEmbeddings,
    ).filter((f) => f.chunkId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentEmbeddingsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$AgentCitationsTable, List<AgentCitationRow>> _agentCitationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentCitations, aliasName: 'document_chunks__id__agent_citations__chunk_id');

  $$AgentCitationsTableProcessedTableManager get agentCitationsRefs {
    final manager = $$AgentCitationsTableTableManager(
      $_db,
      $_db.agentCitations,
    ).filter((f) => f.chunkId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentCitationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentAnnotationsTable, List<DocumentAnnotationRow>> _documentAnnotationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentAnnotations, aliasName: 'document_chunks__id__document_annotations__chunk_id');

  $$DocumentAnnotationsTableProcessedTableManager get documentAnnotationsRefs {
    final manager = $$DocumentAnnotationsTableTableManager(
      $_db,
      $_db.documentAnnotations,
    ).filter((f) => f.chunkId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentAnnotationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$StudyFlashcardsTable, List<StudyFlashcardRow>> _studyFlashcardsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.studyFlashcards, aliasName: 'document_chunks__id__study_flashcards__chunk_id');

  $$StudyFlashcardsTableProcessedTableManager get studyFlashcardsRefs {
    final manager = $$StudyFlashcardsTableTableManager(
      $_db,
      $_db.studyFlashcards,
    ).filter((f) => f.chunkId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_studyFlashcardsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$DocumentChunksTableFilterComposer extends Composer<_$FolioDatabase, $DocumentChunksTable> {
  $$DocumentChunksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get chunkIndex => $composableBuilder(column: $table.chunkIndex, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get extractedText => $composableBuilder(column: $table.extractedText, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get heading => $composableBuilder(column: $table.heading, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get startOffset => $composableBuilder(column: $table.startOffset, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get endOffset => $composableBuilder(column: $table.endOffset, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get locationMetadata =>
      $composableBuilder(column: $table.locationMetadata, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  Expression<bool> documentEmbeddingsRefs(Expression<bool> Function($$DocumentEmbeddingsTableFilterComposer f) f) {
    final $$DocumentEmbeddingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentEmbeddings,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentEmbeddingsTableFilterComposer(
            $db: $db,
            $table: $db.documentEmbeddings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> agentCitationsRefs(Expression<bool> Function($$AgentCitationsTableFilterComposer f) f) {
    final $$AgentCitationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentCitationsTableFilterComposer(
        $db: $db,
        $table: $db.agentCitations,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> documentAnnotationsRefs(Expression<bool> Function($$DocumentAnnotationsTableFilterComposer f) f) {
    final $$DocumentAnnotationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentAnnotations,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentAnnotationsTableFilterComposer(
            $db: $db,
            $table: $db.documentAnnotations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> studyFlashcardsRefs(Expression<bool> Function($$StudyFlashcardsTableFilterComposer f) f) {
    final $$StudyFlashcardsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.studyFlashcards,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$StudyFlashcardsTableFilterComposer(
        $db: $db,
        $table: $db.studyFlashcards,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$DocumentChunksTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentChunksTable> {
  $$DocumentChunksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get chunkIndex => $composableBuilder(column: $table.chunkIndex, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get extractedText =>
      $composableBuilder(column: $table.extractedText, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get heading => $composableBuilder(column: $table.heading, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get startOffset => $composableBuilder(column: $table.startOffset, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get endOffset => $composableBuilder(column: $table.endOffset, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get locationMetadata =>
      $composableBuilder(column: $table.locationMetadata, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentChunksTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentChunksTable> {
  $$DocumentChunksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get chunkIndex => $composableBuilder(column: $table.chunkIndex, builder: (column) => column);

  GeneratedColumn<String> get extractedText => $composableBuilder(column: $table.extractedText, builder: (column) => column);

  GeneratedColumn<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => column);

  GeneratedColumn<String> get heading => $composableBuilder(column: $table.heading, builder: (column) => column);

  GeneratedColumn<int> get startOffset => $composableBuilder(column: $table.startOffset, builder: (column) => column);

  GeneratedColumn<int> get endOffset => $composableBuilder(column: $table.endOffset, builder: (column) => column);

  GeneratedColumn<String> get locationMetadata => $composableBuilder(column: $table.locationMetadata, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> documentEmbeddingsRefs<T extends Object>(Expression<T> Function($$DocumentEmbeddingsTableAnnotationComposer a) f) {
    final $$DocumentEmbeddingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentEmbeddings,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentEmbeddingsTableAnnotationComposer(
            $db: $db,
            $table: $db.documentEmbeddings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> agentCitationsRefs<T extends Object>(Expression<T> Function($$AgentCitationsTableAnnotationComposer a) f) {
    final $$AgentCitationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentCitationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentCitations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentAnnotationsRefs<T extends Object>(Expression<T> Function($$DocumentAnnotationsTableAnnotationComposer a) f) {
    final $$DocumentAnnotationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentAnnotations,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentAnnotationsTableAnnotationComposer(
            $db: $db,
            $table: $db.documentAnnotations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> studyFlashcardsRefs<T extends Object>(Expression<T> Function($$StudyFlashcardsTableAnnotationComposer a) f) {
    final $$StudyFlashcardsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.studyFlashcards,
      getReferencedColumn: (t) => t.chunkId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$StudyFlashcardsTableAnnotationComposer(
            $db: $db,
            $table: $db.studyFlashcards,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$DocumentChunksTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentChunksTable,
          DocumentChunkRow,
          $$DocumentChunksTableFilterComposer,
          $$DocumentChunksTableOrderingComposer,
          $$DocumentChunksTableAnnotationComposer,
          $$DocumentChunksTableCreateCompanionBuilder,
          $$DocumentChunksTableUpdateCompanionBuilder,
          (DocumentChunkRow, $$DocumentChunksTableReferences),
          DocumentChunkRow,
          PrefetchHooks Function({
            bool documentId,
            bool documentEmbeddingsRefs,
            bool agentCitationsRefs,
            bool documentAnnotationsRefs,
            bool studyFlashcardsRefs,
          })
        > {
  $$DocumentChunksTableTableManager(_$FolioDatabase db, $DocumentChunksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentChunksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentChunksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentChunksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<int> chunkIndex = const Value.absent(),
                Value<String> extractedText = const Value.absent(),
                Value<int?> pageNumber = const Value.absent(),
                Value<String?> heading = const Value.absent(),
                Value<int?> startOffset = const Value.absent(),
                Value<int?> endOffset = const Value.absent(),
                Value<String?> locationMetadata = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentChunksCompanion(
                id: id,
                documentId: documentId,
                chunkIndex: chunkIndex,
                extractedText: extractedText,
                pageNumber: pageNumber,
                heading: heading,
                startOffset: startOffset,
                endOffset: endOffset,
                locationMetadata: locationMetadata,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String documentId,
                required int chunkIndex,
                required String extractedText,
                Value<int?> pageNumber = const Value.absent(),
                Value<String?> heading = const Value.absent(),
                Value<int?> startOffset = const Value.absent(),
                Value<int?> endOffset = const Value.absent(),
                Value<String?> locationMetadata = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentChunksCompanion.insert(
                id: id,
                documentId: documentId,
                chunkIndex: chunkIndex,
                extractedText: extractedText,
                pageNumber: pageNumber,
                heading: heading,
                startOffset: startOffset,
                endOffset: endOffset,
                locationMetadata: locationMetadata,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentChunksTableReferences(db, table, e))).toList(),
          prefetchHooksCallback:
              ({
                documentId = false,
                documentEmbeddingsRefs = false,
                agentCitationsRefs = false,
                documentAnnotationsRefs = false,
                studyFlashcardsRefs = false,
              }) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (documentEmbeddingsRefs) db.documentEmbeddings,
                    if (agentCitationsRefs) db.agentCitations,
                    if (documentAnnotationsRefs) db.documentAnnotations,
                    if (studyFlashcardsRefs) db.studyFlashcards,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (documentId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.documentId,
                                    referencedTable: $$DocumentChunksTableReferences._documentIdTable(db),
                                    referencedColumn: $$DocumentChunksTableReferences._documentIdTable(db).id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (documentEmbeddingsRefs)
                        await $_getPrefetchedData<DocumentChunkRow, $DocumentChunksTable, DocumentEmbeddingRow>(
                          currentTable: table,
                          referencedTable: $$DocumentChunksTableReferences._documentEmbeddingsRefsTable(db),
                          managerFromTypedResult: (p0) => $$DocumentChunksTableReferences(db, table, p0).documentEmbeddingsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.chunkId == item.id),
                          typedResults: items,
                        ),
                      if (agentCitationsRefs)
                        await $_getPrefetchedData<DocumentChunkRow, $DocumentChunksTable, AgentCitationRow>(
                          currentTable: table,
                          referencedTable: $$DocumentChunksTableReferences._agentCitationsRefsTable(db),
                          managerFromTypedResult: (p0) => $$DocumentChunksTableReferences(db, table, p0).agentCitationsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.chunkId == item.id),
                          typedResults: items,
                        ),
                      if (documentAnnotationsRefs)
                        await $_getPrefetchedData<DocumentChunkRow, $DocumentChunksTable, DocumentAnnotationRow>(
                          currentTable: table,
                          referencedTable: $$DocumentChunksTableReferences._documentAnnotationsRefsTable(db),
                          managerFromTypedResult: (p0) => $$DocumentChunksTableReferences(db, table, p0).documentAnnotationsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.chunkId == item.id),
                          typedResults: items,
                        ),
                      if (studyFlashcardsRefs)
                        await $_getPrefetchedData<DocumentChunkRow, $DocumentChunksTable, StudyFlashcardRow>(
                          currentTable: table,
                          referencedTable: $$DocumentChunksTableReferences._studyFlashcardsRefsTable(db),
                          managerFromTypedResult: (p0) => $$DocumentChunksTableReferences(db, table, p0).studyFlashcardsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.chunkId == item.id),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$DocumentChunksTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentChunksTable,
      DocumentChunkRow,
      $$DocumentChunksTableFilterComposer,
      $$DocumentChunksTableOrderingComposer,
      $$DocumentChunksTableAnnotationComposer,
      $$DocumentChunksTableCreateCompanionBuilder,
      $$DocumentChunksTableUpdateCompanionBuilder,
      (DocumentChunkRow, $$DocumentChunksTableReferences),
      DocumentChunkRow,
      PrefetchHooks Function({
        bool documentId,
        bool documentEmbeddingsRefs,
        bool agentCitationsRefs,
        bool documentAnnotationsRefs,
        bool studyFlashcardsRefs,
      })
    >;
typedef $$SearchHistoryEntriesTableCreateCompanionBuilder =
    SearchHistoryEntriesCompanion Function({required String id, required String query, required DateTime createdAt, Value<int> rowid});
typedef $$SearchHistoryEntriesTableUpdateCompanionBuilder =
    SearchHistoryEntriesCompanion Function({Value<String> id, Value<String> query, Value<DateTime> createdAt, Value<int> rowid});

class $$SearchHistoryEntriesTableFilterComposer extends Composer<_$FolioDatabase, $SearchHistoryEntriesTable> {
  $$SearchHistoryEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get query => $composableBuilder(column: $table.query, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$SearchHistoryEntriesTableOrderingComposer extends Composer<_$FolioDatabase, $SearchHistoryEntriesTable> {
  $$SearchHistoryEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get query => $composableBuilder(column: $table.query, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$SearchHistoryEntriesTableAnnotationComposer extends Composer<_$FolioDatabase, $SearchHistoryEntriesTable> {
  $$SearchHistoryEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get query => $composableBuilder(column: $table.query, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$SearchHistoryEntriesTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $SearchHistoryEntriesTable,
          SearchHistoryRow,
          $$SearchHistoryEntriesTableFilterComposer,
          $$SearchHistoryEntriesTableOrderingComposer,
          $$SearchHistoryEntriesTableAnnotationComposer,
          $$SearchHistoryEntriesTableCreateCompanionBuilder,
          $$SearchHistoryEntriesTableUpdateCompanionBuilder,
          (SearchHistoryRow, BaseReferences<_$FolioDatabase, $SearchHistoryEntriesTable, SearchHistoryRow>),
          SearchHistoryRow,
          PrefetchHooks Function()
        > {
  $$SearchHistoryEntriesTableTableManager(_$FolioDatabase db, $SearchHistoryEntriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SearchHistoryEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SearchHistoryEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SearchHistoryEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> query = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SearchHistoryEntriesCompanion(id: id, query: query, createdAt: createdAt, rowid: rowid),
          createCompanionCallback:
              ({required String id, required String query, required DateTime createdAt, Value<int> rowid = const Value.absent()}) =>
                  SearchHistoryEntriesCompanion.insert(id: id, query: query, createdAt: createdAt, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SearchHistoryEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $SearchHistoryEntriesTable,
      SearchHistoryRow,
      $$SearchHistoryEntriesTableFilterComposer,
      $$SearchHistoryEntriesTableOrderingComposer,
      $$SearchHistoryEntriesTableAnnotationComposer,
      $$SearchHistoryEntriesTableCreateCompanionBuilder,
      $$SearchHistoryEntriesTableUpdateCompanionBuilder,
      (SearchHistoryRow, BaseReferences<_$FolioDatabase, $SearchHistoryEntriesTable, SearchHistoryRow>),
      SearchHistoryRow,
      PrefetchHooks Function()
    >;
typedef $$IndexingJobsTableCreateCompanionBuilder =
    IndexingJobsCompanion Function({
      required String id,
      required String folderId,
      required String status,
      Value<int> totalFiles,
      Value<int> processedFiles,
      Value<int> failedFiles,
      required DateTime startedAt,
      Value<DateTime?> completedAt,
      Value<String?> errorMessage,
      Value<int> rowid,
    });
typedef $$IndexingJobsTableUpdateCompanionBuilder =
    IndexingJobsCompanion Function({
      Value<String> id,
      Value<String> folderId,
      Value<String> status,
      Value<int> totalFiles,
      Value<int> processedFiles,
      Value<int> failedFiles,
      Value<DateTime> startedAt,
      Value<DateTime?> completedAt,
      Value<String?> errorMessage,
      Value<int> rowid,
    });

final class $$IndexingJobsTableReferences extends BaseReferences<_$FolioDatabase, $IndexingJobsTable, IndexingJobRow> {
  $$IndexingJobsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedFoldersTable _folderIdTable(_$FolioDatabase db) =>
      db.indexedFolders.createAlias('indexing_jobs__folder_id__indexed_folders__id');

  $$IndexedFoldersTableProcessedTableManager get folderId {
    final $_column = $_itemColumn<String>('folder_id')!;

    final manager = $$IndexedFoldersTableTableManager($_db, $_db.indexedFolders).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_folderIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$IndexingJobsTableFilterComposer extends Composer<_$FolioDatabase, $IndexingJobsTable> {
  $$IndexingJobsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get totalFiles => $composableBuilder(column: $table.totalFiles, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get processedFiles => $composableBuilder(column: $table.processedFiles, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get failedFiles => $composableBuilder(column: $table.failedFiles, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get startedAt => $composableBuilder(column: $table.startedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get completedAt => $composableBuilder(column: $table.completedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnFilters(column));

  $$IndexedFoldersTableFilterComposer get folderId {
    final $$IndexedFoldersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableFilterComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$IndexingJobsTableOrderingComposer extends Composer<_$FolioDatabase, $IndexingJobsTable> {
  $$IndexingJobsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get totalFiles => $composableBuilder(column: $table.totalFiles, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get processedFiles =>
      $composableBuilder(column: $table.processedFiles, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get failedFiles => $composableBuilder(column: $table.failedFiles, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get startedAt => $composableBuilder(column: $table.startedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get completedAt => $composableBuilder(column: $table.completedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnOrderings(column));

  $$IndexedFoldersTableOrderingComposer get folderId {
    final $$IndexedFoldersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedFoldersTableOrderingComposer(
        $db: $db,
        $table: $db.indexedFolders,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$IndexingJobsTableAnnotationComposer extends Composer<_$FolioDatabase, $IndexingJobsTable> {
  $$IndexingJobsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get status => $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get totalFiles => $composableBuilder(column: $table.totalFiles, builder: (column) => column);

  GeneratedColumn<int> get processedFiles => $composableBuilder(column: $table.processedFiles, builder: (column) => column);

  GeneratedColumn<int> get failedFiles => $composableBuilder(column: $table.failedFiles, builder: (column) => column);

  GeneratedColumn<DateTime> get startedAt => $composableBuilder(column: $table.startedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get completedAt => $composableBuilder(column: $table.completedAt, builder: (column) => column);

  GeneratedColumn<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => column);

  $$IndexedFoldersTableAnnotationComposer get folderId {
    final $$IndexedFoldersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.folderId,
      referencedTable: $db.indexedFolders,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedFoldersTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedFolders,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$IndexingJobsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $IndexingJobsTable,
          IndexingJobRow,
          $$IndexingJobsTableFilterComposer,
          $$IndexingJobsTableOrderingComposer,
          $$IndexingJobsTableAnnotationComposer,
          $$IndexingJobsTableCreateCompanionBuilder,
          $$IndexingJobsTableUpdateCompanionBuilder,
          (IndexingJobRow, $$IndexingJobsTableReferences),
          IndexingJobRow,
          PrefetchHooks Function({bool folderId})
        > {
  $$IndexingJobsTableTableManager(_$FolioDatabase db, $IndexingJobsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$IndexingJobsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$IndexingJobsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$IndexingJobsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> folderId = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> totalFiles = const Value.absent(),
                Value<int> processedFiles = const Value.absent(),
                Value<int> failedFiles = const Value.absent(),
                Value<DateTime> startedAt = const Value.absent(),
                Value<DateTime?> completedAt = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexingJobsCompanion(
                id: id,
                folderId: folderId,
                status: status,
                totalFiles: totalFiles,
                processedFiles: processedFiles,
                failedFiles: failedFiles,
                startedAt: startedAt,
                completedAt: completedAt,
                errorMessage: errorMessage,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String folderId,
                required String status,
                Value<int> totalFiles = const Value.absent(),
                Value<int> processedFiles = const Value.absent(),
                Value<int> failedFiles = const Value.absent(),
                required DateTime startedAt,
                Value<DateTime?> completedAt = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IndexingJobsCompanion.insert(
                id: id,
                folderId: folderId,
                status: status,
                totalFiles: totalFiles,
                processedFiles: processedFiles,
                failedFiles: failedFiles,
                startedAt: startedAt,
                completedAt: completedAt,
                errorMessage: errorMessage,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$IndexingJobsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({folderId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (folderId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.folderId,
                                referencedTable: $$IndexingJobsTableReferences._folderIdTable(db),
                                referencedColumn: $$IndexingJobsTableReferences._folderIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$IndexingJobsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $IndexingJobsTable,
      IndexingJobRow,
      $$IndexingJobsTableFilterComposer,
      $$IndexingJobsTableOrderingComposer,
      $$IndexingJobsTableAnnotationComposer,
      $$IndexingJobsTableCreateCompanionBuilder,
      $$IndexingJobsTableUpdateCompanionBuilder,
      (IndexingJobRow, $$IndexingJobsTableReferences),
      IndexingJobRow,
      PrefetchHooks Function({bool folderId})
    >;
typedef $$DocumentReadingStatesTableCreateCompanionBuilder =
    DocumentReadingStatesCompanion Function({
      required String documentId,
      Value<int?> pageNumber,
      Value<double?> scrollOffset,
      Value<String?> paragraphId,
      Value<double?> zoomScale,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$DocumentReadingStatesTableUpdateCompanionBuilder =
    DocumentReadingStatesCompanion Function({
      Value<String> documentId,
      Value<int?> pageNumber,
      Value<double?> scrollOffset,
      Value<String?> paragraphId,
      Value<double?> zoomScale,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$DocumentReadingStatesTableReferences
    extends BaseReferences<_$FolioDatabase, $DocumentReadingStatesTable, DocumentReadingStateRow> {
  $$DocumentReadingStatesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_reading_states__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentReadingStatesTableFilterComposer extends Composer<_$FolioDatabase, $DocumentReadingStatesTable> {
  $$DocumentReadingStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get scrollOffset => $composableBuilder(column: $table.scrollOffset, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get paragraphId => $composableBuilder(column: $table.paragraphId, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get zoomScale => $composableBuilder(column: $table.zoomScale, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentReadingStatesTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentReadingStatesTable> {
  $$DocumentReadingStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get scrollOffset => $composableBuilder(column: $table.scrollOffset, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get paragraphId => $composableBuilder(column: $table.paragraphId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get zoomScale => $composableBuilder(column: $table.zoomScale, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentReadingStatesTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentReadingStatesTable> {
  $$DocumentReadingStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get pageNumber => $composableBuilder(column: $table.pageNumber, builder: (column) => column);

  GeneratedColumn<double> get scrollOffset => $composableBuilder(column: $table.scrollOffset, builder: (column) => column);

  GeneratedColumn<String> get paragraphId => $composableBuilder(column: $table.paragraphId, builder: (column) => column);

  GeneratedColumn<double> get zoomScale => $composableBuilder(column: $table.zoomScale, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentReadingStatesTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentReadingStatesTable,
          DocumentReadingStateRow,
          $$DocumentReadingStatesTableFilterComposer,
          $$DocumentReadingStatesTableOrderingComposer,
          $$DocumentReadingStatesTableAnnotationComposer,
          $$DocumentReadingStatesTableCreateCompanionBuilder,
          $$DocumentReadingStatesTableUpdateCompanionBuilder,
          (DocumentReadingStateRow, $$DocumentReadingStatesTableReferences),
          DocumentReadingStateRow,
          PrefetchHooks Function({bool documentId})
        > {
  $$DocumentReadingStatesTableTableManager(_$FolioDatabase db, $DocumentReadingStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentReadingStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentReadingStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentReadingStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> documentId = const Value.absent(),
                Value<int?> pageNumber = const Value.absent(),
                Value<double?> scrollOffset = const Value.absent(),
                Value<String?> paragraphId = const Value.absent(),
                Value<double?> zoomScale = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentReadingStatesCompanion(
                documentId: documentId,
                pageNumber: pageNumber,
                scrollOffset: scrollOffset,
                paragraphId: paragraphId,
                zoomScale: zoomScale,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String documentId,
                Value<int?> pageNumber = const Value.absent(),
                Value<double?> scrollOffset = const Value.absent(),
                Value<String?> paragraphId = const Value.absent(),
                Value<double?> zoomScale = const Value.absent(),
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => DocumentReadingStatesCompanion.insert(
                documentId: documentId,
                pageNumber: pageNumber,
                scrollOffset: scrollOffset,
                paragraphId: paragraphId,
                zoomScale: zoomScale,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentReadingStatesTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$DocumentReadingStatesTableReferences._documentIdTable(db),
                                referencedColumn: $$DocumentReadingStatesTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentReadingStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentReadingStatesTable,
      DocumentReadingStateRow,
      $$DocumentReadingStatesTableFilterComposer,
      $$DocumentReadingStatesTableOrderingComposer,
      $$DocumentReadingStatesTableAnnotationComposer,
      $$DocumentReadingStatesTableCreateCompanionBuilder,
      $$DocumentReadingStatesTableUpdateCompanionBuilder,
      (DocumentReadingStateRow, $$DocumentReadingStatesTableReferences),
      DocumentReadingStateRow,
      PrefetchHooks Function({bool documentId})
    >;
typedef $$ModelAssetsTableCreateCompanionBuilder =
    ModelAssetsCompanion Function({
      required String id,
      required String name,
      required String modelType,
      required String modelFormat,
      required String modelPath,
      Value<String?> tokenizerPath,
      required int modelSize,
      required String modelArchitecture,
      Value<String?> quantization,
      Value<String?> license,
      Value<String?> checksum,
      Value<String?> downloadSource,
      Value<int?> embeddingDimensions,
      Value<int?> maxSequenceLength,
      Value<String> poolingStrategy,
      Value<String?> queryPrefix,
      Value<String?> passagePrefix,
      Value<String?> metadataJson,
      required DateTime installedAt,
      Value<int> rowid,
    });
typedef $$ModelAssetsTableUpdateCompanionBuilder =
    ModelAssetsCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> modelType,
      Value<String> modelFormat,
      Value<String> modelPath,
      Value<String?> tokenizerPath,
      Value<int> modelSize,
      Value<String> modelArchitecture,
      Value<String?> quantization,
      Value<String?> license,
      Value<String?> checksum,
      Value<String?> downloadSource,
      Value<int?> embeddingDimensions,
      Value<int?> maxSequenceLength,
      Value<String> poolingStrategy,
      Value<String?> queryPrefix,
      Value<String?> passagePrefix,
      Value<String?> metadataJson,
      Value<DateTime> installedAt,
      Value<int> rowid,
    });

final class $$ModelAssetsTableReferences extends BaseReferences<_$FolioDatabase, $ModelAssetsTable, ModelAssetRow> {
  $$ModelAssetsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ModelConfigurationsTable, List<ModelConfigurationRow>> _modelConfigurationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.modelConfigurations, aliasName: 'model_assets__id__model_configurations__model_asset_id');

  $$ModelConfigurationsTableProcessedTableManager get modelConfigurationsRefs {
    final manager = $$ModelConfigurationsTableTableManager(
      $_db,
      $_db.modelConfigurations,
    ).filter((f) => f.modelAssetId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_modelConfigurationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$DocumentEmbeddingsTable, List<DocumentEmbeddingRow>> _documentEmbeddingsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentEmbeddings, aliasName: 'model_assets__id__document_embeddings__embedding_model_id');

  $$DocumentEmbeddingsTableProcessedTableManager get documentEmbeddingsRefs {
    final manager = $$DocumentEmbeddingsTableTableManager(
      $_db,
      $_db.documentEmbeddings,
    ).filter((f) => f.embeddingModelId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentEmbeddingsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ModelAssetsTableFilterComposer extends Composer<_$FolioDatabase, $ModelAssetsTable> {
  $$ModelAssetsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelType => $composableBuilder(column: $table.modelType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelFormat => $composableBuilder(column: $table.modelFormat, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelPath => $composableBuilder(column: $table.modelPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get tokenizerPath => $composableBuilder(column: $table.tokenizerPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get modelSize => $composableBuilder(column: $table.modelSize, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelArchitecture =>
      $composableBuilder(column: $table.modelArchitecture, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get license => $composableBuilder(column: $table.license, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get checksum => $composableBuilder(column: $table.checksum, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get downloadSource => $composableBuilder(column: $table.downloadSource, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get embeddingDimensions =>
      $composableBuilder(column: $table.embeddingDimensions, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get maxSequenceLength =>
      $composableBuilder(column: $table.maxSequenceLength, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get poolingStrategy =>
      $composableBuilder(column: $table.poolingStrategy, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get queryPrefix => $composableBuilder(column: $table.queryPrefix, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get passagePrefix => $composableBuilder(column: $table.passagePrefix, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get metadataJson => $composableBuilder(column: $table.metadataJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get installedAt => $composableBuilder(column: $table.installedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> modelConfigurationsRefs(Expression<bool> Function($$ModelConfigurationsTableFilterComposer f) f) {
    final $$ModelConfigurationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.modelConfigurations,
      getReferencedColumn: (t) => t.modelAssetId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ModelConfigurationsTableFilterComposer(
            $db: $db,
            $table: $db.modelConfigurations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<bool> documentEmbeddingsRefs(Expression<bool> Function($$DocumentEmbeddingsTableFilterComposer f) f) {
    final $$DocumentEmbeddingsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentEmbeddings,
      getReferencedColumn: (t) => t.embeddingModelId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentEmbeddingsTableFilterComposer(
            $db: $db,
            $table: $db.documentEmbeddings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ModelAssetsTableOrderingComposer extends Composer<_$FolioDatabase, $ModelAssetsTable> {
  $$ModelAssetsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelType => $composableBuilder(column: $table.modelType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelFormat => $composableBuilder(column: $table.modelFormat, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelPath => $composableBuilder(column: $table.modelPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get tokenizerPath =>
      $composableBuilder(column: $table.tokenizerPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get modelSize => $composableBuilder(column: $table.modelSize, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelArchitecture =>
      $composableBuilder(column: $table.modelArchitecture, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get license => $composableBuilder(column: $table.license, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get checksum => $composableBuilder(column: $table.checksum, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get downloadSource =>
      $composableBuilder(column: $table.downloadSource, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get embeddingDimensions =>
      $composableBuilder(column: $table.embeddingDimensions, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get maxSequenceLength =>
      $composableBuilder(column: $table.maxSequenceLength, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get poolingStrategy =>
      $composableBuilder(column: $table.poolingStrategy, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get queryPrefix => $composableBuilder(column: $table.queryPrefix, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get passagePrefix =>
      $composableBuilder(column: $table.passagePrefix, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get metadataJson => $composableBuilder(column: $table.metadataJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get installedAt => $composableBuilder(column: $table.installedAt, builder: (column) => ColumnOrderings(column));
}

class $$ModelAssetsTableAnnotationComposer extends Composer<_$FolioDatabase, $ModelAssetsTable> {
  $$ModelAssetsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get modelType => $composableBuilder(column: $table.modelType, builder: (column) => column);

  GeneratedColumn<String> get modelFormat => $composableBuilder(column: $table.modelFormat, builder: (column) => column);

  GeneratedColumn<String> get modelPath => $composableBuilder(column: $table.modelPath, builder: (column) => column);

  GeneratedColumn<String> get tokenizerPath => $composableBuilder(column: $table.tokenizerPath, builder: (column) => column);

  GeneratedColumn<int> get modelSize => $composableBuilder(column: $table.modelSize, builder: (column) => column);

  GeneratedColumn<String> get modelArchitecture => $composableBuilder(column: $table.modelArchitecture, builder: (column) => column);

  GeneratedColumn<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => column);

  GeneratedColumn<String> get license => $composableBuilder(column: $table.license, builder: (column) => column);

  GeneratedColumn<String> get checksum => $composableBuilder(column: $table.checksum, builder: (column) => column);

  GeneratedColumn<String> get downloadSource => $composableBuilder(column: $table.downloadSource, builder: (column) => column);

  GeneratedColumn<int> get embeddingDimensions => $composableBuilder(column: $table.embeddingDimensions, builder: (column) => column);

  GeneratedColumn<int> get maxSequenceLength => $composableBuilder(column: $table.maxSequenceLength, builder: (column) => column);

  GeneratedColumn<String> get poolingStrategy => $composableBuilder(column: $table.poolingStrategy, builder: (column) => column);

  GeneratedColumn<String> get queryPrefix => $composableBuilder(column: $table.queryPrefix, builder: (column) => column);

  GeneratedColumn<String> get passagePrefix => $composableBuilder(column: $table.passagePrefix, builder: (column) => column);

  GeneratedColumn<String> get metadataJson => $composableBuilder(column: $table.metadataJson, builder: (column) => column);

  GeneratedColumn<DateTime> get installedAt => $composableBuilder(column: $table.installedAt, builder: (column) => column);

  Expression<T> modelConfigurationsRefs<T extends Object>(Expression<T> Function($$ModelConfigurationsTableAnnotationComposer a) f) {
    final $$ModelConfigurationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.modelConfigurations,
      getReferencedColumn: (t) => t.modelAssetId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ModelConfigurationsTableAnnotationComposer(
            $db: $db,
            $table: $db.modelConfigurations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }

  Expression<T> documentEmbeddingsRefs<T extends Object>(Expression<T> Function($$DocumentEmbeddingsTableAnnotationComposer a) f) {
    final $$DocumentEmbeddingsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentEmbeddings,
      getReferencedColumn: (t) => t.embeddingModelId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentEmbeddingsTableAnnotationComposer(
            $db: $db,
            $table: $db.documentEmbeddings,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ModelAssetsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $ModelAssetsTable,
          ModelAssetRow,
          $$ModelAssetsTableFilterComposer,
          $$ModelAssetsTableOrderingComposer,
          $$ModelAssetsTableAnnotationComposer,
          $$ModelAssetsTableCreateCompanionBuilder,
          $$ModelAssetsTableUpdateCompanionBuilder,
          (ModelAssetRow, $$ModelAssetsTableReferences),
          ModelAssetRow,
          PrefetchHooks Function({bool modelConfigurationsRefs, bool documentEmbeddingsRefs})
        > {
  $$ModelAssetsTableTableManager(_$FolioDatabase db, $ModelAssetsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ModelAssetsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ModelAssetsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ModelAssetsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> modelType = const Value.absent(),
                Value<String> modelFormat = const Value.absent(),
                Value<String> modelPath = const Value.absent(),
                Value<String?> tokenizerPath = const Value.absent(),
                Value<int> modelSize = const Value.absent(),
                Value<String> modelArchitecture = const Value.absent(),
                Value<String?> quantization = const Value.absent(),
                Value<String?> license = const Value.absent(),
                Value<String?> checksum = const Value.absent(),
                Value<String?> downloadSource = const Value.absent(),
                Value<int?> embeddingDimensions = const Value.absent(),
                Value<int?> maxSequenceLength = const Value.absent(),
                Value<String> poolingStrategy = const Value.absent(),
                Value<String?> queryPrefix = const Value.absent(),
                Value<String?> passagePrefix = const Value.absent(),
                Value<String?> metadataJson = const Value.absent(),
                Value<DateTime> installedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ModelAssetsCompanion(
                id: id,
                name: name,
                modelType: modelType,
                modelFormat: modelFormat,
                modelPath: modelPath,
                tokenizerPath: tokenizerPath,
                modelSize: modelSize,
                modelArchitecture: modelArchitecture,
                quantization: quantization,
                license: license,
                checksum: checksum,
                downloadSource: downloadSource,
                embeddingDimensions: embeddingDimensions,
                maxSequenceLength: maxSequenceLength,
                poolingStrategy: poolingStrategy,
                queryPrefix: queryPrefix,
                passagePrefix: passagePrefix,
                metadataJson: metadataJson,
                installedAt: installedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String modelType,
                required String modelFormat,
                required String modelPath,
                Value<String?> tokenizerPath = const Value.absent(),
                required int modelSize,
                required String modelArchitecture,
                Value<String?> quantization = const Value.absent(),
                Value<String?> license = const Value.absent(),
                Value<String?> checksum = const Value.absent(),
                Value<String?> downloadSource = const Value.absent(),
                Value<int?> embeddingDimensions = const Value.absent(),
                Value<int?> maxSequenceLength = const Value.absent(),
                Value<String> poolingStrategy = const Value.absent(),
                Value<String?> queryPrefix = const Value.absent(),
                Value<String?> passagePrefix = const Value.absent(),
                Value<String?> metadataJson = const Value.absent(),
                required DateTime installedAt,
                Value<int> rowid = const Value.absent(),
              }) => ModelAssetsCompanion.insert(
                id: id,
                name: name,
                modelType: modelType,
                modelFormat: modelFormat,
                modelPath: modelPath,
                tokenizerPath: tokenizerPath,
                modelSize: modelSize,
                modelArchitecture: modelArchitecture,
                quantization: quantization,
                license: license,
                checksum: checksum,
                downloadSource: downloadSource,
                embeddingDimensions: embeddingDimensions,
                maxSequenceLength: maxSequenceLength,
                poolingStrategy: poolingStrategy,
                queryPrefix: queryPrefix,
                passagePrefix: passagePrefix,
                metadataJson: metadataJson,
                installedAt: installedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$ModelAssetsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({modelConfigurationsRefs = false, documentEmbeddingsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (modelConfigurationsRefs) db.modelConfigurations,
                if (documentEmbeddingsRefs) db.documentEmbeddings,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (modelConfigurationsRefs)
                    await $_getPrefetchedData<ModelAssetRow, $ModelAssetsTable, ModelConfigurationRow>(
                      currentTable: table,
                      referencedTable: $$ModelAssetsTableReferences._modelConfigurationsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ModelAssetsTableReferences(db, table, p0).modelConfigurationsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.modelAssetId == item.id),
                      typedResults: items,
                    ),
                  if (documentEmbeddingsRefs)
                    await $_getPrefetchedData<ModelAssetRow, $ModelAssetsTable, DocumentEmbeddingRow>(
                      currentTable: table,
                      referencedTable: $$ModelAssetsTableReferences._documentEmbeddingsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ModelAssetsTableReferences(db, table, p0).documentEmbeddingsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.embeddingModelId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ModelAssetsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $ModelAssetsTable,
      ModelAssetRow,
      $$ModelAssetsTableFilterComposer,
      $$ModelAssetsTableOrderingComposer,
      $$ModelAssetsTableAnnotationComposer,
      $$ModelAssetsTableCreateCompanionBuilder,
      $$ModelAssetsTableUpdateCompanionBuilder,
      (ModelAssetRow, $$ModelAssetsTableReferences),
      ModelAssetRow,
      PrefetchHooks Function({bool modelConfigurationsRefs, bool documentEmbeddingsRefs})
    >;
typedef $$ModelConfigurationsTableCreateCompanionBuilder =
    ModelConfigurationsCompanion Function({
      required String id,
      required String modelAssetId,
      required String role,
      Value<String> configurationJson,
      Value<bool> isDefault,
      Value<int> rowid,
    });
typedef $$ModelConfigurationsTableUpdateCompanionBuilder =
    ModelConfigurationsCompanion Function({
      Value<String> id,
      Value<String> modelAssetId,
      Value<String> role,
      Value<String> configurationJson,
      Value<bool> isDefault,
      Value<int> rowid,
    });

final class $$ModelConfigurationsTableReferences extends BaseReferences<_$FolioDatabase, $ModelConfigurationsTable, ModelConfigurationRow> {
  $$ModelConfigurationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ModelAssetsTable _modelAssetIdTable(_$FolioDatabase db) =>
      db.modelAssets.createAlias('model_configurations__model_asset_id__model_assets__id');

  $$ModelAssetsTableProcessedTableManager get modelAssetId {
    final $_column = $_itemColumn<String>('model_asset_id')!;

    final manager = $$ModelAssetsTableTableManager($_db, $_db.modelAssets).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_modelAssetIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$ModelConfigurationsTableFilterComposer extends Composer<_$FolioDatabase, $ModelConfigurationsTable> {
  $$ModelConfigurationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get configurationJson =>
      $composableBuilder(column: $table.configurationJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => ColumnFilters(column));

  $$ModelAssetsTableFilterComposer get modelAssetId {
    final $$ModelAssetsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.modelAssetId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableFilterComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$ModelConfigurationsTableOrderingComposer extends Composer<_$FolioDatabase, $ModelConfigurationsTable> {
  $$ModelConfigurationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get configurationJson =>
      $composableBuilder(column: $table.configurationJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => ColumnOrderings(column));

  $$ModelAssetsTableOrderingComposer get modelAssetId {
    final $$ModelAssetsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.modelAssetId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableOrderingComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$ModelConfigurationsTableAnnotationComposer extends Composer<_$FolioDatabase, $ModelConfigurationsTable> {
  $$ModelConfigurationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get role => $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get configurationJson => $composableBuilder(column: $table.configurationJson, builder: (column) => column);

  GeneratedColumn<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => column);

  $$ModelAssetsTableAnnotationComposer get modelAssetId {
    final $$ModelAssetsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.modelAssetId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableAnnotationComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$ModelConfigurationsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $ModelConfigurationsTable,
          ModelConfigurationRow,
          $$ModelConfigurationsTableFilterComposer,
          $$ModelConfigurationsTableOrderingComposer,
          $$ModelConfigurationsTableAnnotationComposer,
          $$ModelConfigurationsTableCreateCompanionBuilder,
          $$ModelConfigurationsTableUpdateCompanionBuilder,
          (ModelConfigurationRow, $$ModelConfigurationsTableReferences),
          ModelConfigurationRow,
          PrefetchHooks Function({bool modelAssetId})
        > {
  $$ModelConfigurationsTableTableManager(_$FolioDatabase db, $ModelConfigurationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ModelConfigurationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ModelConfigurationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ModelConfigurationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> modelAssetId = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> configurationJson = const Value.absent(),
                Value<bool> isDefault = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ModelConfigurationsCompanion(
                id: id,
                modelAssetId: modelAssetId,
                role: role,
                configurationJson: configurationJson,
                isDefault: isDefault,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String modelAssetId,
                required String role,
                Value<String> configurationJson = const Value.absent(),
                Value<bool> isDefault = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ModelConfigurationsCompanion.insert(
                id: id,
                modelAssetId: modelAssetId,
                role: role,
                configurationJson: configurationJson,
                isDefault: isDefault,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$ModelConfigurationsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({modelAssetId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (modelAssetId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.modelAssetId,
                                referencedTable: $$ModelConfigurationsTableReferences._modelAssetIdTable(db),
                                referencedColumn: $$ModelConfigurationsTableReferences._modelAssetIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ModelConfigurationsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $ModelConfigurationsTable,
      ModelConfigurationRow,
      $$ModelConfigurationsTableFilterComposer,
      $$ModelConfigurationsTableOrderingComposer,
      $$ModelConfigurationsTableAnnotationComposer,
      $$ModelConfigurationsTableCreateCompanionBuilder,
      $$ModelConfigurationsTableUpdateCompanionBuilder,
      (ModelConfigurationRow, $$ModelConfigurationsTableReferences),
      ModelConfigurationRow,
      PrefetchHooks Function({bool modelAssetId})
    >;
typedef $$DocumentEmbeddingsTableCreateCompanionBuilder =
    DocumentEmbeddingsCompanion Function({
      required String id,
      required String chunkId,
      required String embeddingModelId,
      required Uint8List vectorData,
      required int vectorDimensions,
      Value<String> quantization,
      Value<double> vectorScale,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$DocumentEmbeddingsTableUpdateCompanionBuilder =
    DocumentEmbeddingsCompanion Function({
      Value<String> id,
      Value<String> chunkId,
      Value<String> embeddingModelId,
      Value<Uint8List> vectorData,
      Value<int> vectorDimensions,
      Value<String> quantization,
      Value<double> vectorScale,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$DocumentEmbeddingsTableReferences extends BaseReferences<_$FolioDatabase, $DocumentEmbeddingsTable, DocumentEmbeddingRow> {
  $$DocumentEmbeddingsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $DocumentChunksTable _chunkIdTable(_$FolioDatabase db) =>
      db.documentChunks.createAlias('document_embeddings__chunk_id__document_chunks__id');

  $$DocumentChunksTableProcessedTableManager get chunkId {
    final $_column = $_itemColumn<String>('chunk_id')!;

    final manager = $$DocumentChunksTableTableManager($_db, $_db.documentChunks).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_chunkIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $ModelAssetsTable _embeddingModelIdTable(_$FolioDatabase db) =>
      db.modelAssets.createAlias('document_embeddings__embedding_model_id__model_assets__id');

  $$ModelAssetsTableProcessedTableManager get embeddingModelId {
    final $_column = $_itemColumn<String>('embedding_model_id')!;

    final manager = $$ModelAssetsTableTableManager($_db, $_db.modelAssets).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_embeddingModelIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentEmbeddingsTableFilterComposer extends Composer<_$FolioDatabase, $DocumentEmbeddingsTable> {
  $$DocumentEmbeddingsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<Uint8List> get vectorData => $composableBuilder(column: $table.vectorData, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get vectorDimensions =>
      $composableBuilder(column: $table.vectorDimensions, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get vectorScale => $composableBuilder(column: $table.vectorScale, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$DocumentChunksTableFilterComposer get chunkId {
    final $$DocumentChunksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableFilterComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$ModelAssetsTableFilterComposer get embeddingModelId {
    final $$ModelAssetsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.embeddingModelId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableFilterComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentEmbeddingsTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentEmbeddingsTable> {
  $$DocumentEmbeddingsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<Uint8List> get vectorData => $composableBuilder(column: $table.vectorData, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get vectorDimensions =>
      $composableBuilder(column: $table.vectorDimensions, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get vectorScale => $composableBuilder(column: $table.vectorScale, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$DocumentChunksTableOrderingComposer get chunkId {
    final $$DocumentChunksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableOrderingComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$ModelAssetsTableOrderingComposer get embeddingModelId {
    final $$ModelAssetsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.embeddingModelId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableOrderingComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentEmbeddingsTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentEmbeddingsTable> {
  $$DocumentEmbeddingsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<Uint8List> get vectorData => $composableBuilder(column: $table.vectorData, builder: (column) => column);

  GeneratedColumn<int> get vectorDimensions => $composableBuilder(column: $table.vectorDimensions, builder: (column) => column);

  GeneratedColumn<String> get quantization => $composableBuilder(column: $table.quantization, builder: (column) => column);

  GeneratedColumn<double> get vectorScale => $composableBuilder(column: $table.vectorScale, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$DocumentChunksTableAnnotationComposer get chunkId {
    final $$DocumentChunksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentChunksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentChunks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$ModelAssetsTableAnnotationComposer get embeddingModelId {
    final $$ModelAssetsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.embeddingModelId,
      referencedTable: $db.modelAssets,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$ModelAssetsTableAnnotationComposer(
        $db: $db,
        $table: $db.modelAssets,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentEmbeddingsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentEmbeddingsTable,
          DocumentEmbeddingRow,
          $$DocumentEmbeddingsTableFilterComposer,
          $$DocumentEmbeddingsTableOrderingComposer,
          $$DocumentEmbeddingsTableAnnotationComposer,
          $$DocumentEmbeddingsTableCreateCompanionBuilder,
          $$DocumentEmbeddingsTableUpdateCompanionBuilder,
          (DocumentEmbeddingRow, $$DocumentEmbeddingsTableReferences),
          DocumentEmbeddingRow,
          PrefetchHooks Function({bool chunkId, bool embeddingModelId})
        > {
  $$DocumentEmbeddingsTableTableManager(_$FolioDatabase db, $DocumentEmbeddingsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentEmbeddingsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentEmbeddingsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentEmbeddingsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> chunkId = const Value.absent(),
                Value<String> embeddingModelId = const Value.absent(),
                Value<Uint8List> vectorData = const Value.absent(),
                Value<int> vectorDimensions = const Value.absent(),
                Value<String> quantization = const Value.absent(),
                Value<double> vectorScale = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentEmbeddingsCompanion(
                id: id,
                chunkId: chunkId,
                embeddingModelId: embeddingModelId,
                vectorData: vectorData,
                vectorDimensions: vectorDimensions,
                quantization: quantization,
                vectorScale: vectorScale,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String chunkId,
                required String embeddingModelId,
                required Uint8List vectorData,
                required int vectorDimensions,
                Value<String> quantization = const Value.absent(),
                Value<double> vectorScale = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => DocumentEmbeddingsCompanion.insert(
                id: id,
                chunkId: chunkId,
                embeddingModelId: embeddingModelId,
                vectorData: vectorData,
                vectorDimensions: vectorDimensions,
                quantization: quantization,
                vectorScale: vectorScale,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentEmbeddingsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({chunkId = false, embeddingModelId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (chunkId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.chunkId,
                                referencedTable: $$DocumentEmbeddingsTableReferences._chunkIdTable(db),
                                referencedColumn: $$DocumentEmbeddingsTableReferences._chunkIdTable(db).id,
                              )
                              as T;
                    }
                    if (embeddingModelId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.embeddingModelId,
                                referencedTable: $$DocumentEmbeddingsTableReferences._embeddingModelIdTable(db),
                                referencedColumn: $$DocumentEmbeddingsTableReferences._embeddingModelIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentEmbeddingsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentEmbeddingsTable,
      DocumentEmbeddingRow,
      $$DocumentEmbeddingsTableFilterComposer,
      $$DocumentEmbeddingsTableOrderingComposer,
      $$DocumentEmbeddingsTableAnnotationComposer,
      $$DocumentEmbeddingsTableCreateCompanionBuilder,
      $$DocumentEmbeddingsTableUpdateCompanionBuilder,
      (DocumentEmbeddingRow, $$DocumentEmbeddingsTableReferences),
      DocumentEmbeddingRow,
      PrefetchHooks Function({bool chunkId, bool embeddingModelId})
    >;
typedef $$ProviderConfigurationsTableCreateCompanionBuilder =
    ProviderConfigurationsCompanion Function({
      required String id,
      required String providerType,
      required String name,
      required String endpoint,
      Value<String?> encryptedApiKeyReference,
      required String modelIdentifier,
      Value<String> configurationJson,
      Value<bool> enabled,
      Value<bool> isDefault,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$ProviderConfigurationsTableUpdateCompanionBuilder =
    ProviderConfigurationsCompanion Function({
      Value<String> id,
      Value<String> providerType,
      Value<String> name,
      Value<String> endpoint,
      Value<String?> encryptedApiKeyReference,
      Value<String> modelIdentifier,
      Value<String> configurationJson,
      Value<bool> enabled,
      Value<bool> isDefault,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$ProviderConfigurationsTableReferences
    extends BaseReferences<_$FolioDatabase, $ProviderConfigurationsTable, ProviderConfigurationRow> {
  $$ProviderConfigurationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$AgentConversationsTable, List<AgentConversationRow>> _agentConversationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentConversations, aliasName: 'provider_configurations__id__agent_conversations__provider_id');

  $$AgentConversationsTableProcessedTableManager get agentConversationsRefs {
    final manager = $$AgentConversationsTableTableManager(
      $_db,
      $_db.agentConversations,
    ).filter((f) => f.providerId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentConversationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ProviderConfigurationsTableFilterComposer extends Composer<_$FolioDatabase, $ProviderConfigurationsTable> {
  $$ProviderConfigurationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get providerType => $composableBuilder(column: $table.providerType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get endpoint => $composableBuilder(column: $table.endpoint, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get encryptedApiKeyReference =>
      $composableBuilder(column: $table.encryptedApiKeyReference, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelIdentifier =>
      $composableBuilder(column: $table.modelIdentifier, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get configurationJson =>
      $composableBuilder(column: $table.configurationJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> agentConversationsRefs(Expression<bool> Function($$AgentConversationsTableFilterComposer f) f) {
    final $$AgentConversationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.providerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableFilterComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ProviderConfigurationsTableOrderingComposer extends Composer<_$FolioDatabase, $ProviderConfigurationsTable> {
  $$ProviderConfigurationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get providerType => $composableBuilder(column: $table.providerType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get endpoint => $composableBuilder(column: $table.endpoint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get encryptedApiKeyReference =>
      $composableBuilder(column: $table.encryptedApiKeyReference, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelIdentifier =>
      $composableBuilder(column: $table.modelIdentifier, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get configurationJson =>
      $composableBuilder(column: $table.configurationJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$ProviderConfigurationsTableAnnotationComposer extends Composer<_$FolioDatabase, $ProviderConfigurationsTable> {
  $$ProviderConfigurationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get providerType => $composableBuilder(column: $table.providerType, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get endpoint => $composableBuilder(column: $table.endpoint, builder: (column) => column);

  GeneratedColumn<String> get encryptedApiKeyReference =>
      $composableBuilder(column: $table.encryptedApiKeyReference, builder: (column) => column);

  GeneratedColumn<String> get modelIdentifier => $composableBuilder(column: $table.modelIdentifier, builder: (column) => column);

  GeneratedColumn<String> get configurationJson => $composableBuilder(column: $table.configurationJson, builder: (column) => column);

  GeneratedColumn<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<bool> get isDefault => $composableBuilder(column: $table.isDefault, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> agentConversationsRefs<T extends Object>(Expression<T> Function($$AgentConversationsTableAnnotationComposer a) f) {
    final $$AgentConversationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.providerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ProviderConfigurationsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $ProviderConfigurationsTable,
          ProviderConfigurationRow,
          $$ProviderConfigurationsTableFilterComposer,
          $$ProviderConfigurationsTableOrderingComposer,
          $$ProviderConfigurationsTableAnnotationComposer,
          $$ProviderConfigurationsTableCreateCompanionBuilder,
          $$ProviderConfigurationsTableUpdateCompanionBuilder,
          (ProviderConfigurationRow, $$ProviderConfigurationsTableReferences),
          ProviderConfigurationRow,
          PrefetchHooks Function({bool agentConversationsRefs})
        > {
  $$ProviderConfigurationsTableTableManager(_$FolioDatabase db, $ProviderConfigurationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ProviderConfigurationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ProviderConfigurationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ProviderConfigurationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> providerType = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> endpoint = const Value.absent(),
                Value<String?> encryptedApiKeyReference = const Value.absent(),
                Value<String> modelIdentifier = const Value.absent(),
                Value<String> configurationJson = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> isDefault = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ProviderConfigurationsCompanion(
                id: id,
                providerType: providerType,
                name: name,
                endpoint: endpoint,
                encryptedApiKeyReference: encryptedApiKeyReference,
                modelIdentifier: modelIdentifier,
                configurationJson: configurationJson,
                enabled: enabled,
                isDefault: isDefault,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String providerType,
                required String name,
                required String endpoint,
                Value<String?> encryptedApiKeyReference = const Value.absent(),
                required String modelIdentifier,
                Value<String> configurationJson = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<bool> isDefault = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ProviderConfigurationsCompanion.insert(
                id: id,
                providerType: providerType,
                name: name,
                endpoint: endpoint,
                encryptedApiKeyReference: encryptedApiKeyReference,
                modelIdentifier: modelIdentifier,
                configurationJson: configurationJson,
                enabled: enabled,
                isDefault: isDefault,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$ProviderConfigurationsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({agentConversationsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (agentConversationsRefs) db.agentConversations],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (agentConversationsRefs)
                    await $_getPrefetchedData<ProviderConfigurationRow, $ProviderConfigurationsTable, AgentConversationRow>(
                      currentTable: table,
                      referencedTable: $$ProviderConfigurationsTableReferences._agentConversationsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ProviderConfigurationsTableReferences(db, table, p0).agentConversationsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.providerId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ProviderConfigurationsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $ProviderConfigurationsTable,
      ProviderConfigurationRow,
      $$ProviderConfigurationsTableFilterComposer,
      $$ProviderConfigurationsTableOrderingComposer,
      $$ProviderConfigurationsTableAnnotationComposer,
      $$ProviderConfigurationsTableCreateCompanionBuilder,
      $$ProviderConfigurationsTableUpdateCompanionBuilder,
      (ProviderConfigurationRow, $$ProviderConfigurationsTableReferences),
      ProviderConfigurationRow,
      PrefetchHooks Function({bool agentConversationsRefs})
    >;
typedef $$AgentConversationsTableCreateCompanionBuilder =
    AgentConversationsCompanion Function({
      required String id,
      required String title,
      Value<String?> providerId,
      Value<String?> modelId,
      Value<String> agentMode,
      Value<String?> retrievalSettingsJson,
      Value<DateTime?> contextClearedAt,
      Value<String?> memorySummary,
      Value<DateTime?> memorySummaryUpdatedAt,
      Value<int?> memorySummaryUpToSequence,
      Value<bool> isPinned,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$AgentConversationsTableUpdateCompanionBuilder =
    AgentConversationsCompanion Function({
      Value<String> id,
      Value<String> title,
      Value<String?> providerId,
      Value<String?> modelId,
      Value<String> agentMode,
      Value<String?> retrievalSettingsJson,
      Value<DateTime?> contextClearedAt,
      Value<String?> memorySummary,
      Value<DateTime?> memorySummaryUpdatedAt,
      Value<int?> memorySummaryUpToSequence,
      Value<bool> isPinned,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$AgentConversationsTableReferences extends BaseReferences<_$FolioDatabase, $AgentConversationsTable, AgentConversationRow> {
  $$AgentConversationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ProviderConfigurationsTable _providerIdTable(_$FolioDatabase db) =>
      db.providerConfigurations.createAlias('agent_conversations__provider_id__provider_configurations__id');

  $$ProviderConfigurationsTableProcessedTableManager? get providerId {
    final $_column = $_itemColumn<String>('provider_id');
    if ($_column == null) return null;
    final manager = $$ProviderConfigurationsTableTableManager($_db, $_db.providerConfigurations).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_providerIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$AgentMessagesTable, List<AgentMessageRow>> _agentMessagesRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentMessages, aliasName: 'agent_conversations__id__agent_messages__conversation_id');

  $$AgentMessagesTableProcessedTableManager get agentMessagesRefs {
    final manager = $$AgentMessagesTableTableManager(
      $_db,
      $_db.agentMessages,
    ).filter((f) => f.conversationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentMessagesRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$AgentMemoriesTable, List<AgentMemoryRow>> _agentMemoriesRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentMemories, aliasName: 'agent_conversations__id__agent_memories__source_conversation_id');

  $$AgentMemoriesTableProcessedTableManager get agentMemoriesRefs {
    final manager = $$AgentMemoriesTableTableManager(
      $_db,
      $_db.agentMemories,
    ).filter((f) => f.sourceConversationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentMemoriesRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$EphemeralAttachmentsTable, List<EphemeralAttachmentRow>> _ephemeralAttachmentsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.ephemeralAttachments, aliasName: 'agent_conversations__id__ephemeral_attachments__conversation_id');

  $$EphemeralAttachmentsTableProcessedTableManager get ephemeralAttachmentsRefs {
    final manager = $$EphemeralAttachmentsTableTableManager(
      $_db,
      $_db.ephemeralAttachments,
    ).filter((f) => f.conversationId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_ephemeralAttachmentsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$AgentConversationsTableFilterComposer extends Composer<_$FolioDatabase, $AgentConversationsTable> {
  $$AgentConversationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get modelId => $composableBuilder(column: $table.modelId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get retrievalSettingsJson =>
      $composableBuilder(column: $table.retrievalSettingsJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get contextClearedAt =>
      $composableBuilder(column: $table.contextClearedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get memorySummary => $composableBuilder(column: $table.memorySummary, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get memorySummaryUpdatedAt =>
      $composableBuilder(column: $table.memorySummaryUpdatedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get memorySummaryUpToSequence =>
      $composableBuilder(column: $table.memorySummaryUpToSequence, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isPinned => $composableBuilder(column: $table.isPinned, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  $$ProviderConfigurationsTableFilterComposer get providerId {
    final $$ProviderConfigurationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.providerId,
      referencedTable: $db.providerConfigurations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ProviderConfigurationsTableFilterComposer(
            $db: $db,
            $table: $db.providerConfigurations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> agentMessagesRefs(Expression<bool> Function($$AgentMessagesTableFilterComposer f) f) {
    final $$AgentMessagesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.conversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMessagesTableFilterComposer(
        $db: $db,
        $table: $db.agentMessages,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> agentMemoriesRefs(Expression<bool> Function($$AgentMemoriesTableFilterComposer f) f) {
    final $$AgentMemoriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMemories,
      getReferencedColumn: (t) => t.sourceConversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMemoriesTableFilterComposer(
        $db: $db,
        $table: $db.agentMemories,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<bool> ephemeralAttachmentsRefs(Expression<bool> Function($$EphemeralAttachmentsTableFilterComposer f) f) {
    final $$EphemeralAttachmentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.ephemeralAttachments,
      getReferencedColumn: (t) => t.conversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$EphemeralAttachmentsTableFilterComposer(
            $db: $db,
            $table: $db.ephemeralAttachments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AgentConversationsTableOrderingComposer extends Composer<_$FolioDatabase, $AgentConversationsTable> {
  $$AgentConversationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get modelId => $composableBuilder(column: $table.modelId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get retrievalSettingsJson =>
      $composableBuilder(column: $table.retrievalSettingsJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get contextClearedAt =>
      $composableBuilder(column: $table.contextClearedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get memorySummary =>
      $composableBuilder(column: $table.memorySummary, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get memorySummaryUpdatedAt =>
      $composableBuilder(column: $table.memorySummaryUpdatedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get memorySummaryUpToSequence =>
      $composableBuilder(column: $table.memorySummaryUpToSequence, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isPinned => $composableBuilder(column: $table.isPinned, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  $$ProviderConfigurationsTableOrderingComposer get providerId {
    final $$ProviderConfigurationsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.providerId,
      referencedTable: $db.providerConfigurations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ProviderConfigurationsTableOrderingComposer(
            $db: $db,
            $table: $db.providerConfigurations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentConversationsTableAnnotationComposer extends Composer<_$FolioDatabase, $AgentConversationsTable> {
  $$AgentConversationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get modelId => $composableBuilder(column: $table.modelId, builder: (column) => column);

  GeneratedColumn<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => column);

  GeneratedColumn<String> get retrievalSettingsJson =>
      $composableBuilder(column: $table.retrievalSettingsJson, builder: (column) => column);

  GeneratedColumn<DateTime> get contextClearedAt => $composableBuilder(column: $table.contextClearedAt, builder: (column) => column);

  GeneratedColumn<String> get memorySummary => $composableBuilder(column: $table.memorySummary, builder: (column) => column);

  GeneratedColumn<DateTime> get memorySummaryUpdatedAt =>
      $composableBuilder(column: $table.memorySummaryUpdatedAt, builder: (column) => column);

  GeneratedColumn<int> get memorySummaryUpToSequence =>
      $composableBuilder(column: $table.memorySummaryUpToSequence, builder: (column) => column);

  GeneratedColumn<bool> get isPinned => $composableBuilder(column: $table.isPinned, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$ProviderConfigurationsTableAnnotationComposer get providerId {
    final $$ProviderConfigurationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.providerId,
      referencedTable: $db.providerConfigurations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$ProviderConfigurationsTableAnnotationComposer(
            $db: $db,
            $table: $db.providerConfigurations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> agentMessagesRefs<T extends Object>(Expression<T> Function($$AgentMessagesTableAnnotationComposer a) f) {
    final $$AgentMessagesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.conversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMessagesTableAnnotationComposer(
        $db: $db,
        $table: $db.agentMessages,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<T> agentMemoriesRefs<T extends Object>(Expression<T> Function($$AgentMemoriesTableAnnotationComposer a) f) {
    final $$AgentMemoriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentMemories,
      getReferencedColumn: (t) => t.sourceConversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMemoriesTableAnnotationComposer(
        $db: $db,
        $table: $db.agentMemories,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }

  Expression<T> ephemeralAttachmentsRefs<T extends Object>(Expression<T> Function($$EphemeralAttachmentsTableAnnotationComposer a) f) {
    final $$EphemeralAttachmentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.ephemeralAttachments,
      getReferencedColumn: (t) => t.conversationId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$EphemeralAttachmentsTableAnnotationComposer(
            $db: $db,
            $table: $db.ephemeralAttachments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AgentConversationsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $AgentConversationsTable,
          AgentConversationRow,
          $$AgentConversationsTableFilterComposer,
          $$AgentConversationsTableOrderingComposer,
          $$AgentConversationsTableAnnotationComposer,
          $$AgentConversationsTableCreateCompanionBuilder,
          $$AgentConversationsTableUpdateCompanionBuilder,
          (AgentConversationRow, $$AgentConversationsTableReferences),
          AgentConversationRow,
          PrefetchHooks Function({bool providerId, bool agentMessagesRefs, bool agentMemoriesRefs, bool ephemeralAttachmentsRefs})
        > {
  $$AgentConversationsTableTableManager(_$FolioDatabase db, $AgentConversationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentConversationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentConversationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentConversationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String?> providerId = const Value.absent(),
                Value<String?> modelId = const Value.absent(),
                Value<String> agentMode = const Value.absent(),
                Value<String?> retrievalSettingsJson = const Value.absent(),
                Value<DateTime?> contextClearedAt = const Value.absent(),
                Value<String?> memorySummary = const Value.absent(),
                Value<DateTime?> memorySummaryUpdatedAt = const Value.absent(),
                Value<int?> memorySummaryUpToSequence = const Value.absent(),
                Value<bool> isPinned = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentConversationsCompanion(
                id: id,
                title: title,
                providerId: providerId,
                modelId: modelId,
                agentMode: agentMode,
                retrievalSettingsJson: retrievalSettingsJson,
                contextClearedAt: contextClearedAt,
                memorySummary: memorySummary,
                memorySummaryUpdatedAt: memorySummaryUpdatedAt,
                memorySummaryUpToSequence: memorySummaryUpToSequence,
                isPinned: isPinned,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String?> providerId = const Value.absent(),
                Value<String?> modelId = const Value.absent(),
                Value<String> agentMode = const Value.absent(),
                Value<String?> retrievalSettingsJson = const Value.absent(),
                Value<DateTime?> contextClearedAt = const Value.absent(),
                Value<String?> memorySummary = const Value.absent(),
                Value<DateTime?> memorySummaryUpdatedAt = const Value.absent(),
                Value<int?> memorySummaryUpToSequence = const Value.absent(),
                Value<bool> isPinned = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => AgentConversationsCompanion.insert(
                id: id,
                title: title,
                providerId: providerId,
                modelId: modelId,
                agentMode: agentMode,
                retrievalSettingsJson: retrievalSettingsJson,
                contextClearedAt: contextClearedAt,
                memorySummary: memorySummary,
                memorySummaryUpdatedAt: memorySummaryUpdatedAt,
                memorySummaryUpToSequence: memorySummaryUpToSequence,
                isPinned: isPinned,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$AgentConversationsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback:
              ({providerId = false, agentMessagesRefs = false, agentMemoriesRefs = false, ephemeralAttachmentsRefs = false}) {
                return PrefetchHooks(
                  db: db,
                  explicitlyWatchedTables: [
                    if (agentMessagesRefs) db.agentMessages,
                    if (agentMemoriesRefs) db.agentMemories,
                    if (ephemeralAttachmentsRefs) db.ephemeralAttachments,
                  ],
                  addJoins:
                      <
                        T extends TableManagerState<
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic,
                          dynamic
                        >
                      >(state) {
                        if (providerId) {
                          state =
                              state.withJoin(
                                    currentTable: table,
                                    currentColumn: table.providerId,
                                    referencedTable: $$AgentConversationsTableReferences._providerIdTable(db),
                                    referencedColumn: $$AgentConversationsTableReferences._providerIdTable(db).id,
                                  )
                                  as T;
                        }

                        return state;
                      },
                  getPrefetchedDataCallback: (items) async {
                    return [
                      if (agentMessagesRefs)
                        await $_getPrefetchedData<AgentConversationRow, $AgentConversationsTable, AgentMessageRow>(
                          currentTable: table,
                          referencedTable: $$AgentConversationsTableReferences._agentMessagesRefsTable(db),
                          managerFromTypedResult: (p0) => $$AgentConversationsTableReferences(db, table, p0).agentMessagesRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) =>
                              referencedItems.where((e) => e.conversationId == item.id),
                          typedResults: items,
                        ),
                      if (agentMemoriesRefs)
                        await $_getPrefetchedData<AgentConversationRow, $AgentConversationsTable, AgentMemoryRow>(
                          currentTable: table,
                          referencedTable: $$AgentConversationsTableReferences._agentMemoriesRefsTable(db),
                          managerFromTypedResult: (p0) => $$AgentConversationsTableReferences(db, table, p0).agentMemoriesRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) =>
                              referencedItems.where((e) => e.sourceConversationId == item.id),
                          typedResults: items,
                        ),
                      if (ephemeralAttachmentsRefs)
                        await $_getPrefetchedData<AgentConversationRow, $AgentConversationsTable, EphemeralAttachmentRow>(
                          currentTable: table,
                          referencedTable: $$AgentConversationsTableReferences._ephemeralAttachmentsRefsTable(db),
                          managerFromTypedResult: (p0) => $$AgentConversationsTableReferences(db, table, p0).ephemeralAttachmentsRefs,
                          referencedItemsForCurrentItem: (item, referencedItems) =>
                              referencedItems.where((e) => e.conversationId == item.id),
                          typedResults: items,
                        ),
                    ];
                  },
                );
              },
        ),
      );
}

typedef $$AgentConversationsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $AgentConversationsTable,
      AgentConversationRow,
      $$AgentConversationsTableFilterComposer,
      $$AgentConversationsTableOrderingComposer,
      $$AgentConversationsTableAnnotationComposer,
      $$AgentConversationsTableCreateCompanionBuilder,
      $$AgentConversationsTableUpdateCompanionBuilder,
      (AgentConversationRow, $$AgentConversationsTableReferences),
      AgentConversationRow,
      PrefetchHooks Function({bool providerId, bool agentMessagesRefs, bool agentMemoriesRefs, bool ephemeralAttachmentsRefs})
    >;
typedef $$AgentMessagesTableCreateCompanionBuilder =
    AgentMessagesCompanion Function({
      required String id,
      required String conversationId,
      required String role,
      required String content,
      required DateTime createdAt,
      Value<int> sequenceNumber,
      Value<String?> parentMessageId,
      Value<String?> branchLabel,
      Value<String?> tokenUsageMetadata,
      Value<String?> toolActivityJson,
      Value<bool> isError,
      Value<int> rowid,
    });
typedef $$AgentMessagesTableUpdateCompanionBuilder =
    AgentMessagesCompanion Function({
      Value<String> id,
      Value<String> conversationId,
      Value<String> role,
      Value<String> content,
      Value<DateTime> createdAt,
      Value<int> sequenceNumber,
      Value<String?> parentMessageId,
      Value<String?> branchLabel,
      Value<String?> tokenUsageMetadata,
      Value<String?> toolActivityJson,
      Value<bool> isError,
      Value<int> rowid,
    });

final class $$AgentMessagesTableReferences extends BaseReferences<_$FolioDatabase, $AgentMessagesTable, AgentMessageRow> {
  $$AgentMessagesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AgentConversationsTable _conversationIdTable(_$FolioDatabase db) =>
      db.agentConversations.createAlias('agent_messages__conversation_id__agent_conversations__id');

  $$AgentConversationsTableProcessedTableManager get conversationId {
    final $_column = $_itemColumn<String>('conversation_id')!;

    final manager = $$AgentConversationsTableTableManager($_db, $_db.agentConversations).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_conversationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$AgentCitationsTable, List<AgentCitationRow>> _agentCitationsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.agentCitations, aliasName: 'agent_messages__id__agent_citations__message_id');

  $$AgentCitationsTableProcessedTableManager get agentCitationsRefs {
    final manager = $$AgentCitationsTableTableManager(
      $_db,
      $_db.agentCitations,
    ).filter((f) => f.messageId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_agentCitationsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$AgentMessagesTableFilterComposer extends Composer<_$FolioDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sequenceNumber => $composableBuilder(column: $table.sequenceNumber, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get parentMessageId =>
      $composableBuilder(column: $table.parentMessageId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get branchLabel => $composableBuilder(column: $table.branchLabel, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get tokenUsageMetadata =>
      $composableBuilder(column: $table.tokenUsageMetadata, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get toolActivityJson =>
      $composableBuilder(column: $table.toolActivityJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isError => $composableBuilder(column: $table.isError, builder: (column) => ColumnFilters(column));

  $$AgentConversationsTableFilterComposer get conversationId {
    final $$AgentConversationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableFilterComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<bool> agentCitationsRefs(Expression<bool> Function($$AgentCitationsTableFilterComposer f) f) {
    final $$AgentCitationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.messageId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentCitationsTableFilterComposer(
        $db: $db,
        $table: $db.agentCitations,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$AgentMessagesTableOrderingComposer extends Composer<_$FolioDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sequenceNumber =>
      $composableBuilder(column: $table.sequenceNumber, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get parentMessageId =>
      $composableBuilder(column: $table.parentMessageId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get branchLabel => $composableBuilder(column: $table.branchLabel, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get tokenUsageMetadata =>
      $composableBuilder(column: $table.tokenUsageMetadata, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get toolActivityJson =>
      $composableBuilder(column: $table.toolActivityJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isError => $composableBuilder(column: $table.isError, builder: (column) => ColumnOrderings(column));

  $$AgentConversationsTableOrderingComposer get conversationId {
    final $$AgentConversationsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableOrderingComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMessagesTableAnnotationComposer extends Composer<_$FolioDatabase, $AgentMessagesTable> {
  $$AgentMessagesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get role => $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get content => $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<int> get sequenceNumber => $composableBuilder(column: $table.sequenceNumber, builder: (column) => column);

  GeneratedColumn<String> get parentMessageId => $composableBuilder(column: $table.parentMessageId, builder: (column) => column);

  GeneratedColumn<String> get branchLabel => $composableBuilder(column: $table.branchLabel, builder: (column) => column);

  GeneratedColumn<String> get tokenUsageMetadata => $composableBuilder(column: $table.tokenUsageMetadata, builder: (column) => column);

  GeneratedColumn<String> get toolActivityJson => $composableBuilder(column: $table.toolActivityJson, builder: (column) => column);

  GeneratedColumn<bool> get isError => $composableBuilder(column: $table.isError, builder: (column) => column);

  $$AgentConversationsTableAnnotationComposer get conversationId {
    final $$AgentConversationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  Expression<T> agentCitationsRefs<T extends Object>(Expression<T> Function($$AgentCitationsTableAnnotationComposer a) f) {
    final $$AgentCitationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.agentCitations,
      getReferencedColumn: (t) => t.messageId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentCitationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentCitations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$AgentMessagesTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $AgentMessagesTable,
          AgentMessageRow,
          $$AgentMessagesTableFilterComposer,
          $$AgentMessagesTableOrderingComposer,
          $$AgentMessagesTableAnnotationComposer,
          $$AgentMessagesTableCreateCompanionBuilder,
          $$AgentMessagesTableUpdateCompanionBuilder,
          (AgentMessageRow, $$AgentMessagesTableReferences),
          AgentMessageRow,
          PrefetchHooks Function({bool conversationId, bool agentCitationsRefs})
        > {
  $$AgentMessagesTableTableManager(_$FolioDatabase db, $AgentMessagesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentMessagesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentMessagesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentMessagesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> sequenceNumber = const Value.absent(),
                Value<String?> parentMessageId = const Value.absent(),
                Value<String?> branchLabel = const Value.absent(),
                Value<String?> tokenUsageMetadata = const Value.absent(),
                Value<String?> toolActivityJson = const Value.absent(),
                Value<bool> isError = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentMessagesCompanion(
                id: id,
                conversationId: conversationId,
                role: role,
                content: content,
                createdAt: createdAt,
                sequenceNumber: sequenceNumber,
                parentMessageId: parentMessageId,
                branchLabel: branchLabel,
                tokenUsageMetadata: tokenUsageMetadata,
                toolActivityJson: toolActivityJson,
                isError: isError,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String conversationId,
                required String role,
                required String content,
                required DateTime createdAt,
                Value<int> sequenceNumber = const Value.absent(),
                Value<String?> parentMessageId = const Value.absent(),
                Value<String?> branchLabel = const Value.absent(),
                Value<String?> tokenUsageMetadata = const Value.absent(),
                Value<String?> toolActivityJson = const Value.absent(),
                Value<bool> isError = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentMessagesCompanion.insert(
                id: id,
                conversationId: conversationId,
                role: role,
                content: content,
                createdAt: createdAt,
                sequenceNumber: sequenceNumber,
                parentMessageId: parentMessageId,
                branchLabel: branchLabel,
                tokenUsageMetadata: tokenUsageMetadata,
                toolActivityJson: toolActivityJson,
                isError: isError,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$AgentMessagesTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({conversationId = false, agentCitationsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (agentCitationsRefs) db.agentCitations],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (conversationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.conversationId,
                                referencedTable: $$AgentMessagesTableReferences._conversationIdTable(db),
                                referencedColumn: $$AgentMessagesTableReferences._conversationIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (agentCitationsRefs)
                    await $_getPrefetchedData<AgentMessageRow, $AgentMessagesTable, AgentCitationRow>(
                      currentTable: table,
                      referencedTable: $$AgentMessagesTableReferences._agentCitationsRefsTable(db),
                      managerFromTypedResult: (p0) => $$AgentMessagesTableReferences(db, table, p0).agentCitationsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.messageId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$AgentMessagesTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $AgentMessagesTable,
      AgentMessageRow,
      $$AgentMessagesTableFilterComposer,
      $$AgentMessagesTableOrderingComposer,
      $$AgentMessagesTableAnnotationComposer,
      $$AgentMessagesTableCreateCompanionBuilder,
      $$AgentMessagesTableUpdateCompanionBuilder,
      (AgentMessageRow, $$AgentMessagesTableReferences),
      AgentMessageRow,
      PrefetchHooks Function({bool conversationId, bool agentCitationsRefs})
    >;
typedef $$AgentCitationsTableCreateCompanionBuilder =
    AgentCitationsCompanion Function({
      required String id,
      required String messageId,
      required String documentId,
      required String chunkId,
      required int citationOrder,
      Value<int> rowid,
    });
typedef $$AgentCitationsTableUpdateCompanionBuilder =
    AgentCitationsCompanion Function({
      Value<String> id,
      Value<String> messageId,
      Value<String> documentId,
      Value<String> chunkId,
      Value<int> citationOrder,
      Value<int> rowid,
    });

final class $$AgentCitationsTableReferences extends BaseReferences<_$FolioDatabase, $AgentCitationsTable, AgentCitationRow> {
  $$AgentCitationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AgentMessagesTable _messageIdTable(_$FolioDatabase db) =>
      db.agentMessages.createAlias('agent_citations__message_id__agent_messages__id');

  $$AgentMessagesTableProcessedTableManager get messageId {
    final $_column = $_itemColumn<String>('message_id')!;

    final manager = $$AgentMessagesTableTableManager($_db, $_db.agentMessages).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_messageIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('agent_citations__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $DocumentChunksTable _chunkIdTable(_$FolioDatabase db) =>
      db.documentChunks.createAlias('agent_citations__chunk_id__document_chunks__id');

  $$DocumentChunksTableProcessedTableManager get chunkId {
    final $_column = $_itemColumn<String>('chunk_id')!;

    final manager = $$DocumentChunksTableTableManager($_db, $_db.documentChunks).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_chunkIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$AgentCitationsTableFilterComposer extends Composer<_$FolioDatabase, $AgentCitationsTable> {
  $$AgentCitationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get citationOrder => $composableBuilder(column: $table.citationOrder, builder: (column) => ColumnFilters(column));

  $$AgentMessagesTableFilterComposer get messageId {
    final $$AgentMessagesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.messageId,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMessagesTableFilterComposer(
        $db: $db,
        $table: $db.agentMessages,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$DocumentChunksTableFilterComposer get chunkId {
    final $$DocumentChunksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableFilterComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$AgentCitationsTableOrderingComposer extends Composer<_$FolioDatabase, $AgentCitationsTable> {
  $$AgentCitationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get citationOrder => $composableBuilder(column: $table.citationOrder, builder: (column) => ColumnOrderings(column));

  $$AgentMessagesTableOrderingComposer get messageId {
    final $$AgentMessagesTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.messageId,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMessagesTableOrderingComposer(
        $db: $db,
        $table: $db.agentMessages,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableOrderingComposer get chunkId {
    final $$DocumentChunksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableOrderingComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$AgentCitationsTableAnnotationComposer extends Composer<_$FolioDatabase, $AgentCitationsTable> {
  $$AgentCitationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get citationOrder => $composableBuilder(column: $table.citationOrder, builder: (column) => column);

  $$AgentMessagesTableAnnotationComposer get messageId {
    final $$AgentMessagesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.messageId,
      referencedTable: $db.agentMessages,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$AgentMessagesTableAnnotationComposer(
        $db: $db,
        $table: $db.agentMessages,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableAnnotationComposer get chunkId {
    final $$DocumentChunksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentChunksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentChunks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentCitationsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $AgentCitationsTable,
          AgentCitationRow,
          $$AgentCitationsTableFilterComposer,
          $$AgentCitationsTableOrderingComposer,
          $$AgentCitationsTableAnnotationComposer,
          $$AgentCitationsTableCreateCompanionBuilder,
          $$AgentCitationsTableUpdateCompanionBuilder,
          (AgentCitationRow, $$AgentCitationsTableReferences),
          AgentCitationRow,
          PrefetchHooks Function({bool messageId, bool documentId, bool chunkId})
        > {
  $$AgentCitationsTableTableManager(_$FolioDatabase db, $AgentCitationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentCitationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentCitationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentCitationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> messageId = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<String> chunkId = const Value.absent(),
                Value<int> citationOrder = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentCitationsCompanion(
                id: id,
                messageId: messageId,
                documentId: documentId,
                chunkId: chunkId,
                citationOrder: citationOrder,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String messageId,
                required String documentId,
                required String chunkId,
                required int citationOrder,
                Value<int> rowid = const Value.absent(),
              }) => AgentCitationsCompanion.insert(
                id: id,
                messageId: messageId,
                documentId: documentId,
                chunkId: chunkId,
                citationOrder: citationOrder,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$AgentCitationsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({messageId = false, documentId = false, chunkId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (messageId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.messageId,
                                referencedTable: $$AgentCitationsTableReferences._messageIdTable(db),
                                referencedColumn: $$AgentCitationsTableReferences._messageIdTable(db).id,
                              )
                              as T;
                    }
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$AgentCitationsTableReferences._documentIdTable(db),
                                referencedColumn: $$AgentCitationsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }
                    if (chunkId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.chunkId,
                                referencedTable: $$AgentCitationsTableReferences._chunkIdTable(db),
                                referencedColumn: $$AgentCitationsTableReferences._chunkIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$AgentCitationsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $AgentCitationsTable,
      AgentCitationRow,
      $$AgentCitationsTableFilterComposer,
      $$AgentCitationsTableOrderingComposer,
      $$AgentCitationsTableAnnotationComposer,
      $$AgentCitationsTableCreateCompanionBuilder,
      $$AgentCitationsTableUpdateCompanionBuilder,
      (AgentCitationRow, $$AgentCitationsTableReferences),
      AgentCitationRow,
      PrefetchHooks Function({bool messageId, bool documentId, bool chunkId})
    >;
typedef $$ModelDownloadTasksTableCreateCompanionBuilder =
    ModelDownloadTasksCompanion Function({
      required String id,
      required String displayName,
      required String role,
      required String format,
      required String sourceUrl,
      required String destinationPath,
      Value<String?> expectedSha256,
      Value<int> downloadedBytes,
      Value<int> totalBytes,
      Value<String> status,
      Value<String?> errorMessage,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$ModelDownloadTasksTableUpdateCompanionBuilder =
    ModelDownloadTasksCompanion Function({
      Value<String> id,
      Value<String> displayName,
      Value<String> role,
      Value<String> format,
      Value<String> sourceUrl,
      Value<String> destinationPath,
      Value<String?> expectedSha256,
      Value<int> downloadedBytes,
      Value<int> totalBytes,
      Value<String> status,
      Value<String?> errorMessage,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$ModelDownloadTasksTableFilterComposer extends Composer<_$FolioDatabase, $ModelDownloadTasksTable> {
  $$ModelDownloadTasksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get format => $composableBuilder(column: $table.format, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get sourceUrl => $composableBuilder(column: $table.sourceUrl, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get destinationPath =>
      $composableBuilder(column: $table.destinationPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get expectedSha256 => $composableBuilder(column: $table.expectedSha256, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get downloadedBytes => $composableBuilder(column: $table.downloadedBytes, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get totalBytes => $composableBuilder(column: $table.totalBytes, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$ModelDownloadTasksTableOrderingComposer extends Composer<_$FolioDatabase, $ModelDownloadTasksTable> {
  $$ModelDownloadTasksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get role => $composableBuilder(column: $table.role, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get format => $composableBuilder(column: $table.format, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get sourceUrl => $composableBuilder(column: $table.sourceUrl, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get destinationPath =>
      $composableBuilder(column: $table.destinationPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get expectedSha256 =>
      $composableBuilder(column: $table.expectedSha256, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get downloadedBytes =>
      $composableBuilder(column: $table.downloadedBytes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get totalBytes => $composableBuilder(column: $table.totalBytes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status => $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$ModelDownloadTasksTableAnnotationComposer extends Composer<_$FolioDatabase, $ModelDownloadTasksTable> {
  $$ModelDownloadTasksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => column);

  GeneratedColumn<String> get role => $composableBuilder(column: $table.role, builder: (column) => column);

  GeneratedColumn<String> get format => $composableBuilder(column: $table.format, builder: (column) => column);

  GeneratedColumn<String> get sourceUrl => $composableBuilder(column: $table.sourceUrl, builder: (column) => column);

  GeneratedColumn<String> get destinationPath => $composableBuilder(column: $table.destinationPath, builder: (column) => column);

  GeneratedColumn<String> get expectedSha256 => $composableBuilder(column: $table.expectedSha256, builder: (column) => column);

  GeneratedColumn<int> get downloadedBytes => $composableBuilder(column: $table.downloadedBytes, builder: (column) => column);

  GeneratedColumn<int> get totalBytes => $composableBuilder(column: $table.totalBytes, builder: (column) => column);

  GeneratedColumn<String> get status => $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get errorMessage => $composableBuilder(column: $table.errorMessage, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ModelDownloadTasksTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $ModelDownloadTasksTable,
          ModelDownloadTaskRow,
          $$ModelDownloadTasksTableFilterComposer,
          $$ModelDownloadTasksTableOrderingComposer,
          $$ModelDownloadTasksTableAnnotationComposer,
          $$ModelDownloadTasksTableCreateCompanionBuilder,
          $$ModelDownloadTasksTableUpdateCompanionBuilder,
          (ModelDownloadTaskRow, BaseReferences<_$FolioDatabase, $ModelDownloadTasksTable, ModelDownloadTaskRow>),
          ModelDownloadTaskRow,
          PrefetchHooks Function()
        > {
  $$ModelDownloadTasksTableTableManager(_$FolioDatabase db, $ModelDownloadTasksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ModelDownloadTasksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ModelDownloadTasksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ModelDownloadTasksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<String> role = const Value.absent(),
                Value<String> format = const Value.absent(),
                Value<String> sourceUrl = const Value.absent(),
                Value<String> destinationPath = const Value.absent(),
                Value<String?> expectedSha256 = const Value.absent(),
                Value<int> downloadedBytes = const Value.absent(),
                Value<int> totalBytes = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ModelDownloadTasksCompanion(
                id: id,
                displayName: displayName,
                role: role,
                format: format,
                sourceUrl: sourceUrl,
                destinationPath: destinationPath,
                expectedSha256: expectedSha256,
                downloadedBytes: downloadedBytes,
                totalBytes: totalBytes,
                status: status,
                errorMessage: errorMessage,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String displayName,
                required String role,
                required String format,
                required String sourceUrl,
                required String destinationPath,
                Value<String?> expectedSha256 = const Value.absent(),
                Value<int> downloadedBytes = const Value.absent(),
                Value<int> totalBytes = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> errorMessage = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ModelDownloadTasksCompanion.insert(
                id: id,
                displayName: displayName,
                role: role,
                format: format,
                sourceUrl: sourceUrl,
                destinationPath: destinationPath,
                expectedSha256: expectedSha256,
                downloadedBytes: downloadedBytes,
                totalBytes: totalBytes,
                status: status,
                errorMessage: errorMessage,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ModelDownloadTasksTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $ModelDownloadTasksTable,
      ModelDownloadTaskRow,
      $$ModelDownloadTasksTableFilterComposer,
      $$ModelDownloadTasksTableOrderingComposer,
      $$ModelDownloadTasksTableAnnotationComposer,
      $$ModelDownloadTasksTableCreateCompanionBuilder,
      $$ModelDownloadTasksTableUpdateCompanionBuilder,
      (ModelDownloadTaskRow, BaseReferences<_$FolioDatabase, $ModelDownloadTasksTable, ModelDownloadTaskRow>),
      ModelDownloadTaskRow,
      PrefetchHooks Function()
    >;
typedef $$AgentMemoriesTableCreateCompanionBuilder =
    AgentMemoriesCompanion Function({
      required String id,
      Value<String> category,
      Value<String?> title,
      required String content,
      Value<bool> enabled,
      Value<String?> sourceConversationId,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$AgentMemoriesTableUpdateCompanionBuilder =
    AgentMemoriesCompanion Function({
      Value<String> id,
      Value<String> category,
      Value<String?> title,
      Value<String> content,
      Value<bool> enabled,
      Value<String?> sourceConversationId,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$AgentMemoriesTableReferences extends BaseReferences<_$FolioDatabase, $AgentMemoriesTable, AgentMemoryRow> {
  $$AgentMemoriesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AgentConversationsTable _sourceConversationIdTable(_$FolioDatabase db) =>
      db.agentConversations.createAlias('agent_memories__source_conversation_id__agent_conversations__id');

  $$AgentConversationsTableProcessedTableManager? get sourceConversationId {
    final $_column = $_itemColumn<String>('source_conversation_id');
    if ($_column == null) return null;
    final manager = $$AgentConversationsTableTableManager($_db, $_db.agentConversations).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_sourceConversationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$AgentMemoriesTableFilterComposer extends Composer<_$FolioDatabase, $AgentMemoriesTable> {
  $$AgentMemoriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get category => $composableBuilder(column: $table.category, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get content => $composableBuilder(column: $table.content, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  $$AgentConversationsTableFilterComposer get sourceConversationId {
    final $$AgentConversationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceConversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableFilterComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMemoriesTableOrderingComposer extends Composer<_$FolioDatabase, $AgentMemoriesTable> {
  $$AgentMemoriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get category => $composableBuilder(column: $table.category, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get content => $composableBuilder(column: $table.content, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  $$AgentConversationsTableOrderingComposer get sourceConversationId {
    final $$AgentConversationsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceConversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableOrderingComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMemoriesTableAnnotationComposer extends Composer<_$FolioDatabase, $AgentMemoriesTable> {
  $$AgentMemoriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get category => $composableBuilder(column: $table.category, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get content => $composableBuilder(column: $table.content, builder: (column) => column);

  GeneratedColumn<bool> get enabled => $composableBuilder(column: $table.enabled, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$AgentConversationsTableAnnotationComposer get sourceConversationId {
    final $$AgentConversationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.sourceConversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$AgentMemoriesTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $AgentMemoriesTable,
          AgentMemoryRow,
          $$AgentMemoriesTableFilterComposer,
          $$AgentMemoriesTableOrderingComposer,
          $$AgentMemoriesTableAnnotationComposer,
          $$AgentMemoriesTableCreateCompanionBuilder,
          $$AgentMemoriesTableUpdateCompanionBuilder,
          (AgentMemoryRow, $$AgentMemoriesTableReferences),
          AgentMemoryRow,
          PrefetchHooks Function({bool sourceConversationId})
        > {
  $$AgentMemoriesTableTableManager(_$FolioDatabase db, $AgentMemoriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AgentMemoriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AgentMemoriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AgentMemoriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> category = const Value.absent(),
                Value<String?> title = const Value.absent(),
                Value<String> content = const Value.absent(),
                Value<bool> enabled = const Value.absent(),
                Value<String?> sourceConversationId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AgentMemoriesCompanion(
                id: id,
                category: category,
                title: title,
                content: content,
                enabled: enabled,
                sourceConversationId: sourceConversationId,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String> category = const Value.absent(),
                Value<String?> title = const Value.absent(),
                required String content,
                Value<bool> enabled = const Value.absent(),
                Value<String?> sourceConversationId = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => AgentMemoriesCompanion.insert(
                id: id,
                category: category,
                title: title,
                content: content,
                enabled: enabled,
                sourceConversationId: sourceConversationId,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$AgentMemoriesTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({sourceConversationId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (sourceConversationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.sourceConversationId,
                                referencedTable: $$AgentMemoriesTableReferences._sourceConversationIdTable(db),
                                referencedColumn: $$AgentMemoriesTableReferences._sourceConversationIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$AgentMemoriesTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $AgentMemoriesTable,
      AgentMemoryRow,
      $$AgentMemoriesTableFilterComposer,
      $$AgentMemoriesTableOrderingComposer,
      $$AgentMemoriesTableAnnotationComposer,
      $$AgentMemoriesTableCreateCompanionBuilder,
      $$AgentMemoriesTableUpdateCompanionBuilder,
      (AgentMemoryRow, $$AgentMemoriesTableReferences),
      AgentMemoryRow,
      PrefetchHooks Function({bool sourceConversationId})
    >;
typedef $$SavedSearchesTableCreateCompanionBuilder =
    SavedSearchesCompanion Function({
      required String id,
      required String name,
      required String rawQuery,
      Value<String> filterJson,
      Value<String> searchMode,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$SavedSearchesTableUpdateCompanionBuilder =
    SavedSearchesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> rawQuery,
      Value<String> filterJson,
      Value<String> searchMode,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$SavedSearchesTableFilterComposer extends Composer<_$FolioDatabase, $SavedSearchesTable> {
  $$SavedSearchesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get rawQuery => $composableBuilder(column: $table.rawQuery, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get filterJson => $composableBuilder(column: $table.filterJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get searchMode => $composableBuilder(column: $table.searchMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$SavedSearchesTableOrderingComposer extends Composer<_$FolioDatabase, $SavedSearchesTable> {
  $$SavedSearchesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get rawQuery => $composableBuilder(column: $table.rawQuery, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get filterJson => $composableBuilder(column: $table.filterJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get searchMode => $composableBuilder(column: $table.searchMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$SavedSearchesTableAnnotationComposer extends Composer<_$FolioDatabase, $SavedSearchesTable> {
  $$SavedSearchesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get rawQuery => $composableBuilder(column: $table.rawQuery, builder: (column) => column);

  GeneratedColumn<String> get filterJson => $composableBuilder(column: $table.filterJson, builder: (column) => column);

  GeneratedColumn<String> get searchMode => $composableBuilder(column: $table.searchMode, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$SavedSearchesTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $SavedSearchesTable,
          SavedSearchRow,
          $$SavedSearchesTableFilterComposer,
          $$SavedSearchesTableOrderingComposer,
          $$SavedSearchesTableAnnotationComposer,
          $$SavedSearchesTableCreateCompanionBuilder,
          $$SavedSearchesTableUpdateCompanionBuilder,
          (SavedSearchRow, BaseReferences<_$FolioDatabase, $SavedSearchesTable, SavedSearchRow>),
          SavedSearchRow,
          PrefetchHooks Function()
        > {
  $$SavedSearchesTableTableManager(_$FolioDatabase db, $SavedSearchesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SavedSearchesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SavedSearchesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SavedSearchesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> rawQuery = const Value.absent(),
                Value<String> filterJson = const Value.absent(),
                Value<String> searchMode = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SavedSearchesCompanion(
                id: id,
                name: name,
                rawQuery: rawQuery,
                filterJson: filterJson,
                searchMode: searchMode,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String rawQuery,
                Value<String> filterJson = const Value.absent(),
                Value<String> searchMode = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => SavedSearchesCompanion.insert(
                id: id,
                name: name,
                rawQuery: rawQuery,
                filterJson: filterJson,
                searchMode: searchMode,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SavedSearchesTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $SavedSearchesTable,
      SavedSearchRow,
      $$SavedSearchesTableFilterComposer,
      $$SavedSearchesTableOrderingComposer,
      $$SavedSearchesTableAnnotationComposer,
      $$SavedSearchesTableCreateCompanionBuilder,
      $$SavedSearchesTableUpdateCompanionBuilder,
      (SavedSearchRow, BaseReferences<_$FolioDatabase, $SavedSearchesTable, SavedSearchRow>),
      SavedSearchRow,
      PrefetchHooks Function()
    >;
typedef $$TagsTableCreateCompanionBuilder =
    TagsCompanion Function({
      required String id,
      required String name,
      Value<String?> parentId,
      Value<String> colorToken,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$TagsTableUpdateCompanionBuilder =
    TagsCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String?> parentId,
      Value<String> colorToken,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$TagsTableReferences extends BaseReferences<_$FolioDatabase, $TagsTable, TagRow> {
  $$TagsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $TagsTable _parentIdTable(_$FolioDatabase db) => db.tags.createAlias('tags__parent_id__tags__id');

  $$TagsTableProcessedTableManager? get parentId {
    final $_column = $_itemColumn<String>('parent_id');
    if ($_column == null) return null;
    final manager = $$TagsTableTableManager($_db, $_db.tags).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_parentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$DocumentTagsTable, List<DocumentTagRow>> _documentTagsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.documentTags, aliasName: 'tags__id__document_tags__tag_id');

  $$DocumentTagsTableProcessedTableManager get documentTagsRefs {
    final manager = $$DocumentTagsTableTableManager(
      $_db,
      $_db.documentTags,
    ).filter((f) => f.tagId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_documentTagsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$TagsTableFilterComposer extends Composer<_$FolioDatabase, $TagsTable> {
  $$TagsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$TagsTableFilterComposer get parentId {
    final $$TagsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableFilterComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  Expression<bool> documentTagsRefs(Expression<bool> Function($$DocumentTagsTableFilterComposer f) f) {
    final $$DocumentTagsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentTags,
      getReferencedColumn: (t) => t.tagId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentTagsTableFilterComposer(
        $db: $db,
        $table: $db.documentTags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$TagsTableOrderingComposer extends Composer<_$FolioDatabase, $TagsTable> {
  $$TagsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$TagsTableOrderingComposer get parentId {
    final $$TagsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableOrderingComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$TagsTableAnnotationComposer extends Composer<_$FolioDatabase, $TagsTable> {
  $$TagsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$TagsTableAnnotationComposer get parentId {
    final $$TagsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.parentId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableAnnotationComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  Expression<T> documentTagsRefs<T extends Object>(Expression<T> Function($$DocumentTagsTableAnnotationComposer a) f) {
    final $$DocumentTagsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.documentTags,
      getReferencedColumn: (t) => t.tagId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentTagsTableAnnotationComposer(
        $db: $db,
        $table: $db.documentTags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$TagsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $TagsTable,
          TagRow,
          $$TagsTableFilterComposer,
          $$TagsTableOrderingComposer,
          $$TagsTableAnnotationComposer,
          $$TagsTableCreateCompanionBuilder,
          $$TagsTableUpdateCompanionBuilder,
          (TagRow, $$TagsTableReferences),
          TagRow,
          PrefetchHooks Function({bool parentId, bool documentTagsRefs})
        > {
  $$TagsTableTableManager(_$FolioDatabase db, $TagsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$TagsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$TagsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$TagsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String?> parentId = const Value.absent(),
                Value<String> colorToken = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TagsCompanion(id: id, name: name, parentId: parentId, colorToken: colorToken, createdAt: createdAt, rowid: rowid),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<String?> parentId = const Value.absent(),
                Value<String> colorToken = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) =>
                  TagsCompanion.insert(id: id, name: name, parentId: parentId, colorToken: colorToken, createdAt: createdAt, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$TagsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({parentId = false, documentTagsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (documentTagsRefs) db.documentTags],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (parentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.parentId,
                                referencedTable: $$TagsTableReferences._parentIdTable(db),
                                referencedColumn: $$TagsTableReferences._parentIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (documentTagsRefs)
                    await $_getPrefetchedData<TagRow, $TagsTable, DocumentTagRow>(
                      currentTable: table,
                      referencedTable: $$TagsTableReferences._documentTagsRefsTable(db),
                      managerFromTypedResult: (p0) => $$TagsTableReferences(db, table, p0).documentTagsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.tagId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$TagsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $TagsTable,
      TagRow,
      $$TagsTableFilterComposer,
      $$TagsTableOrderingComposer,
      $$TagsTableAnnotationComposer,
      $$TagsTableCreateCompanionBuilder,
      $$TagsTableUpdateCompanionBuilder,
      (TagRow, $$TagsTableReferences),
      TagRow,
      PrefetchHooks Function({bool parentId, bool documentTagsRefs})
    >;
typedef $$DocumentTagsTableCreateCompanionBuilder =
    DocumentTagsCompanion Function({required String documentId, required String tagId, required DateTime createdAt, Value<int> rowid});
typedef $$DocumentTagsTableUpdateCompanionBuilder =
    DocumentTagsCompanion Function({Value<String> documentId, Value<String> tagId, Value<DateTime> createdAt, Value<int> rowid});

final class $$DocumentTagsTableReferences extends BaseReferences<_$FolioDatabase, $DocumentTagsTable, DocumentTagRow> {
  $$DocumentTagsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_tags__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $TagsTable _tagIdTable(_$FolioDatabase db) => db.tags.createAlias('document_tags__tag_id__tags__id');

  $$TagsTableProcessedTableManager get tagId {
    final $_column = $_itemColumn<String>('tag_id')!;

    final manager = $$TagsTableTableManager($_db, $_db.tags).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_tagIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentTagsTableFilterComposer extends Composer<_$FolioDatabase, $DocumentTagsTable> {
  $$DocumentTagsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$TagsTableFilterComposer get tagId {
    final $$TagsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tagId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableFilterComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentTagsTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentTagsTable> {
  $$DocumentTagsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$TagsTableOrderingComposer get tagId {
    final $$TagsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tagId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableOrderingComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentTagsTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentTagsTable> {
  $$DocumentTagsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$TagsTableAnnotationComposer get tagId {
    final $$TagsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.tagId,
      referencedTable: $db.tags,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$TagsTableAnnotationComposer(
        $db: $db,
        $table: $db.tags,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentTagsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentTagsTable,
          DocumentTagRow,
          $$DocumentTagsTableFilterComposer,
          $$DocumentTagsTableOrderingComposer,
          $$DocumentTagsTableAnnotationComposer,
          $$DocumentTagsTableCreateCompanionBuilder,
          $$DocumentTagsTableUpdateCompanionBuilder,
          (DocumentTagRow, $$DocumentTagsTableReferences),
          DocumentTagRow,
          PrefetchHooks Function({bool documentId, bool tagId})
        > {
  $$DocumentTagsTableTableManager(_$FolioDatabase db, $DocumentTagsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentTagsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentTagsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentTagsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> documentId = const Value.absent(),
                Value<String> tagId = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentTagsCompanion(documentId: documentId, tagId: tagId, createdAt: createdAt, rowid: rowid),
          createCompanionCallback:
              ({required String documentId, required String tagId, required DateTime createdAt, Value<int> rowid = const Value.absent()}) =>
                  DocumentTagsCompanion.insert(documentId: documentId, tagId: tagId, createdAt: createdAt, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentTagsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false, tagId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$DocumentTagsTableReferences._documentIdTable(db),
                                referencedColumn: $$DocumentTagsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }
                    if (tagId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.tagId,
                                referencedTable: $$DocumentTagsTableReferences._tagIdTable(db),
                                referencedColumn: $$DocumentTagsTableReferences._tagIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentTagsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentTagsTable,
      DocumentTagRow,
      $$DocumentTagsTableFilterComposer,
      $$DocumentTagsTableOrderingComposer,
      $$DocumentTagsTableAnnotationComposer,
      $$DocumentTagsTableCreateCompanionBuilder,
      $$DocumentTagsTableUpdateCompanionBuilder,
      (DocumentTagRow, $$DocumentTagsTableReferences),
      DocumentTagRow,
      PrefetchHooks Function({bool documentId, bool tagId})
    >;
typedef $$CollectionsTableCreateCompanionBuilder =
    CollectionsCompanion Function({
      required String id,
      required String name,
      Value<String> description,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$CollectionsTableUpdateCompanionBuilder =
    CollectionsCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> description,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$CollectionsTableReferences extends BaseReferences<_$FolioDatabase, $CollectionsTable, CollectionRow> {
  $$CollectionsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$CollectionDocumentsTable, List<CollectionDocumentRow>> _collectionDocumentsRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.collectionDocuments, aliasName: 'collections__id__collection_documents__collection_id');

  $$CollectionDocumentsTableProcessedTableManager get collectionDocumentsRefs {
    final manager = $$CollectionDocumentsTableTableManager(
      $_db,
      $_db.collectionDocuments,
    ).filter((f) => f.collectionId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_collectionDocumentsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$CollectionsTableFilterComposer extends Composer<_$FolioDatabase, $CollectionsTable> {
  $$CollectionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> collectionDocumentsRefs(Expression<bool> Function($$CollectionDocumentsTableFilterComposer f) f) {
    final $$CollectionDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.collectionDocuments,
      getReferencedColumn: (t) => t.collectionId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CollectionDocumentsTableFilterComposer(
            $db: $db,
            $table: $db.collectionDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CollectionsTableOrderingComposer extends Composer<_$FolioDatabase, $CollectionsTable> {
  $$CollectionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$CollectionsTableAnnotationComposer extends Composer<_$FolioDatabase, $CollectionsTable> {
  $$CollectionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(column: $table.description, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> collectionDocumentsRefs<T extends Object>(Expression<T> Function($$CollectionDocumentsTableAnnotationComposer a) f) {
    final $$CollectionDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.collectionDocuments,
      getReferencedColumn: (t) => t.collectionId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$CollectionDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.collectionDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$CollectionsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $CollectionsTable,
          CollectionRow,
          $$CollectionsTableFilterComposer,
          $$CollectionsTableOrderingComposer,
          $$CollectionsTableAnnotationComposer,
          $$CollectionsTableCreateCompanionBuilder,
          $$CollectionsTableUpdateCompanionBuilder,
          (CollectionRow, $$CollectionsTableReferences),
          CollectionRow,
          PrefetchHooks Function({bool collectionDocumentsRefs})
        > {
  $$CollectionsTableTableManager(_$FolioDatabase db, $CollectionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$CollectionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$CollectionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$CollectionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> description = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CollectionsCompanion(
                id: id,
                name: name,
                description: description,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                Value<String> description = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => CollectionsCompanion.insert(
                id: id,
                name: name,
                description: description,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$CollectionsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({collectionDocumentsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (collectionDocumentsRefs) db.collectionDocuments],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (collectionDocumentsRefs)
                    await $_getPrefetchedData<CollectionRow, $CollectionsTable, CollectionDocumentRow>(
                      currentTable: table,
                      referencedTable: $$CollectionsTableReferences._collectionDocumentsRefsTable(db),
                      managerFromTypedResult: (p0) => $$CollectionsTableReferences(db, table, p0).collectionDocumentsRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.collectionId == item.id),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$CollectionsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $CollectionsTable,
      CollectionRow,
      $$CollectionsTableFilterComposer,
      $$CollectionsTableOrderingComposer,
      $$CollectionsTableAnnotationComposer,
      $$CollectionsTableCreateCompanionBuilder,
      $$CollectionsTableUpdateCompanionBuilder,
      (CollectionRow, $$CollectionsTableReferences),
      CollectionRow,
      PrefetchHooks Function({bool collectionDocumentsRefs})
    >;
typedef $$CollectionDocumentsTableCreateCompanionBuilder =
    CollectionDocumentsCompanion Function({
      required String collectionId,
      required String documentId,
      required DateTime addedAt,
      Value<int> rowid,
    });
typedef $$CollectionDocumentsTableUpdateCompanionBuilder =
    CollectionDocumentsCompanion Function({
      Value<String> collectionId,
      Value<String> documentId,
      Value<DateTime> addedAt,
      Value<int> rowid,
    });

final class $$CollectionDocumentsTableReferences extends BaseReferences<_$FolioDatabase, $CollectionDocumentsTable, CollectionDocumentRow> {
  $$CollectionDocumentsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $CollectionsTable _collectionIdTable(_$FolioDatabase db) =>
      db.collections.createAlias('collection_documents__collection_id__collections__id');

  $$CollectionsTableProcessedTableManager get collectionId {
    final $_column = $_itemColumn<String>('collection_id')!;

    final manager = $$CollectionsTableTableManager($_db, $_db.collections).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_collectionIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('collection_documents__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$CollectionDocumentsTableFilterComposer extends Composer<_$FolioDatabase, $CollectionDocumentsTable> {
  $$CollectionDocumentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<DateTime> get addedAt => $composableBuilder(column: $table.addedAt, builder: (column) => ColumnFilters(column));

  $$CollectionsTableFilterComposer get collectionId {
    final $$CollectionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.collectionId,
      referencedTable: $db.collections,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$CollectionsTableFilterComposer(
        $db: $db,
        $table: $db.collections,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$CollectionDocumentsTableOrderingComposer extends Composer<_$FolioDatabase, $CollectionDocumentsTable> {
  $$CollectionDocumentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<DateTime> get addedAt => $composableBuilder(column: $table.addedAt, builder: (column) => ColumnOrderings(column));

  $$CollectionsTableOrderingComposer get collectionId {
    final $$CollectionsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.collectionId,
      referencedTable: $db.collections,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$CollectionsTableOrderingComposer(
        $db: $db,
        $table: $db.collections,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CollectionDocumentsTableAnnotationComposer extends Composer<_$FolioDatabase, $CollectionDocumentsTable> {
  $$CollectionDocumentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<DateTime> get addedAt => $composableBuilder(column: $table.addedAt, builder: (column) => column);

  $$CollectionsTableAnnotationComposer get collectionId {
    final $$CollectionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.collectionId,
      referencedTable: $db.collections,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$CollectionsTableAnnotationComposer(
        $db: $db,
        $table: $db.collections,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$CollectionDocumentsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $CollectionDocumentsTable,
          CollectionDocumentRow,
          $$CollectionDocumentsTableFilterComposer,
          $$CollectionDocumentsTableOrderingComposer,
          $$CollectionDocumentsTableAnnotationComposer,
          $$CollectionDocumentsTableCreateCompanionBuilder,
          $$CollectionDocumentsTableUpdateCompanionBuilder,
          (CollectionDocumentRow, $$CollectionDocumentsTableReferences),
          CollectionDocumentRow,
          PrefetchHooks Function({bool collectionId, bool documentId})
        > {
  $$CollectionDocumentsTableTableManager(_$FolioDatabase db, $CollectionDocumentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$CollectionDocumentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$CollectionDocumentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$CollectionDocumentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> collectionId = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CollectionDocumentsCompanion(collectionId: collectionId, documentId: documentId, addedAt: addedAt, rowid: rowid),
          createCompanionCallback:
              ({
                required String collectionId,
                required String documentId,
                required DateTime addedAt,
                Value<int> rowid = const Value.absent(),
              }) => CollectionDocumentsCompanion.insert(collectionId: collectionId, documentId: documentId, addedAt: addedAt, rowid: rowid),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$CollectionDocumentsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({collectionId = false, documentId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (collectionId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.collectionId,
                                referencedTable: $$CollectionDocumentsTableReferences._collectionIdTable(db),
                                referencedColumn: $$CollectionDocumentsTableReferences._collectionIdTable(db).id,
                              )
                              as T;
                    }
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$CollectionDocumentsTableReferences._documentIdTable(db),
                                referencedColumn: $$CollectionDocumentsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$CollectionDocumentsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $CollectionDocumentsTable,
      CollectionDocumentRow,
      $$CollectionDocumentsTableFilterComposer,
      $$CollectionDocumentsTableOrderingComposer,
      $$CollectionDocumentsTableAnnotationComposer,
      $$CollectionDocumentsTableCreateCompanionBuilder,
      $$CollectionDocumentsTableUpdateCompanionBuilder,
      (CollectionDocumentRow, $$CollectionDocumentsTableReferences),
      CollectionDocumentRow,
      PrefetchHooks Function({bool collectionId, bool documentId})
    >;
typedef $$DocumentBookmarksTableCreateCompanionBuilder =
    DocumentBookmarksCompanion Function({
      required String id,
      required String documentId,
      required String label,
      Value<String> anchorJson,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$DocumentBookmarksTableUpdateCompanionBuilder =
    DocumentBookmarksCompanion Function({
      Value<String> id,
      Value<String> documentId,
      Value<String> label,
      Value<String> anchorJson,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$DocumentBookmarksTableReferences extends BaseReferences<_$FolioDatabase, $DocumentBookmarksTable, DocumentBookmarkRow> {
  $$DocumentBookmarksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_bookmarks__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentBookmarksTableFilterComposer extends Composer<_$FolioDatabase, $DocumentBookmarksTable> {
  $$DocumentBookmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get label => $composableBuilder(column: $table.label, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentBookmarksTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentBookmarksTable> {
  $$DocumentBookmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get label => $composableBuilder(column: $table.label, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentBookmarksTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentBookmarksTable> {
  $$DocumentBookmarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get label => $composableBuilder(column: $table.label, builder: (column) => column);

  GeneratedColumn<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentBookmarksTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentBookmarksTable,
          DocumentBookmarkRow,
          $$DocumentBookmarksTableFilterComposer,
          $$DocumentBookmarksTableOrderingComposer,
          $$DocumentBookmarksTableAnnotationComposer,
          $$DocumentBookmarksTableCreateCompanionBuilder,
          $$DocumentBookmarksTableUpdateCompanionBuilder,
          (DocumentBookmarkRow, $$DocumentBookmarksTableReferences),
          DocumentBookmarkRow,
          PrefetchHooks Function({bool documentId})
        > {
  $$DocumentBookmarksTableTableManager(_$FolioDatabase db, $DocumentBookmarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentBookmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentBookmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentBookmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<String> label = const Value.absent(),
                Value<String> anchorJson = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentBookmarksCompanion(
                id: id,
                documentId: documentId,
                label: label,
                anchorJson: anchorJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String documentId,
                required String label,
                Value<String> anchorJson = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => DocumentBookmarksCompanion.insert(
                id: id,
                documentId: documentId,
                label: label,
                anchorJson: anchorJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentBookmarksTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$DocumentBookmarksTableReferences._documentIdTable(db),
                                referencedColumn: $$DocumentBookmarksTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentBookmarksTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentBookmarksTable,
      DocumentBookmarkRow,
      $$DocumentBookmarksTableFilterComposer,
      $$DocumentBookmarksTableOrderingComposer,
      $$DocumentBookmarksTableAnnotationComposer,
      $$DocumentBookmarksTableCreateCompanionBuilder,
      $$DocumentBookmarksTableUpdateCompanionBuilder,
      (DocumentBookmarkRow, $$DocumentBookmarksTableReferences),
      DocumentBookmarkRow,
      PrefetchHooks Function({bool documentId})
    >;
typedef $$DocumentAnnotationsTableCreateCompanionBuilder =
    DocumentAnnotationsCompanion Function({
      required String id,
      required String documentId,
      Value<String?> chunkId,
      Value<String> kind,
      Value<String> quoteText,
      Value<String> noteMarkdown,
      Value<String> colorToken,
      Value<String> anchorJson,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$DocumentAnnotationsTableUpdateCompanionBuilder =
    DocumentAnnotationsCompanion Function({
      Value<String> id,
      Value<String> documentId,
      Value<String?> chunkId,
      Value<String> kind,
      Value<String> quoteText,
      Value<String> noteMarkdown,
      Value<String> colorToken,
      Value<String> anchorJson,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$DocumentAnnotationsTableReferences extends BaseReferences<_$FolioDatabase, $DocumentAnnotationsTable, DocumentAnnotationRow> {
  $$DocumentAnnotationsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_annotations__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $DocumentChunksTable _chunkIdTable(_$FolioDatabase db) =>
      db.documentChunks.createAlias('document_annotations__chunk_id__document_chunks__id');

  $$DocumentChunksTableProcessedTableManager? get chunkId {
    final $_column = $_itemColumn<String>('chunk_id');
    if ($_column == null) return null;
    final manager = $$DocumentChunksTableTableManager($_db, $_db.documentChunks).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_chunkIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentAnnotationsTableFilterComposer extends Composer<_$FolioDatabase, $DocumentAnnotationsTable> {
  $$DocumentAnnotationsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get quoteText => $composableBuilder(column: $table.quoteText, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get noteMarkdown => $composableBuilder(column: $table.noteMarkdown, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$DocumentChunksTableFilterComposer get chunkId {
    final $$DocumentChunksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableFilterComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentAnnotationsTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentAnnotationsTable> {
  $$DocumentAnnotationsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get quoteText => $composableBuilder(column: $table.quoteText, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get noteMarkdown => $composableBuilder(column: $table.noteMarkdown, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableOrderingComposer get chunkId {
    final $$DocumentChunksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableOrderingComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentAnnotationsTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentAnnotationsTable> {
  $$DocumentAnnotationsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get quoteText => $composableBuilder(column: $table.quoteText, builder: (column) => column);

  GeneratedColumn<String> get noteMarkdown => $composableBuilder(column: $table.noteMarkdown, builder: (column) => column);

  GeneratedColumn<String> get colorToken => $composableBuilder(column: $table.colorToken, builder: (column) => column);

  GeneratedColumn<String> get anchorJson => $composableBuilder(column: $table.anchorJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableAnnotationComposer get chunkId {
    final $$DocumentChunksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentChunksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentChunks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentAnnotationsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentAnnotationsTable,
          DocumentAnnotationRow,
          $$DocumentAnnotationsTableFilterComposer,
          $$DocumentAnnotationsTableOrderingComposer,
          $$DocumentAnnotationsTableAnnotationComposer,
          $$DocumentAnnotationsTableCreateCompanionBuilder,
          $$DocumentAnnotationsTableUpdateCompanionBuilder,
          (DocumentAnnotationRow, $$DocumentAnnotationsTableReferences),
          DocumentAnnotationRow,
          PrefetchHooks Function({bool documentId, bool chunkId})
        > {
  $$DocumentAnnotationsTableTableManager(_$FolioDatabase db, $DocumentAnnotationsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentAnnotationsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentAnnotationsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentAnnotationsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<String?> chunkId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> quoteText = const Value.absent(),
                Value<String> noteMarkdown = const Value.absent(),
                Value<String> colorToken = const Value.absent(),
                Value<String> anchorJson = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentAnnotationsCompanion(
                id: id,
                documentId: documentId,
                chunkId: chunkId,
                kind: kind,
                quoteText: quoteText,
                noteMarkdown: noteMarkdown,
                colorToken: colorToken,
                anchorJson: anchorJson,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String documentId,
                Value<String?> chunkId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> quoteText = const Value.absent(),
                Value<String> noteMarkdown = const Value.absent(),
                Value<String> colorToken = const Value.absent(),
                Value<String> anchorJson = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => DocumentAnnotationsCompanion.insert(
                id: id,
                documentId: documentId,
                chunkId: chunkId,
                kind: kind,
                quoteText: quoteText,
                noteMarkdown: noteMarkdown,
                colorToken: colorToken,
                anchorJson: anchorJson,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$DocumentAnnotationsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false, chunkId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$DocumentAnnotationsTableReferences._documentIdTable(db),
                                referencedColumn: $$DocumentAnnotationsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }
                    if (chunkId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.chunkId,
                                referencedTable: $$DocumentAnnotationsTableReferences._chunkIdTable(db),
                                referencedColumn: $$DocumentAnnotationsTableReferences._chunkIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentAnnotationsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentAnnotationsTable,
      DocumentAnnotationRow,
      $$DocumentAnnotationsTableFilterComposer,
      $$DocumentAnnotationsTableOrderingComposer,
      $$DocumentAnnotationsTableAnnotationComposer,
      $$DocumentAnnotationsTableCreateCompanionBuilder,
      $$DocumentAnnotationsTableUpdateCompanionBuilder,
      (DocumentAnnotationRow, $$DocumentAnnotationsTableReferences),
      DocumentAnnotationRow,
      PrefetchHooks Function({bool documentId, bool chunkId})
    >;
typedef $$EphemeralAttachmentsTableCreateCompanionBuilder =
    EphemeralAttachmentsCompanion Function({
      required String id,
      required String conversationId,
      required String fileName,
      required String mimeType,
      required String scratchPath,
      Value<int> fileSizeBytes,
      Value<int> chunkCount,
      Value<bool> isImage,
      Value<int?> imageWidth,
      Value<int?> imageHeight,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$EphemeralAttachmentsTableUpdateCompanionBuilder =
    EphemeralAttachmentsCompanion Function({
      Value<String> id,
      Value<String> conversationId,
      Value<String> fileName,
      Value<String> mimeType,
      Value<String> scratchPath,
      Value<int> fileSizeBytes,
      Value<int> chunkCount,
      Value<bool> isImage,
      Value<int?> imageWidth,
      Value<int?> imageHeight,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$EphemeralAttachmentsTableReferences
    extends BaseReferences<_$FolioDatabase, $EphemeralAttachmentsTable, EphemeralAttachmentRow> {
  $$EphemeralAttachmentsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $AgentConversationsTable _conversationIdTable(_$FolioDatabase db) =>
      db.agentConversations.createAlias('ephemeral_attachments__conversation_id__agent_conversations__id');

  $$AgentConversationsTableProcessedTableManager get conversationId {
    final $_column = $_itemColumn<String>('conversation_id')!;

    final manager = $$AgentConversationsTableTableManager($_db, $_db.agentConversations).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_conversationIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$EphemeralAttachmentsTableFilterComposer extends Composer<_$FolioDatabase, $EphemeralAttachmentsTable> {
  $$EphemeralAttachmentsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get scratchPath => $composableBuilder(column: $table.scratchPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get fileSizeBytes => $composableBuilder(column: $table.fileSizeBytes, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get chunkCount => $composableBuilder(column: $table.chunkCount, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isImage => $composableBuilder(column: $table.isImage, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get imageWidth => $composableBuilder(column: $table.imageWidth, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get imageHeight => $composableBuilder(column: $table.imageHeight, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$AgentConversationsTableFilterComposer get conversationId {
    final $$AgentConversationsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableFilterComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$EphemeralAttachmentsTableOrderingComposer extends Composer<_$FolioDatabase, $EphemeralAttachmentsTable> {
  $$EphemeralAttachmentsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get scratchPath => $composableBuilder(column: $table.scratchPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get fileSizeBytes => $composableBuilder(column: $table.fileSizeBytes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get chunkCount => $composableBuilder(column: $table.chunkCount, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isImage => $composableBuilder(column: $table.isImage, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get imageWidth => $composableBuilder(column: $table.imageWidth, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get imageHeight => $composableBuilder(column: $table.imageHeight, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$AgentConversationsTableOrderingComposer get conversationId {
    final $$AgentConversationsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableOrderingComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$EphemeralAttachmentsTableAnnotationComposer extends Composer<_$FolioDatabase, $EphemeralAttachmentsTable> {
  $$EphemeralAttachmentsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get fileName => $composableBuilder(column: $table.fileName, builder: (column) => column);

  GeneratedColumn<String> get mimeType => $composableBuilder(column: $table.mimeType, builder: (column) => column);

  GeneratedColumn<String> get scratchPath => $composableBuilder(column: $table.scratchPath, builder: (column) => column);

  GeneratedColumn<int> get fileSizeBytes => $composableBuilder(column: $table.fileSizeBytes, builder: (column) => column);

  GeneratedColumn<int> get chunkCount => $composableBuilder(column: $table.chunkCount, builder: (column) => column);

  GeneratedColumn<bool> get isImage => $composableBuilder(column: $table.isImage, builder: (column) => column);

  GeneratedColumn<int> get imageWidth => $composableBuilder(column: $table.imageWidth, builder: (column) => column);

  GeneratedColumn<int> get imageHeight => $composableBuilder(column: $table.imageHeight, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$AgentConversationsTableAnnotationComposer get conversationId {
    final $$AgentConversationsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.conversationId,
      referencedTable: $db.agentConversations,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$AgentConversationsTableAnnotationComposer(
            $db: $db,
            $table: $db.agentConversations,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$EphemeralAttachmentsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $EphemeralAttachmentsTable,
          EphemeralAttachmentRow,
          $$EphemeralAttachmentsTableFilterComposer,
          $$EphemeralAttachmentsTableOrderingComposer,
          $$EphemeralAttachmentsTableAnnotationComposer,
          $$EphemeralAttachmentsTableCreateCompanionBuilder,
          $$EphemeralAttachmentsTableUpdateCompanionBuilder,
          (EphemeralAttachmentRow, $$EphemeralAttachmentsTableReferences),
          EphemeralAttachmentRow,
          PrefetchHooks Function({bool conversationId})
        > {
  $$EphemeralAttachmentsTableTableManager(_$FolioDatabase db, $EphemeralAttachmentsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$EphemeralAttachmentsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$EphemeralAttachmentsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$EphemeralAttachmentsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> conversationId = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<String> mimeType = const Value.absent(),
                Value<String> scratchPath = const Value.absent(),
                Value<int> fileSizeBytes = const Value.absent(),
                Value<int> chunkCount = const Value.absent(),
                Value<bool> isImage = const Value.absent(),
                Value<int?> imageWidth = const Value.absent(),
                Value<int?> imageHeight = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EphemeralAttachmentsCompanion(
                id: id,
                conversationId: conversationId,
                fileName: fileName,
                mimeType: mimeType,
                scratchPath: scratchPath,
                fileSizeBytes: fileSizeBytes,
                chunkCount: chunkCount,
                isImage: isImage,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String conversationId,
                required String fileName,
                required String mimeType,
                required String scratchPath,
                Value<int> fileSizeBytes = const Value.absent(),
                Value<int> chunkCount = const Value.absent(),
                Value<bool> isImage = const Value.absent(),
                Value<int?> imageWidth = const Value.absent(),
                Value<int?> imageHeight = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => EphemeralAttachmentsCompanion.insert(
                id: id,
                conversationId: conversationId,
                fileName: fileName,
                mimeType: mimeType,
                scratchPath: scratchPath,
                fileSizeBytes: fileSizeBytes,
                chunkCount: chunkCount,
                isImage: isImage,
                imageWidth: imageWidth,
                imageHeight: imageHeight,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$EphemeralAttachmentsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({conversationId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (conversationId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.conversationId,
                                referencedTable: $$EphemeralAttachmentsTableReferences._conversationIdTable(db),
                                referencedColumn: $$EphemeralAttachmentsTableReferences._conversationIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$EphemeralAttachmentsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $EphemeralAttachmentsTable,
      EphemeralAttachmentRow,
      $$EphemeralAttachmentsTableFilterComposer,
      $$EphemeralAttachmentsTableOrderingComposer,
      $$EphemeralAttachmentsTableAnnotationComposer,
      $$EphemeralAttachmentsTableCreateCompanionBuilder,
      $$EphemeralAttachmentsTableUpdateCompanionBuilder,
      (EphemeralAttachmentRow, $$EphemeralAttachmentsTableReferences),
      EphemeralAttachmentRow,
      PrefetchHooks Function({bool conversationId})
    >;
typedef $$CustomWorkflowsTableCreateCompanionBuilder =
    CustomWorkflowsCompanion Function({
      required String id,
      required String title,
      Value<String> description,
      Value<String> iconName,
      required String promptTemplate,
      Value<String> agentMode,
      Value<String> scopeJson,
      Value<String> outputFormat,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$CustomWorkflowsTableUpdateCompanionBuilder =
    CustomWorkflowsCompanion Function({
      Value<String> id,
      Value<String> title,
      Value<String> description,
      Value<String> iconName,
      Value<String> promptTemplate,
      Value<String> agentMode,
      Value<String> scopeJson,
      Value<String> outputFormat,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$CustomWorkflowsTableFilterComposer extends Composer<_$FolioDatabase, $CustomWorkflowsTable> {
  $$CustomWorkflowsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get description => $composableBuilder(column: $table.description, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get iconName => $composableBuilder(column: $table.iconName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get promptTemplate => $composableBuilder(column: $table.promptTemplate, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get scopeJson => $composableBuilder(column: $table.scopeJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get outputFormat => $composableBuilder(column: $table.outputFormat, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$CustomWorkflowsTableOrderingComposer extends Composer<_$FolioDatabase, $CustomWorkflowsTable> {
  $$CustomWorkflowsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title => $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get description => $composableBuilder(column: $table.description, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get iconName => $composableBuilder(column: $table.iconName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get promptTemplate =>
      $composableBuilder(column: $table.promptTemplate, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get scopeJson => $composableBuilder(column: $table.scopeJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get outputFormat => $composableBuilder(column: $table.outputFormat, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$CustomWorkflowsTableAnnotationComposer extends Composer<_$FolioDatabase, $CustomWorkflowsTable> {
  $$CustomWorkflowsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get description => $composableBuilder(column: $table.description, builder: (column) => column);

  GeneratedColumn<String> get iconName => $composableBuilder(column: $table.iconName, builder: (column) => column);

  GeneratedColumn<String> get promptTemplate => $composableBuilder(column: $table.promptTemplate, builder: (column) => column);

  GeneratedColumn<String> get agentMode => $composableBuilder(column: $table.agentMode, builder: (column) => column);

  GeneratedColumn<String> get scopeJson => $composableBuilder(column: $table.scopeJson, builder: (column) => column);

  GeneratedColumn<String> get outputFormat => $composableBuilder(column: $table.outputFormat, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$CustomWorkflowsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $CustomWorkflowsTable,
          CustomWorkflowRow,
          $$CustomWorkflowsTableFilterComposer,
          $$CustomWorkflowsTableOrderingComposer,
          $$CustomWorkflowsTableAnnotationComposer,
          $$CustomWorkflowsTableCreateCompanionBuilder,
          $$CustomWorkflowsTableUpdateCompanionBuilder,
          (CustomWorkflowRow, BaseReferences<_$FolioDatabase, $CustomWorkflowsTable, CustomWorkflowRow>),
          CustomWorkflowRow,
          PrefetchHooks Function()
        > {
  $$CustomWorkflowsTableTableManager(_$FolioDatabase db, $CustomWorkflowsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$CustomWorkflowsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$CustomWorkflowsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$CustomWorkflowsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> description = const Value.absent(),
                Value<String> iconName = const Value.absent(),
                Value<String> promptTemplate = const Value.absent(),
                Value<String> agentMode = const Value.absent(),
                Value<String> scopeJson = const Value.absent(),
                Value<String> outputFormat = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => CustomWorkflowsCompanion(
                id: id,
                title: title,
                description: description,
                iconName: iconName,
                promptTemplate: promptTemplate,
                agentMode: agentMode,
                scopeJson: scopeJson,
                outputFormat: outputFormat,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String> description = const Value.absent(),
                Value<String> iconName = const Value.absent(),
                required String promptTemplate,
                Value<String> agentMode = const Value.absent(),
                Value<String> scopeJson = const Value.absent(),
                Value<String> outputFormat = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => CustomWorkflowsCompanion.insert(
                id: id,
                title: title,
                description: description,
                iconName: iconName,
                promptTemplate: promptTemplate,
                agentMode: agentMode,
                scopeJson: scopeJson,
                outputFormat: outputFormat,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), BaseReferences(db, table, e))).toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$CustomWorkflowsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $CustomWorkflowsTable,
      CustomWorkflowRow,
      $$CustomWorkflowsTableFilterComposer,
      $$CustomWorkflowsTableOrderingComposer,
      $$CustomWorkflowsTableAnnotationComposer,
      $$CustomWorkflowsTableCreateCompanionBuilder,
      $$CustomWorkflowsTableUpdateCompanionBuilder,
      (CustomWorkflowRow, BaseReferences<_$FolioDatabase, $CustomWorkflowsTable, CustomWorkflowRow>),
      CustomWorkflowRow,
      PrefetchHooks Function()
    >;
typedef $$StudyFlashcardsTableCreateCompanionBuilder =
    StudyFlashcardsCompanion Function({
      required String id,
      required String documentId,
      Value<String?> chunkId,
      required String front,
      required String back,
      Value<String?> hint,
      required DateTime dueAt,
      Value<double> easeFactor,
      Value<int> intervalDays,
      Value<int> repetitions,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$StudyFlashcardsTableUpdateCompanionBuilder =
    StudyFlashcardsCompanion Function({
      Value<String> id,
      Value<String> documentId,
      Value<String?> chunkId,
      Value<String> front,
      Value<String> back,
      Value<String?> hint,
      Value<DateTime> dueAt,
      Value<double> easeFactor,
      Value<int> intervalDays,
      Value<int> repetitions,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$StudyFlashcardsTableReferences extends BaseReferences<_$FolioDatabase, $StudyFlashcardsTable, StudyFlashcardRow> {
  $$StudyFlashcardsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('study_flashcards__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $DocumentChunksTable _chunkIdTable(_$FolioDatabase db) =>
      db.documentChunks.createAlias('study_flashcards__chunk_id__document_chunks__id');

  $$DocumentChunksTableProcessedTableManager? get chunkId {
    final $_column = $_itemColumn<String>('chunk_id');
    if ($_column == null) return null;
    final manager = $$DocumentChunksTableTableManager($_db, $_db.documentChunks).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_chunkIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$StudyFlashcardsTableFilterComposer extends Composer<_$FolioDatabase, $StudyFlashcardsTable> {
  $$StudyFlashcardsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get front => $composableBuilder(column: $table.front, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get back => $composableBuilder(column: $table.back, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get hint => $composableBuilder(column: $table.hint, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get dueAt => $composableBuilder(column: $table.dueAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get easeFactor => $composableBuilder(column: $table.easeFactor, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get intervalDays => $composableBuilder(column: $table.intervalDays, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get repetitions => $composableBuilder(column: $table.repetitions, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }

  $$DocumentChunksTableFilterComposer get chunkId {
    final $$DocumentChunksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableFilterComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$StudyFlashcardsTableOrderingComposer extends Composer<_$FolioDatabase, $StudyFlashcardsTable> {
  $$StudyFlashcardsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get front => $composableBuilder(column: $table.front, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get back => $composableBuilder(column: $table.back, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get hint => $composableBuilder(column: $table.hint, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get dueAt => $composableBuilder(column: $table.dueAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get easeFactor => $composableBuilder(column: $table.easeFactor, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get intervalDays => $composableBuilder(column: $table.intervalDays, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get repetitions => $composableBuilder(column: $table.repetitions, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableOrderingComposer get chunkId {
    final $$DocumentChunksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$DocumentChunksTableOrderingComposer(
        $db: $db,
        $table: $db.documentChunks,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$StudyFlashcardsTableAnnotationComposer extends Composer<_$FolioDatabase, $StudyFlashcardsTable> {
  $$StudyFlashcardsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get front => $composableBuilder(column: $table.front, builder: (column) => column);

  GeneratedColumn<String> get back => $composableBuilder(column: $table.back, builder: (column) => column);

  GeneratedColumn<String> get hint => $composableBuilder(column: $table.hint, builder: (column) => column);

  GeneratedColumn<DateTime> get dueAt => $composableBuilder(column: $table.dueAt, builder: (column) => column);

  GeneratedColumn<double> get easeFactor => $composableBuilder(column: $table.easeFactor, builder: (column) => column);

  GeneratedColumn<int> get intervalDays => $composableBuilder(column: $table.intervalDays, builder: (column) => column);

  GeneratedColumn<int> get repetitions => $composableBuilder(column: $table.repetitions, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$DocumentChunksTableAnnotationComposer get chunkId {
    final $$DocumentChunksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.chunkId,
      referencedTable: $db.documentChunks,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$DocumentChunksTableAnnotationComposer(
            $db: $db,
            $table: $db.documentChunks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$StudyFlashcardsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $StudyFlashcardsTable,
          StudyFlashcardRow,
          $$StudyFlashcardsTableFilterComposer,
          $$StudyFlashcardsTableOrderingComposer,
          $$StudyFlashcardsTableAnnotationComposer,
          $$StudyFlashcardsTableCreateCompanionBuilder,
          $$StudyFlashcardsTableUpdateCompanionBuilder,
          (StudyFlashcardRow, $$StudyFlashcardsTableReferences),
          StudyFlashcardRow,
          PrefetchHooks Function({bool documentId, bool chunkId})
        > {
  $$StudyFlashcardsTableTableManager(_$FolioDatabase db, $StudyFlashcardsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$StudyFlashcardsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$StudyFlashcardsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$StudyFlashcardsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<String?> chunkId = const Value.absent(),
                Value<String> front = const Value.absent(),
                Value<String> back = const Value.absent(),
                Value<String?> hint = const Value.absent(),
                Value<DateTime> dueAt = const Value.absent(),
                Value<double> easeFactor = const Value.absent(),
                Value<int> intervalDays = const Value.absent(),
                Value<int> repetitions = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StudyFlashcardsCompanion(
                id: id,
                documentId: documentId,
                chunkId: chunkId,
                front: front,
                back: back,
                hint: hint,
                dueAt: dueAt,
                easeFactor: easeFactor,
                intervalDays: intervalDays,
                repetitions: repetitions,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String documentId,
                Value<String?> chunkId = const Value.absent(),
                required String front,
                required String back,
                Value<String?> hint = const Value.absent(),
                required DateTime dueAt,
                Value<double> easeFactor = const Value.absent(),
                Value<int> intervalDays = const Value.absent(),
                Value<int> repetitions = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => StudyFlashcardsCompanion.insert(
                id: id,
                documentId: documentId,
                chunkId: chunkId,
                front: front,
                back: back,
                hint: hint,
                dueAt: dueAt,
                easeFactor: easeFactor,
                intervalDays: intervalDays,
                repetitions: repetitions,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$StudyFlashcardsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false, chunkId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$StudyFlashcardsTableReferences._documentIdTable(db),
                                referencedColumn: $$StudyFlashcardsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }
                    if (chunkId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.chunkId,
                                referencedTable: $$StudyFlashcardsTableReferences._chunkIdTable(db),
                                referencedColumn: $$StudyFlashcardsTableReferences._chunkIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$StudyFlashcardsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $StudyFlashcardsTable,
      StudyFlashcardRow,
      $$StudyFlashcardsTableFilterComposer,
      $$StudyFlashcardsTableOrderingComposer,
      $$StudyFlashcardsTableAnnotationComposer,
      $$StudyFlashcardsTableCreateCompanionBuilder,
      $$StudyFlashcardsTableUpdateCompanionBuilder,
      (StudyFlashcardRow, $$StudyFlashcardsTableReferences),
      StudyFlashcardRow,
      PrefetchHooks Function({bool documentId, bool chunkId})
    >;
typedef $$DocumentRevisionSnapshotsTableCreateCompanionBuilder =
    DocumentRevisionSnapshotsCompanion Function({
      required String id,
      required String documentId,
      required String contentHash,
      required Uint8List compressedText,
      required DateTime capturedAt,
      Value<int> rowid,
    });
typedef $$DocumentRevisionSnapshotsTableUpdateCompanionBuilder =
    DocumentRevisionSnapshotsCompanion Function({
      Value<String> id,
      Value<String> documentId,
      Value<String> contentHash,
      Value<Uint8List> compressedText,
      Value<DateTime> capturedAt,
      Value<int> rowid,
    });

final class $$DocumentRevisionSnapshotsTableReferences
    extends BaseReferences<_$FolioDatabase, $DocumentRevisionSnapshotsTable, DocumentRevisionSnapshotRow> {
  $$DocumentRevisionSnapshotsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $IndexedDocumentsTable _documentIdTable(_$FolioDatabase db) =>
      db.indexedDocuments.createAlias('document_revision_snapshots__document_id__indexed_documents__id');

  $$IndexedDocumentsTableProcessedTableManager get documentId {
    final $_column = $_itemColumn<String>('document_id')!;

    final manager = $$IndexedDocumentsTableTableManager($_db, $_db.indexedDocuments).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_documentIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$DocumentRevisionSnapshotsTableFilterComposer extends Composer<_$FolioDatabase, $DocumentRevisionSnapshotsTable> {
  $$DocumentRevisionSnapshotsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => ColumnFilters(column));

  ColumnFilters<Uint8List> get compressedText =>
      $composableBuilder(column: $table.compressedText, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get capturedAt => $composableBuilder(column: $table.capturedAt, builder: (column) => ColumnFilters(column));

  $$IndexedDocumentsTableFilterComposer get documentId {
    final $$IndexedDocumentsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$IndexedDocumentsTableFilterComposer(
        $db: $db,
        $table: $db.indexedDocuments,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$DocumentRevisionSnapshotsTableOrderingComposer extends Composer<_$FolioDatabase, $DocumentRevisionSnapshotsTable> {
  $$DocumentRevisionSnapshotsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<Uint8List> get compressedText =>
      $composableBuilder(column: $table.compressedText, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get capturedAt => $composableBuilder(column: $table.capturedAt, builder: (column) => ColumnOrderings(column));

  $$IndexedDocumentsTableOrderingComposer get documentId {
    final $$IndexedDocumentsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableOrderingComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentRevisionSnapshotsTableAnnotationComposer extends Composer<_$FolioDatabase, $DocumentRevisionSnapshotsTable> {
  $$DocumentRevisionSnapshotsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get contentHash => $composableBuilder(column: $table.contentHash, builder: (column) => column);

  GeneratedColumn<Uint8List> get compressedText => $composableBuilder(column: $table.compressedText, builder: (column) => column);

  GeneratedColumn<DateTime> get capturedAt => $composableBuilder(column: $table.capturedAt, builder: (column) => column);

  $$IndexedDocumentsTableAnnotationComposer get documentId {
    final $$IndexedDocumentsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.documentId,
      referencedTable: $db.indexedDocuments,
      getReferencedColumn: (t) => t.id,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
          $$IndexedDocumentsTableAnnotationComposer(
            $db: $db,
            $table: $db.indexedDocuments,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$DocumentRevisionSnapshotsTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $DocumentRevisionSnapshotsTable,
          DocumentRevisionSnapshotRow,
          $$DocumentRevisionSnapshotsTableFilterComposer,
          $$DocumentRevisionSnapshotsTableOrderingComposer,
          $$DocumentRevisionSnapshotsTableAnnotationComposer,
          $$DocumentRevisionSnapshotsTableCreateCompanionBuilder,
          $$DocumentRevisionSnapshotsTableUpdateCompanionBuilder,
          (DocumentRevisionSnapshotRow, $$DocumentRevisionSnapshotsTableReferences),
          DocumentRevisionSnapshotRow,
          PrefetchHooks Function({bool documentId})
        > {
  $$DocumentRevisionSnapshotsTableTableManager(_$FolioDatabase db, $DocumentRevisionSnapshotsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$DocumentRevisionSnapshotsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$DocumentRevisionSnapshotsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$DocumentRevisionSnapshotsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> documentId = const Value.absent(),
                Value<String> contentHash = const Value.absent(),
                Value<Uint8List> compressedText = const Value.absent(),
                Value<DateTime> capturedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DocumentRevisionSnapshotsCompanion(
                id: id,
                documentId: documentId,
                contentHash: contentHash,
                compressedText: compressedText,
                capturedAt: capturedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String documentId,
                required String contentHash,
                required Uint8List compressedText,
                required DateTime capturedAt,
                Value<int> rowid = const Value.absent(),
              }) => DocumentRevisionSnapshotsCompanion.insert(
                id: id,
                documentId: documentId,
                contentHash: contentHash,
                compressedText: compressedText,
                capturedAt: capturedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) =>
              p0.map((e) => (e.readTable(table), $$DocumentRevisionSnapshotsTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({documentId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (documentId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.documentId,
                                referencedTable: $$DocumentRevisionSnapshotsTableReferences._documentIdTable(db),
                                referencedColumn: $$DocumentRevisionSnapshotsTableReferences._documentIdTable(db).id,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$DocumentRevisionSnapshotsTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $DocumentRevisionSnapshotsTable,
      DocumentRevisionSnapshotRow,
      $$DocumentRevisionSnapshotsTableFilterComposer,
      $$DocumentRevisionSnapshotsTableOrderingComposer,
      $$DocumentRevisionSnapshotsTableAnnotationComposer,
      $$DocumentRevisionSnapshotsTableCreateCompanionBuilder,
      $$DocumentRevisionSnapshotsTableUpdateCompanionBuilder,
      (DocumentRevisionSnapshotRow, $$DocumentRevisionSnapshotsTableReferences),
      DocumentRevisionSnapshotRow,
      PrefetchHooks Function({bool documentId})
    >;
typedef $$SyncPeersTableCreateCompanionBuilder =
    SyncPeersCompanion Function({
      required String peerId,
      required String displayName,
      required String publicKeyHex,
      Value<DateTime?> lastSyncedAt,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$SyncPeersTableUpdateCompanionBuilder =
    SyncPeersCompanion Function({
      Value<String> peerId,
      Value<String> displayName,
      Value<String> publicKeyHex,
      Value<DateTime?> lastSyncedAt,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$SyncPeersTableReferences extends BaseReferences<_$FolioDatabase, $SyncPeersTable, SyncPeerRow> {
  $$SyncPeersTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$SyncCrdtOplogTable, List<SyncCrdtOpRow>> _syncCrdtOplogRefsTable(_$FolioDatabase db) =>
      MultiTypedResultKey.fromTable(db.syncCrdtOplog, aliasName: 'sync_peers__peer_id__sync_crdt_oplog__peer_id');

  $$SyncCrdtOplogTableProcessedTableManager get syncCrdtOplogRefs {
    final manager = $$SyncCrdtOplogTableTableManager(
      $_db,
      $_db.syncCrdtOplog,
    ).filter((f) => f.peerId.peerId.sqlEquals($_itemColumn<String>('peer_id')!));

    final cache = $_typedResult.readTableOrNull(_syncCrdtOplogRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$SyncPeersTableFilterComposer extends Composer<_$FolioDatabase, $SyncPeersTable> {
  $$SyncPeersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get peerId => $composableBuilder(column: $table.peerId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get publicKeyHex => $composableBuilder(column: $table.publicKeyHex, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get lastSyncedAt => $composableBuilder(column: $table.lastSyncedAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  Expression<bool> syncCrdtOplogRefs(Expression<bool> Function($$SyncCrdtOplogTableFilterComposer f) f) {
    final $$SyncCrdtOplogTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.peerId,
      referencedTable: $db.syncCrdtOplog,
      getReferencedColumn: (t) => t.peerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$SyncCrdtOplogTableFilterComposer(
        $db: $db,
        $table: $db.syncCrdtOplog,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$SyncPeersTableOrderingComposer extends Composer<_$FolioDatabase, $SyncPeersTable> {
  $$SyncPeersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get peerId => $composableBuilder(column: $table.peerId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get publicKeyHex => $composableBuilder(column: $table.publicKeyHex, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get lastSyncedAt =>
      $composableBuilder(column: $table.lastSyncedAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$SyncPeersTableAnnotationComposer extends Composer<_$FolioDatabase, $SyncPeersTable> {
  $$SyncPeersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get peerId => $composableBuilder(column: $table.peerId, builder: (column) => column);

  GeneratedColumn<String> get displayName => $composableBuilder(column: $table.displayName, builder: (column) => column);

  GeneratedColumn<String> get publicKeyHex => $composableBuilder(column: $table.publicKeyHex, builder: (column) => column);

  GeneratedColumn<DateTime> get lastSyncedAt => $composableBuilder(column: $table.lastSyncedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  Expression<T> syncCrdtOplogRefs<T extends Object>(Expression<T> Function($$SyncCrdtOplogTableAnnotationComposer a) f) {
    final $$SyncCrdtOplogTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.peerId,
      referencedTable: $db.syncCrdtOplog,
      getReferencedColumn: (t) => t.peerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$SyncCrdtOplogTableAnnotationComposer(
        $db: $db,
        $table: $db.syncCrdtOplog,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return f(composer);
  }
}

class $$SyncPeersTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $SyncPeersTable,
          SyncPeerRow,
          $$SyncPeersTableFilterComposer,
          $$SyncPeersTableOrderingComposer,
          $$SyncPeersTableAnnotationComposer,
          $$SyncPeersTableCreateCompanionBuilder,
          $$SyncPeersTableUpdateCompanionBuilder,
          (SyncPeerRow, $$SyncPeersTableReferences),
          SyncPeerRow,
          PrefetchHooks Function({bool syncCrdtOplogRefs})
        > {
  $$SyncPeersTableTableManager(_$FolioDatabase db, $SyncPeersTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SyncPeersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SyncPeersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SyncPeersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> peerId = const Value.absent(),
                Value<String> displayName = const Value.absent(),
                Value<String> publicKeyHex = const Value.absent(),
                Value<DateTime?> lastSyncedAt = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncPeersCompanion(
                peerId: peerId,
                displayName: displayName,
                publicKeyHex: publicKeyHex,
                lastSyncedAt: lastSyncedAt,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String peerId,
                required String displayName,
                required String publicKeyHex,
                Value<DateTime?> lastSyncedAt = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => SyncPeersCompanion.insert(
                peerId: peerId,
                displayName: displayName,
                publicKeyHex: publicKeyHex,
                lastSyncedAt: lastSyncedAt,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$SyncPeersTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({syncCrdtOplogRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (syncCrdtOplogRefs) db.syncCrdtOplog],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (syncCrdtOplogRefs)
                    await $_getPrefetchedData<SyncPeerRow, $SyncPeersTable, SyncCrdtOpRow>(
                      currentTable: table,
                      referencedTable: $$SyncPeersTableReferences._syncCrdtOplogRefsTable(db),
                      managerFromTypedResult: (p0) => $$SyncPeersTableReferences(db, table, p0).syncCrdtOplogRefs,
                      referencedItemsForCurrentItem: (item, referencedItems) => referencedItems.where((e) => e.peerId == item.peerId),
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$SyncPeersTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $SyncPeersTable,
      SyncPeerRow,
      $$SyncPeersTableFilterComposer,
      $$SyncPeersTableOrderingComposer,
      $$SyncPeersTableAnnotationComposer,
      $$SyncPeersTableCreateCompanionBuilder,
      $$SyncPeersTableUpdateCompanionBuilder,
      (SyncPeerRow, $$SyncPeersTableReferences),
      SyncPeerRow,
      PrefetchHooks Function({bool syncCrdtOplogRefs})
    >;
typedef $$SyncCrdtOplogTableCreateCompanionBuilder =
    SyncCrdtOplogCompanion Function({
      required String opId,
      required String peerId,
      required int hlcTimestamp,
      required String entityType,
      required String entityId,
      required String payloadJson,
      required String signatureHex,
      required DateTime appliedAt,
      Value<int> rowid,
    });
typedef $$SyncCrdtOplogTableUpdateCompanionBuilder =
    SyncCrdtOplogCompanion Function({
      Value<String> opId,
      Value<String> peerId,
      Value<int> hlcTimestamp,
      Value<String> entityType,
      Value<String> entityId,
      Value<String> payloadJson,
      Value<String> signatureHex,
      Value<DateTime> appliedAt,
      Value<int> rowid,
    });

final class $$SyncCrdtOplogTableReferences extends BaseReferences<_$FolioDatabase, $SyncCrdtOplogTable, SyncCrdtOpRow> {
  $$SyncCrdtOplogTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $SyncPeersTable _peerIdTable(_$FolioDatabase db) => db.syncPeers.createAlias('sync_crdt_oplog__peer_id__sync_peers__peer_id');

  $$SyncPeersTableProcessedTableManager get peerId {
    final $_column = $_itemColumn<String>('peer_id')!;

    final manager = $$SyncPeersTableTableManager($_db, $_db.syncPeers).filter((f) => f.peerId.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_peerIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$SyncCrdtOplogTableFilterComposer extends Composer<_$FolioDatabase, $SyncCrdtOplogTable> {
  $$SyncCrdtOplogTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get opId => $composableBuilder(column: $table.opId, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get hlcTimestamp => $composableBuilder(column: $table.hlcTimestamp, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get entityType => $composableBuilder(column: $table.entityType, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get entityId => $composableBuilder(column: $table.entityId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payloadJson => $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get signatureHex => $composableBuilder(column: $table.signatureHex, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get appliedAt => $composableBuilder(column: $table.appliedAt, builder: (column) => ColumnFilters(column));

  $$SyncPeersTableFilterComposer get peerId {
    final $$SyncPeersTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.peerId,
      referencedTable: $db.syncPeers,
      getReferencedColumn: (t) => t.peerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$SyncPeersTableFilterComposer(
        $db: $db,
        $table: $db.syncPeers,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$SyncCrdtOplogTableOrderingComposer extends Composer<_$FolioDatabase, $SyncCrdtOplogTable> {
  $$SyncCrdtOplogTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get opId => $composableBuilder(column: $table.opId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get hlcTimestamp => $composableBuilder(column: $table.hlcTimestamp, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get entityType => $composableBuilder(column: $table.entityType, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get entityId => $composableBuilder(column: $table.entityId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payloadJson => $composableBuilder(column: $table.payloadJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get signatureHex => $composableBuilder(column: $table.signatureHex, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get appliedAt => $composableBuilder(column: $table.appliedAt, builder: (column) => ColumnOrderings(column));

  $$SyncPeersTableOrderingComposer get peerId {
    final $$SyncPeersTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.peerId,
      referencedTable: $db.syncPeers,
      getReferencedColumn: (t) => t.peerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$SyncPeersTableOrderingComposer(
        $db: $db,
        $table: $db.syncPeers,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$SyncCrdtOplogTableAnnotationComposer extends Composer<_$FolioDatabase, $SyncCrdtOplogTable> {
  $$SyncCrdtOplogTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get opId => $composableBuilder(column: $table.opId, builder: (column) => column);

  GeneratedColumn<int> get hlcTimestamp => $composableBuilder(column: $table.hlcTimestamp, builder: (column) => column);

  GeneratedColumn<String> get entityType => $composableBuilder(column: $table.entityType, builder: (column) => column);

  GeneratedColumn<String> get entityId => $composableBuilder(column: $table.entityId, builder: (column) => column);

  GeneratedColumn<String> get payloadJson => $composableBuilder(column: $table.payloadJson, builder: (column) => column);

  GeneratedColumn<String> get signatureHex => $composableBuilder(column: $table.signatureHex, builder: (column) => column);

  GeneratedColumn<DateTime> get appliedAt => $composableBuilder(column: $table.appliedAt, builder: (column) => column);

  $$SyncPeersTableAnnotationComposer get peerId {
    final $$SyncPeersTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.peerId,
      referencedTable: $db.syncPeers,
      getReferencedColumn: (t) => t.peerId,
      builder: (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) => $$SyncPeersTableAnnotationComposer(
        $db: $db,
        $table: $db.syncPeers,
        $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
        joinBuilder: joinBuilder,
        $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
      ),
    );
    return composer;
  }
}

class $$SyncCrdtOplogTableTableManager
    extends
        RootTableManager<
          _$FolioDatabase,
          $SyncCrdtOplogTable,
          SyncCrdtOpRow,
          $$SyncCrdtOplogTableFilterComposer,
          $$SyncCrdtOplogTableOrderingComposer,
          $$SyncCrdtOplogTableAnnotationComposer,
          $$SyncCrdtOplogTableCreateCompanionBuilder,
          $$SyncCrdtOplogTableUpdateCompanionBuilder,
          (SyncCrdtOpRow, $$SyncCrdtOplogTableReferences),
          SyncCrdtOpRow,
          PrefetchHooks Function({bool peerId})
        > {
  $$SyncCrdtOplogTableTableManager(_$FolioDatabase db, $SyncCrdtOplogTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SyncCrdtOplogTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SyncCrdtOplogTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SyncCrdtOplogTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> opId = const Value.absent(),
                Value<String> peerId = const Value.absent(),
                Value<int> hlcTimestamp = const Value.absent(),
                Value<String> entityType = const Value.absent(),
                Value<String> entityId = const Value.absent(),
                Value<String> payloadJson = const Value.absent(),
                Value<String> signatureHex = const Value.absent(),
                Value<DateTime> appliedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SyncCrdtOplogCompanion(
                opId: opId,
                peerId: peerId,
                hlcTimestamp: hlcTimestamp,
                entityType: entityType,
                entityId: entityId,
                payloadJson: payloadJson,
                signatureHex: signatureHex,
                appliedAt: appliedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String opId,
                required String peerId,
                required int hlcTimestamp,
                required String entityType,
                required String entityId,
                required String payloadJson,
                required String signatureHex,
                required DateTime appliedAt,
                Value<int> rowid = const Value.absent(),
              }) => SyncCrdtOplogCompanion.insert(
                opId: opId,
                peerId: peerId,
                hlcTimestamp: hlcTimestamp,
                entityType: entityType,
                entityId: entityId,
                payloadJson: payloadJson,
                signatureHex: signatureHex,
                appliedAt: appliedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0.map((e) => (e.readTable(table), $$SyncCrdtOplogTableReferences(db, table, e))).toList(),
          prefetchHooksCallback: ({peerId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (peerId) {
                      state =
                          state.withJoin(
                                currentTable: table,
                                currentColumn: table.peerId,
                                referencedTable: $$SyncCrdtOplogTableReferences._peerIdTable(db),
                                referencedColumn: $$SyncCrdtOplogTableReferences._peerIdTable(db).peerId,
                              )
                              as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$SyncCrdtOplogTableProcessedTableManager =
    ProcessedTableManager<
      _$FolioDatabase,
      $SyncCrdtOplogTable,
      SyncCrdtOpRow,
      $$SyncCrdtOplogTableFilterComposer,
      $$SyncCrdtOplogTableOrderingComposer,
      $$SyncCrdtOplogTableAnnotationComposer,
      $$SyncCrdtOplogTableCreateCompanionBuilder,
      $$SyncCrdtOplogTableUpdateCompanionBuilder,
      (SyncCrdtOpRow, $$SyncCrdtOplogTableReferences),
      SyncCrdtOpRow,
      PrefetchHooks Function({bool peerId})
    >;

class $FolioDatabaseManager {
  final _$FolioDatabase _db;
  $FolioDatabaseManager(this._db);
  $$IndexedFoldersTableTableManager get indexedFolders => $$IndexedFoldersTableTableManager(_db, _db.indexedFolders);
  $$FolderExclusionsTableTableManager get folderExclusions => $$FolderExclusionsTableTableManager(_db, _db.folderExclusions);
  $$IndexedDocumentsTableTableManager get indexedDocuments => $$IndexedDocumentsTableTableManager(_db, _db.indexedDocuments);
  $$DocumentChunksTableTableManager get documentChunks => $$DocumentChunksTableTableManager(_db, _db.documentChunks);
  $$SearchHistoryEntriesTableTableManager get searchHistoryEntries =>
      $$SearchHistoryEntriesTableTableManager(_db, _db.searchHistoryEntries);
  $$IndexingJobsTableTableManager get indexingJobs => $$IndexingJobsTableTableManager(_db, _db.indexingJobs);
  $$DocumentReadingStatesTableTableManager get documentReadingStates =>
      $$DocumentReadingStatesTableTableManager(_db, _db.documentReadingStates);
  $$ModelAssetsTableTableManager get modelAssets => $$ModelAssetsTableTableManager(_db, _db.modelAssets);
  $$ModelConfigurationsTableTableManager get modelConfigurations => $$ModelConfigurationsTableTableManager(_db, _db.modelConfigurations);
  $$DocumentEmbeddingsTableTableManager get documentEmbeddings => $$DocumentEmbeddingsTableTableManager(_db, _db.documentEmbeddings);
  $$ProviderConfigurationsTableTableManager get providerConfigurations =>
      $$ProviderConfigurationsTableTableManager(_db, _db.providerConfigurations);
  $$AgentConversationsTableTableManager get agentConversations => $$AgentConversationsTableTableManager(_db, _db.agentConversations);
  $$AgentMessagesTableTableManager get agentMessages => $$AgentMessagesTableTableManager(_db, _db.agentMessages);
  $$AgentCitationsTableTableManager get agentCitations => $$AgentCitationsTableTableManager(_db, _db.agentCitations);
  $$ModelDownloadTasksTableTableManager get modelDownloadTasks => $$ModelDownloadTasksTableTableManager(_db, _db.modelDownloadTasks);
  $$AgentMemoriesTableTableManager get agentMemories => $$AgentMemoriesTableTableManager(_db, _db.agentMemories);
  $$SavedSearchesTableTableManager get savedSearches => $$SavedSearchesTableTableManager(_db, _db.savedSearches);
  $$TagsTableTableManager get tags => $$TagsTableTableManager(_db, _db.tags);
  $$DocumentTagsTableTableManager get documentTags => $$DocumentTagsTableTableManager(_db, _db.documentTags);
  $$CollectionsTableTableManager get collections => $$CollectionsTableTableManager(_db, _db.collections);
  $$CollectionDocumentsTableTableManager get collectionDocuments => $$CollectionDocumentsTableTableManager(_db, _db.collectionDocuments);
  $$DocumentBookmarksTableTableManager get documentBookmarks => $$DocumentBookmarksTableTableManager(_db, _db.documentBookmarks);
  $$DocumentAnnotationsTableTableManager get documentAnnotations => $$DocumentAnnotationsTableTableManager(_db, _db.documentAnnotations);
  $$EphemeralAttachmentsTableTableManager get ephemeralAttachments =>
      $$EphemeralAttachmentsTableTableManager(_db, _db.ephemeralAttachments);
  $$CustomWorkflowsTableTableManager get customWorkflows => $$CustomWorkflowsTableTableManager(_db, _db.customWorkflows);
  $$StudyFlashcardsTableTableManager get studyFlashcards => $$StudyFlashcardsTableTableManager(_db, _db.studyFlashcards);
  $$DocumentRevisionSnapshotsTableTableManager get documentRevisionSnapshots =>
      $$DocumentRevisionSnapshotsTableTableManager(_db, _db.documentRevisionSnapshots);
  $$SyncPeersTableTableManager get syncPeers => $$SyncPeersTableTableManager(_db, _db.syncPeers);
  $$SyncCrdtOplogTableTableManager get syncCrdtOplog => $$SyncCrdtOplogTableTableManager(_db, _db.syncCrdtOplog);
}
