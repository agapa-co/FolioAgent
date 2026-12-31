import 'dart:convert';
import 'dart:typed_data';

import 'package:folio_agent/domain/errors.dart';

/// Result of decoding raw document bytes into text with detected encoding.
class DecodedTextResult {
  final String text;
  final String encoding;

  const DecodedTextResult({required this.text, required this.encoding});
}

/// Fast O(log N) character-offset-to-1-based-line-number lookup table.
class LineOffsetIndex {
  /// Character start offset of every line (index 0 = line 1, always 0).
  final List<int> lineStarts;

  LineOffsetIndex._(this.lineStarts);

  factory LineOffsetIndex.build(String text) {
    final starts = <int>[0];
    final len = text.length;
    for (var i = 0; i < len; i++) {
      final code = text.codeUnitAt(i);
      if (code == 0x0A) {
        // \n
        starts.add(i + 1);
      } else if (code == 0x0D) {
        // \r or \r\n
        if (i + 1 < len && text.codeUnitAt(i + 1) == 0x0A) {
          i += 1;
        }
        starts.add(i + 1);
      }
    }
    return LineOffsetIndex._(starts);
  }

  int get lineCount => lineStarts.length;

  /// Returns the 1-based line number containing character [offset].
  int lineNumberAt(int offset) {
    if (offset <= 0) return 1;
    var low = 0;
    var high = lineStarts.length - 1;
    while (low <= high) {
      final mid = (low + high) >> 1;
      final start = lineStarts[mid];
      if (start <= offset) {
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return (high + 1).clamp(1, lineStarts.length);
  }
}

/// Windows-1252 lookup table for byte values `0x80..0x9F`.
const List<int> _windows1252Map = [
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, // 80-87
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, // 88-8F
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90-97
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, // 98-9F
];

/// Shared deterministic text decoder used by plain-text parsers AND internal
/// viewers so character offsets match 1:1.
///
/// Enforces [maxBytes] (when `> 0`) and rejects likely binary payloads with [DocumentParseException].
DecodedTextResult decodeDocumentText(Uint8List bytes, {required int maxBytes, String? locator, String? format}) {
  if (maxBytes > 0 && bytes.length > maxBytes) {
    final limitMb = (maxBytes / (1024 * 1024)).toStringAsFixed(1);
    throw DocumentParseException('File exceeds the $limitMb MB plain-text size limit.', locator: locator, format: format);
  }

  if (bytes.isEmpty) {
    return const DecodedTextResult(text: '', encoding: 'utf-8');
  }

  // 1. UTF-8 BOM (EF BB BF)
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    final payload = Uint8List.sublistView(bytes, 3);
    _assertNotBinaryBytes(payload, locator: locator, format: format);
    try {
      return DecodedTextResult(text: utf8.decode(payload, allowMalformed: false), encoding: 'utf-8-bom');
    } on FormatException {
      return DecodedTextResult(text: utf8.decode(payload, allowMalformed: true), encoding: 'utf-8-bom');
    }
  }

  // 2. UTF-16 LE BOM (FF FE)
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return DecodedTextResult(text: _decodeUtf16(bytes, startOffset: 2, littleEndian: true), encoding: 'utf-16le');
  }

  // 3. UTF-16 BE BOM (FE FF)
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return DecodedTextResult(text: _decodeUtf16(bytes, startOffset: 2, littleEndian: false), encoding: 'utf-16be');
  }

  // Reject obvious binary files (NUL bytes or excessive control bytes) before decoding.
  _assertNotBinaryBytes(bytes, locator: locator, format: format);

  // 4. Strict UTF-8
  try {
    return DecodedTextResult(text: utf8.decode(bytes, allowMalformed: false), encoding: 'utf-8');
  } on FormatException {
    // 5. Fallback to Windows-1252 / Latin-1 for legacy local text & CSV exports.
    return DecodedTextResult(text: _decodeWindows1252(bytes), encoding: 'windows-1252');
  }
}

void _assertNotBinaryBytes(Uint8List bytes, {String? locator, String? format}) {
  final sampleLen = bytes.length < 8192 ? bytes.length : 8192;
  if (sampleLen == 0) return;

  var controlBytes = 0;
  for (var i = 0; i < sampleLen; i++) {
    final b = bytes[i];
    if (b == 0x00) {
      throw DocumentParseException('File contains binary null bytes and cannot be parsed as plain text.', locator: locator, format: format);
    }
    // Disallow non-whitespace ASCII control bytes (keep \t 0x09, \n 0x0A, \v 0x0B, \f 0x0C, \r 0x0D).
    if (b < 0x09 || (b > 0x0D && b < 0x20)) {
      controlBytes += 1;
    }
  }

  if (controlBytes > 4 && (controlBytes / sampleLen) > 0.05) {
    throw DocumentParseException('File appears to contain binary data rather than readable text.', locator: locator, format: format);
  }
}

String _decodeUtf16(Uint8List bytes, {required int startOffset, required bool littleEndian}) {
  final pairCount = (bytes.length - startOffset) ~/ 2;
  final units = Uint16List(pairCount);
  for (var i = 0; i < pairCount; i++) {
    final idx = startOffset + i * 2;
    units[i] = littleEndian ? (bytes[idx] | (bytes[idx + 1] << 8)) : ((bytes[idx] << 8) | bytes[idx + 1]);
  }
  return String.fromCharCodes(units);
}

String _decodeWindows1252(Uint8List bytes) {
  final units = Uint16List(bytes.length);
  for (var i = 0; i < bytes.length; i++) {
    final b = bytes[i];
    if (b >= 0x80 && b <= 0x9F) {
      units[i] = _windows1252Map[b - 0x80];
    } else {
      units[i] = b;
    }
  }
  return String.fromCharCodes(units);
}
