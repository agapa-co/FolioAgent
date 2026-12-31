import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';
import 'package:folio_agent/services/parsers/media/audio_document_parser.dart';
import 'package:folio_agent/services/parsers/text/code_document_parser.dart';
import 'package:folio_agent/services/parsers/text/csv_document_parser.dart';
import 'package:folio_agent/services/parsers/office/docx_document_parser.dart';
import 'package:folio_agent/services/parsers/office/epub_document_parser.dart';
import 'package:folio_agent/services/parsers/media/image_ocr_document_parser.dart';
import 'package:folio_agent/services/parsers/text/markdown_document_parser.dart';
import 'package:folio_agent/services/parsers/office/odf_and_rtf_parsers.dart';
import 'package:folio_agent/services/parsers/pdf/pdf_document_parser.dart';
import 'package:folio_agent/services/parsers/office/pptx_document_parser.dart';
import 'package:folio_agent/services/parsers/text/txt_document_parser.dart';
import 'package:folio_agent/services/parsers/text/web_email_parsers.dart';
import 'package:folio_agent/services/parsers/office/xlsx_document_parser.dart';
import 'package:folio_agent/services/platform/runtimes/pdfium_document_renderer.dart';

/// Replaceable registry mapping file extensions and MIME types to
/// [IDocumentParser] implementations.
class DocumentParserRegistry {
  final List<IDocumentParser> _parsers;

  /// Optional offline OCR engine used by parsers and [DocumentExtractionWorker]
  /// to recognize embedded images inside rich documents (`DOCX`, `PPTX`, `XLSX`, `EPUB`).
  final IOcrEngine? ocrEngine;

  /// Active offline OCR settings controlling scanned-PDF and embedded-image OCR.
  final OcrConfig ocrConfig;

  const DocumentParserRegistry(this._parsers, {this.ocrEngine, this.ocrConfig = const OcrConfig()});

  /// Plain-text parser registry (`Markdown`, `CSV`, `Source Code`, `TXT`).
  factory DocumentParserRegistry.plainTextDefaults() {
    return const DocumentParserRegistry([MarkdownDocumentParser(), CsvDocumentParser(), CodeDocumentParser(), TxtDocumentParser()]);
  }

  /// Standard parser registry (`PDF`, `DOCX`, `Markdown`, `CSV`, `Source Code`, `TXT`).
  factory DocumentParserRegistry.standardDefaults({IDocumentRenderer pdfRenderer = const PdfiumDocumentRenderer()}) {
    return DocumentParserRegistry([
      PdfDocumentParser(renderer: pdfRenderer),
      const DocxDocumentParser(),
      const MarkdownDocumentParser(),
      const CsvDocumentParser(),
      const CodeDocumentParser(),
      const TxtDocumentParser(),
    ]);
  }

  /// Full parser registry (`PDF`, `DOCX`, `XLSX`, `PPTX`, `EPUB`, `ODT/ODS/ODP/RTF`,
  /// `HTML/MHTML`, `EML/MBOX`, `Audio`, `Images` via offline OCR, `Markdown`, `CSV`, `Source Code`, `TXT`).
  factory DocumentParserRegistry.defaults({
    IDocumentRenderer pdfRenderer = const PdfiumDocumentRenderer(),
    IOcrEngine? ocrEngine,
    OcrConfig ocrConfig = const OcrConfig(),
    ISpeechToTextEngine? speechToTextEngine,
  }) {
    return DocumentParserRegistry(
      [
        PdfDocumentParser(renderer: pdfRenderer, ocrEngine: ocrEngine, ocrConfig: ocrConfig),
        const DocxDocumentParser(),
        const XlsxDocumentParser(),
        const PptxDocumentParser(),
        const EpubDocumentParser(),
        const OdtDocumentParser(),
        const OdsDocumentParser(),
        const OdpDocumentParser(),
        const RtfDocumentParser(),
        const WebPageDocumentParser(),
        const EmailArchiveDocumentParser(),
        AudioDocumentParser(speechToTextEngine: speechToTextEngine),
        if (ocrEngine != null) ImageOcrDocumentParser(ocrEngine: ocrEngine, ocrConfig: ocrConfig),
        const MarkdownDocumentParser(),
        const CsvDocumentParser(),
        const CodeDocumentParser(),
        const TxtDocumentParser(),
      ],
      ocrEngine: ocrEngine,
      ocrConfig: ocrConfig,
    );
  }

  List<IDocumentParser> get parsers => List.unmodifiable(_parsers);

  Set<String> get supportedExtensions => {for (final parser in _parsers) ...parser.supportedExtensions};

  /// Returns the first registered parser matching [fileName] / [mimeType], or `null`.
  IDocumentParser? resolve({required String fileName, required String mimeType}) {
    for (final parser in _parsers) {
      if (parser.canParse(fileName: fileName, mimeType: mimeType)) {
        return parser;
      }
    }
    return null;
  }

  bool isSupported({required String fileName, required String mimeType}) => resolve(fileName: fileName, mimeType: mimeType) != null;
}
