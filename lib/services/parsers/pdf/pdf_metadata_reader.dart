import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

/// Basic document metadata extracted from a PDF's Info dictionary and/or XMP packet.
class PdfDocumentMetadataInfo {
  final String? title;
  final String? author;
  final String? subject;
  final String? creator;

  const PdfDocumentMetadataInfo({this.title, this.author, this.subject, this.creator});
}

/// Pure-Dart PDF metadata inspector reading `/Info` dictionary entries
/// (`/Title`, `/Author`, `/Subject`, `/Creator`) and embedded XMP (`<x:xmpmeta>`)
/// directly from raw PDF bytes without requiring native handle introspection.
PdfDocumentMetadataInfo readPdfMetadataFromBytes(Uint8List bytes) {
  if (bytes.isEmpty) return const PdfDocumentMetadataInfo();

  // Scan the leading & trailing byte windows (where Info dicts & XMP packets live)
  // so huge PDFs with multi-megabyte embedded images stay fast and bounded.
  const windowBytes = 512 * 1024;
  final segments = <String>[];
  if (bytes.length <= windowBytes * 2) {
    segments.add(latin1.decode(bytes, allowInvalid: true));
  } else {
    segments.add(latin1.decode(Uint8List.sublistView(bytes, 0, windowBytes), allowInvalid: true));
    segments.add(latin1.decode(Uint8List.sublistView(bytes, bytes.length - windowBytes), allowInvalid: true));
  }

  String? title;
  String? author;
  String? subject;
  String? creator;

  // 1. Prefer XMP metadata when present (UTF-8 XML, handles international scripts cleanly).
  for (final text in segments) {
    final xmpStart = text.indexOf('<x:xmpmeta');
    if (xmpStart == -1) continue;
    final xmpEnd = text.indexOf('</x:xmpmeta>', xmpStart);
    if (xmpEnd == -1 || xmpEnd - xmpStart > 256 * 1024) continue;
    final xmpSlice = text.substring(xmpStart, xmpEnd + '</x:xmpmeta>'.length);
    try {
      final utf8Xmp = utf8.decode(latin1.encode(xmpSlice), allowMalformed: true);
      final xmlDoc = XmlDocument.parse(utf8Xmp);
      title ??= _firstXmlText(xmlDoc, 'title');
      author ??= _firstXmlText(xmlDoc, 'creator');
      subject ??= _firstXmlText(xmlDoc, 'description');
      creator ??= _firstXmlText(xmlDoc, 'CreatorTool');
    } catch (_) {
      // Ignore malformed XMP and fall back to PDF Info dictionary parsing.
    }
  }

  // 2. Locate the explicit `/Info N G R` trailer object when present so bookmark
  // `/Title` entries inside `/Outlines` never shadow the document's Info `/Title`.
  final infoDictText = _locateTrailerInfoDictionary(segments);
  if (infoDictText != null) {
    title ??= _extractPdfInfoEntry(infoDictText, 'Title');
    author ??= _extractPdfInfoEntry(infoDictText, 'Author');
    subject ??= _extractPdfInfoEntry(infoDictText, 'Subject');
    creator ??= _extractPdfInfoEntry(infoDictText, 'Creator');
  }

  // 3. Fallback scan for linearized or incremental PDFs without a plain-text trailer `/Info` ref,
  // skipping bookmark dictionaries (those containing `/Parent` or `/Dest`).
  for (final text in segments) {
    author ??= _extractPdfInfoEntry(text, 'Author');
    subject ??= _extractPdfInfoEntry(text, 'Subject');
    creator ??= _extractPdfInfoEntry(text, 'Creator');
    title ??= _extractPdfInfoEntry(text, 'Title', skipOutlineItems: true);
  }

  return PdfDocumentMetadataInfo(
    title: _cleanMeta(title),
    author: _cleanMeta(author),
    subject: _cleanMeta(subject),
    creator: _cleanMeta(creator),
  );
}

/// Returns `true` when the raw PDF byte buffer (or bounded head/tail sample)
/// contains an `/Encrypt` dictionary entry in its trailer or xref stream
/// (ISO 32000-1 §7.5.5).
///
/// Used on Windows to distinguish genuine encryption from non-password load
/// failures because `pdfrx_engine` surfaces every `FPDF_Load*` failure on
/// Windows as a `PdfPasswordException`.
bool hasPdfEncryptDictionary(Uint8List bytes) {
  if (bytes.isEmpty) return false;

  const windowBytes = 512 * 1024;
  final segments = <String>[];
  if (bytes.length <= windowBytes * 2) {
    segments.add(latin1.decode(bytes, allowInvalid: true));
  } else {
    segments.add(latin1.decode(Uint8List.sublistView(bytes, 0, windowBytes), allowInvalid: true));
    segments.add(latin1.decode(Uint8List.sublistView(bytes, bytes.length - windowBytes), allowInvalid: true));
  }

  const marker = '/Encrypt';
  for (final text in segments) {
    var searchFrom = 0;
    while (true) {
      final idx = text.indexOf(marker, searchFrom);
      if (idx == -1) break;
      searchFrom = idx + marker.length;
      if (searchFrom >= text.length) break;
      if (_isNameChar(text.codeUnitAt(searchFrom))) continue;
      // Verify the `/Encrypt` name is followed by an indirect reference (`N G R`)
      // or an inline dictionary (`<<`), ignoring occurrences inside prose/streams.
      var pos = searchFrom;
      while (pos < text.length && _isPdfWhitespace(text.codeUnitAt(pos))) {
        pos += 1;
      }
      if (pos >= text.length) break;
      final c = text.codeUnitAt(pos);
      if ((c >= 0x30 && c <= 0x39) || (c == 0x3C && pos + 1 < text.length && text.codeUnitAt(pos + 1) == 0x3C)) {
        return true;
      }
    }
  }
  return false;
}

String? _locateTrailerInfoDictionary(List<String> segments) {
  final infoRefPattern = RegExp(r'/Info\s+(\d+)\s+(\d+)\s+R\b');
  String? objNum;
  String? genNum;

  // Search from trailing segment backwards so incremental updates win.
  for (var i = segments.length - 1; i >= 0; i--) {
    final matches = infoRefPattern.allMatches(segments[i]).toList();
    if (matches.isNotEmpty) {
      final last = matches.last;
      objNum = last.group(1);
      genNum = last.group(2);
      break;
    }
  }
  if (objNum == null || genNum == null) return null;

  final objHeader = RegExp('(?:^|[\\r\\n])$objNum\\s+$genNum\\s+obj\\b');
  for (var i = segments.length - 1; i >= 0; i--) {
    final seg = segments[i];
    final match = objHeader.firstMatch(seg);
    if (match == null) continue;
    final start = match.end;
    final end = seg.indexOf('endobj', start);
    if (end != -1 && end - start <= 65536) {
      return seg.substring(start, end);
    }
  }
  return null;
}

String? _firstXmlText(XmlDocument doc, String localName) {
  for (final el in doc.descendants.whereType<XmlElement>()) {
    if (el.name.local != localName) continue;
    final li = el.descendants.whereType<XmlElement>().where((e) => e.name.local == 'li').firstOrNull;
    final raw = (li ?? el).innerText.trim();
    if (raw.isNotEmpty) return raw;
  }
  return null;
}

String? _extractPdfInfoEntry(String text, String key, {bool skipOutlineItems = false}) {
  final marker = '/$key';
  var searchFrom = 0;
  while (true) {
    final idx = text.indexOf(marker, searchFrom);
    if (idx == -1) return null;
    searchFrom = idx + marker.length;

    // Ensure exact key boundary (avoid matching `/TitleFoo`).
    var pos = searchFrom;
    if (pos >= text.length) return null;
    final nextCode = text.codeUnitAt(pos);
    if (_isNameChar(nextCode)) continue;

    if (skipOutlineItems && _looksLikeOutlineDictionary(text, idx)) {
      continue;
    }

    // Skip whitespace between key and value.
    while (pos < text.length && _isPdfWhitespace(text.codeUnitAt(pos))) {
      pos += 1;
    }
    if (pos >= text.length) return null;

    final delimiter = text.codeUnitAt(pos);
    if (delimiter == 0x28) {
      // Literal string: (...)
      final parsed = _readPdfLiteralString(text, pos);
      if (parsed != null && parsed.trim().isNotEmpty) return parsed;
    } else if (delimiter == 0x3C && (pos + 1 >= text.length || text.codeUnitAt(pos + 1) != 0x3C)) {
      // Hex string: <...> (not dictionary `<<`)
      final parsed = _readPdfHexString(text, pos);
      if (parsed != null && parsed.trim().isNotEmpty) return parsed;
    }
  }
}

bool _looksLikeOutlineDictionary(String text, int keyIndex) {
  final dictStart = text.lastIndexOf('<<', keyIndex);
  final dictEnd = text.indexOf('>>', keyIndex);
  if (dictStart == -1 || dictEnd == -1 || dictEnd - dictStart > 4096) return false;
  final slice = text.substring(dictStart, dictEnd + 2);
  return slice.contains('/Parent') || slice.contains('/Dest') || slice.contains('/A ') || slice.contains('/Next');
}

String? _readPdfLiteralString(String text, int openParenIndex) {
  final rawBytes = <int>[];
  var depth = 0;
  var i = openParenIndex;
  final limit = (openParenIndex + 4096).clamp(0, text.length);

  while (i < limit) {
    final c = text.codeUnitAt(i);
    if (c == 0x28) {
      if (depth > 0) rawBytes.add(c);
      depth += 1;
      i += 1;
      continue;
    }
    if (c == 0x29) {
      depth -= 1;
      if (depth <= 0) {
        return _decodePdfStringBytes(rawBytes);
      }
      rawBytes.add(c);
      i += 1;
      continue;
    }
    if (c == 0x5C && i + 1 < limit) {
      i += 1;
      final esc = text.codeUnitAt(i);
      switch (esc) {
        case 0x6E:
          rawBytes.add(0x0A);
          i += 1;
        case 0x72:
          rawBytes.add(0x0D);
          i += 1;
        case 0x74:
          rawBytes.add(0x09);
          i += 1;
        case 0x62:
          rawBytes.add(0x08);
          i += 1;
        case 0x66:
          rawBytes.add(0x0C);
          i += 1;
        case 0x0A:
          i += 1;
        case 0x0D:
          i += (i + 1 < limit && text.codeUnitAt(i + 1) == 0x0A) ? 2 : 1;
        default:
          if (esc >= 0x30 && esc <= 0x37) {
            var octal = esc - 0x30;
            i += 1;
            for (var d = 0; d < 2 && i < limit; d++) {
              final next = text.codeUnitAt(i);
              if (next < 0x30 || next > 0x37) break;
              octal = (octal * 8) + (next - 0x30);
              i += 1;
            }
            rawBytes.add(octal & 0xFF);
          } else {
            rawBytes.add(esc);
            i += 1;
          }
      }
      continue;
    }
    rawBytes.add(c & 0xFF);
    i += 1;
  }
  return null;
}

String? _readPdfHexString(String text, int openAngleIndex) {
  final close = text.indexOf('>', openAngleIndex + 1);
  if (close == -1 || close - openAngleIndex > 8192) return null;
  final hexBuf = StringBuffer();
  for (var i = openAngleIndex + 1; i < close; i++) {
    final c = text.codeUnitAt(i);
    if (_isPdfWhitespace(c)) continue;
    if ((c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x46) || (c >= 0x61 && c <= 0x66)) {
      hexBuf.writeCharCode(c);
    } else {
      return null;
    }
  }
  var hex = hexBuf.toString();
  if (hex.isEmpty) return null;
  if (hex.length.isOdd) hex = '${hex}0';
  final out = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    out.add(int.parse(hex.substring(i, i + 2), radix: 16));
  }
  return _decodePdfStringBytes(out);
}

String _decodePdfStringBytes(List<int> bytes) {
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(units);
  }
  if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

String? _cleanMeta(String? raw) {
  if (raw == null) return null;
  final cleaned = raw.replaceAll('\u0000', '').trim();
  return cleaned.isEmpty ? null : cleaned;
}

bool _isNameChar(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39) || c == 0x5F || c == 0x2D;

bool _isPdfWhitespace(int c) => c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C || c == 0x00;
