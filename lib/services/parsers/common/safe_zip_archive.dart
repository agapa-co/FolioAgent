import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:xml/xml.dart';

/// Security-hardened ZIP/OOXML/EPUB archive reader.
///
/// Enforces compressed size limits, OLE2 encrypted-container detection,
/// entry count caps, path-traversal rejection (`..`), declared & streaming
/// per-entry and cumulative decompressed byte caps, and extreme compression-ratio
/// zip-bomb defenses.
class SafeZipArchive {
  /// Default maximum cumulative uncompressed bytes read across all entries (250 MB).
  static const int defaultMaxTotalDecompressedBytes = 250 * 1024 * 1024;

  /// Default maximum uncompressed bytes read from any single entry (128 MB).
  static const int defaultMaxEntryDecompressedBytes = 128 * 1024 * 1024;

  /// Default maximum ZIP entry count before refusing an adversarial archive.
  static const int defaultMaxZipEntries = 5000;

  /// Maximum allowed inflation ratio on large entries (> 2 MB uncompressed).
  static const int maxSuspiciousCompressionRatio = 150;

  final String format;
  final String? locator;
  final int _compressedLength;
  final int maxTotalDecompressedBytes;
  final int maxEntryDecompressedBytes;
  final Map<String, ArchiveFile> _entriesByLowerPath;
  final List<String> _normalizedPaths;

  int _totalExtractedBytes = 0;

  SafeZipArchive._({
    required this.format,
    required this.locator,
    required int compressedLength,
    required this.maxTotalDecompressedBytes,
    required this.maxEntryDecompressedBytes,
    required Map<String, ArchiveFile> entriesByLowerPath,
    required List<String> normalizedPaths,
  }) : _compressedLength = compressedLength,
       _entriesByLowerPath = entriesByLowerPath,
       _normalizedPaths = normalizedPaths;

  /// Validates and opens [bytes] as a safe ZIP archive for [format].
  factory SafeZipArchive.open(
    Uint8List bytes, {
    required String format,
    required String formatLabel,
    required int maxBytes,
    int maxTotalDecompressedBytes = defaultMaxTotalDecompressedBytes,
    int maxEntryDecompressedBytes = defaultMaxEntryDecompressedBytes,
    int maxZipEntries = defaultMaxZipEntries,
    String? locator,
    String? ole2Message,
  }) {
    if (bytes.isEmpty) {
      throw DocumentParseException('$formatLabel file is empty.', locator: locator, format: format);
    }
    if (maxBytes > 0 && bytes.length > maxBytes) {
      final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
      throw DocumentParseException('$formatLabel exceeds the $limitMb MB size limit.', locator: locator, format: format);
    }

    // When indexing is unbounded (`maxBytes <= 0`), scale decompressed byte caps
    // proportionally to the legitimate archive size while preserving zip-bomb
    // compression-ratio and malformed-archive defenses.
    final effectiveTotalCap = maxBytes <= 0 && bytes.length * 10 > maxTotalDecompressedBytes
        ? bytes.length * 10
        : maxTotalDecompressedBytes;
    final effectiveEntryCap = maxBytes <= 0 && bytes.length * 5 > maxEntryDecompressedBytes ? bytes.length * 5 : maxEntryDecompressedBytes;

    if (hasOle2Header(bytes)) {
      throw DocumentParseException(
        ole2Message ?? '$formatLabel is password-protected or uses a legacy binary format that cannot be indexed.',
        locator: locator,
        format: format,
      );
    }

    if (!hasZipHeader(bytes)) {
      throw DocumentParseException('File is not a valid $formatLabel archive.', locator: locator, format: format);
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false, throwOnError: true);
    } catch (e) {
      throw DocumentParseException('$formatLabel archive is corrupted or unreadable.', locator: locator, format: format, cause: e);
    }

    if (archive.length > maxZipEntries) {
      throw DocumentParseException(
        '$formatLabel archive contains too many entries (${archive.length} > $maxZipEntries) and was rejected for safety.',
        locator: locator,
        format: format,
      );
    }

    final entriesByPath = <String, ArchiveFile>{};
    final normalizedPaths = <String>[];
    var declaredTotalUncompressed = 0;

    for (final entry in archive) {
      final normalizedName = normalizeZipPath(entry.name);
      if (normalizedName == null) {
        throw DocumentParseException(
          '$formatLabel archive contains an unsafe path entry and was rejected.',
          locator: locator,
          format: format,
        );
      }
      if (entry.size > 0) {
        declaredTotalUncompressed += entry.size;
        if (declaredTotalUncompressed > effectiveTotalCap * 4) {
          throw DocumentParseException(
            '$formatLabel archive exceeds safe decompressed size limits (possible zip bomb).',
            locator: locator,
            format: format,
          );
        }
      }
      final lower = normalizedName.toLowerCase();
      entriesByPath[lower] = entry;
      normalizedPaths.add(normalizedName);
    }

    if (entriesByPath.containsKey('encryptioninfo') || entriesByPath.containsKey('encryptedpackage')) {
      throw DocumentParseException('$formatLabel document is password-protected and cannot be indexed.', locator: locator, format: format);
    }

    return SafeZipArchive._(
      format: format,
      locator: locator,
      compressedLength: bytes.length,
      maxTotalDecompressedBytes: effectiveTotalCap,
      maxEntryDecompressedBytes: effectiveEntryCap,
      entriesByLowerPath: entriesByPath,
      normalizedPaths: List.unmodifiable(normalizedPaths),
    );
  }

  List<String> get paths => _normalizedPaths;

  bool containsPath(String path) {
    final norm = normalizeZipPath(path);
    return norm != null && _entriesByLowerPath.containsKey(norm.toLowerCase());
  }

  /// Reads raw bytes from [path] (case-insensitive) while enforcing zip-bomb limits.
  Uint8List? readBytes(String path) {
    final norm = normalizeZipPath(path);
    if (norm == null) return null;
    final entry = _entriesByLowerPath[norm.toLowerCase()];
    if (entry == null) return null;

    final remaining = maxTotalDecompressedBytes - _totalExtractedBytes;
    final entryCap = remaining < maxEntryDecompressedBytes ? remaining : maxEntryDecompressedBytes;
    if (entryCap <= 0) {
      throw DocumentParseException(
        '${format.toUpperCase()} archive exceeds maximum safe decompressed size.',
        locator: locator,
        format: format,
      );
    }

    if (entry.size > entryCap) {
      throw DocumentParseException(
        '${format.toUpperCase()} entry "${entry.name}" exceeds the safe decompressed size limit.',
        locator: locator,
        format: format,
      );
    }

    if (entry.size > 2 * 1024 * 1024 && _compressedLength > 0 && (entry.size / _compressedLength) > maxSuspiciousCompressionRatio) {
      throw DocumentParseException(
        '${format.toUpperCase()} archive has an unsafe compression ratio and was rejected.',
        locator: locator,
        format: format,
      );
    }

    final out = _BoundedZipOutputStream(maxBytes: entryCap, format: format, locator: locator);
    try {
      entry.writeContent(out);
    } on DocumentParseException {
      rethrow;
    } catch (e) {
      throw DocumentParseException(
        'Failed to decompress ${format.toUpperCase()} entry "${entry.name}".',
        locator: locator,
        format: format,
        cause: e,
      );
    }

    final data = out.getBytes();
    _totalExtractedBytes += data.length;
    if (data.length > 2 * 1024 * 1024 && _compressedLength > 0 && (data.length / _compressedLength) > maxSuspiciousCompressionRatio) {
      throw DocumentParseException(
        '${format.toUpperCase()} archive has an unsafe compression ratio and was rejected.',
        locator: locator,
        format: format,
      );
    }
    return data;
  }

  /// Reads a UTF-8 text/XML entry from [path], or `null` if absent.
  String? readUtf8(String path) {
    final data = readBytes(path);
    if (data == null) return null;
    return utf8.decode(data, allowMalformed: true);
  }

  /// Normalizes a ZIP internal path, returning `null` if it attempts path traversal (`..`).
  static String? normalizeZipPath(String rawPath) {
    final cleaned = rawPath.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final segments = cleaned.split('/');
    for (final seg in segments) {
      if (seg == '..') return null;
    }
    return cleaned;
  }

  /// Resolves a relative OOXML/EPUB [target] against [baseEntryPath] (e.g. `xl/workbook.xml` + `worksheets/sheet1.xml`).
  static String? resolveRelativePath(String baseEntryPath, String target) {
    final strippedFragment = target.split('#').first.split('?').first.trim();
    if (strippedFragment.isEmpty) return null;
    final unescaped = Uri.decodeFull(strippedFragment).replaceAll('\\', '/');
    if (unescaped.startsWith('/')) {
      return normalizeZipPath(unescaped);
    }

    final baseNorm = baseEntryPath.replaceAll('\\', '/');
    final lastSlash = baseNorm.lastIndexOf('/');
    final baseSegments = lastSlash >= 0 ? baseNorm.substring(0, lastSlash).split('/').where((s) => s.isNotEmpty).toList() : <String>[];

    for (final seg in unescaped.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        if (baseSegments.isEmpty) return null;
        baseSegments.removeLast();
      } else {
        baseSegments.add(seg);
      }
    }
    return baseSegments.join('/');
  }

  static bool hasZipHeader(Uint8List bytes) => bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B;

  static bool hasOle2Header(Uint8List bytes) =>
      bytes.length >= 8 &&
      bytes[0] == 0xD0 &&
      bytes[1] == 0xCF &&
      bytes[2] == 0x11 &&
      bytes[3] == 0xE0 &&
      bytes[4] == 0xA1 &&
      bytes[5] == 0xB1 &&
      bytes[6] == 0x1A &&
      bytes[7] == 0xE1;
}

/// Namespace-agnostic XML navigation helpers shared across OOXML & EPUB parsers.
abstract final class XmlNav {
  static XmlElement? directChild(XmlElement parent, String localName) {
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local == localName) return child;
    }
    return null;
  }

  static Iterable<XmlElement> directChildren(XmlElement parent, String localName) sync* {
    for (final child in parent.children.whereType<XmlElement>()) {
      if (child.name.local == localName) yield child;
    }
  }

  static XmlElement? firstDescendant(XmlElement root, String localName) {
    if (root.name.local == localName) return root;
    for (final el in root.descendants.whereType<XmlElement>()) {
      if (el.name.local == localName) return el;
    }
    return null;
  }

  static Iterable<XmlElement> allDescendants(XmlElement root, String localName) sync* {
    for (final el in root.descendants.whereType<XmlElement>()) {
      if (el.name.local == localName) yield el;
    }
  }

  static String? attr(XmlElement el, String localName) {
    for (final a in el.attributes) {
      if (a.name.local == localName) return a.value;
    }
    return null;
  }

  /// Parses standard OOXML `docProps/core.xml` metadata.
  static ({String? title, String? author, String? subject, String? keywords}) parseCoreProperties(String? xmlText) {
    if (xmlText == null || xmlText.trim().isEmpty) {
      return (title: null, author: null, subject: null, keywords: null);
    }
    try {
      final doc = XmlDocument.parse(xmlText);
      String? readLocal(String localName) {
        final el = firstDescendant(doc.rootElement, localName);
        final value = el?.innerText.trim();
        return (value == null || value.isEmpty) ? null : value;
      }

      return (title: readLocal('title'), author: readLocal('creator'), subject: readLocal('subject'), keywords: readLocal('keywords'));
    } catch (_) {
      return (title: null, author: null, subject: null, keywords: null);
    }
  }

  /// Parses an OOXML `.rels` XML file into a map of `Id -> Target` (and optional `Type` filter).
  static Map<String, ({String target, String type})> parseRelationships(String? relsXml) {
    final result = <String, ({String target, String type})>{};
    if (relsXml == null || relsXml.trim().isEmpty) return result;
    try {
      final doc = XmlDocument.parse(relsXml);
      for (final rel in allDescendants(doc.rootElement, 'Relationship')) {
        final id = attr(rel, 'Id');
        final target = attr(rel, 'Target');
        final type = attr(rel, 'Type') ?? '';
        if (id != null && id.isNotEmpty && target != null && target.isNotEmpty) {
          result[id] = (target: target, type: type);
        }
      }
    } catch (_) {
      // Ignore malformed relationship entries gracefully.
    }
    return result;
  }
}

class _BoundedZipOutputStream extends OutputMemoryStream {
  final int maxBytes;
  final String format;
  final String? locator;
  int _written = 0;

  _BoundedZipOutputStream({required this.maxBytes, required this.format, this.locator});

  void _checkLimit(int adding) {
    _written += adding;
    if (_written > maxBytes) {
      throw DocumentParseException(
        '${format.toUpperCase()} archive exceeds safe decompressed size limit (possible zip bomb).',
        locator: locator,
        format: format,
      );
    }
  }

  @override
  void writeByte(int value) {
    _checkLimit(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _checkLimit(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }
}
