import 'dart:async';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';

/// Replaceable contract for format-specific document parsers.
///
/// Pure-Dart parsers (TXT, Markdown, CSV, DOCX) execute synchronously inside
/// background Dart worker isolates. Native-backed parsers (PDF via PDFium)
/// return a [Future] and set [runsInDedicatedWorker] to `true` because their
/// underlying native engine owns its own dedicated worker isolate.
abstract interface class IDocumentParser {
  /// Stable parser identifier (e.g. `'txt'`, `'markdown'`, `'csv'`, `'pdf'`, `'docx'`).
  String get id;

  /// Human-readable format name (e.g. `'Plain Text'`, `'Markdown'`, `'CSV'`, `'PDF'`, `'Word Document'`).
  String get formatName;

  /// Lowercase file extensions without leading dot (e.g. `{'txt', 'log'}`).
  Set<String> get supportedExtensions;

  /// Supported MIME types (e.g. `{'text/plain'}`).
  Set<String> get supportedMimeTypes;

  /// Maximum file byte size this parser accepts before refusing.
  ///
  /// Returns `0` ([DocumentParseInput.unlimitedMaxBytes]) when indexing has no
  /// fixed per-file byte limit.
  int get maxFileBytes;

  /// When `true`, this parser delegates heavy work to its own native background
  /// worker isolate (e.g., PDFium in `pdfrx_engine`) rather than running inside
  /// `Isolate.run`.
  bool get runsInDedicatedWorker;

  /// Returns `true` if this parser should handle a document with [fileName] and [mimeType].
  bool canParse({required String fileName, required String mimeType});

  /// Extracts structured text blocks, metadata, and exact source offsets from [input].
  ///
  /// Throws [DocumentParseException] when input exceeds limits, appears binary/corrupt,
  /// is password-protected, or cannot be decoded safely.
  FutureOr<ExtractedDocument> parse(DocumentParseInput input);
}
