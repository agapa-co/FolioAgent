import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/services/parsers/common/embedded_image_extractor.dart';
import 'package:folio_agent/services/parsers/common/safe_zip_archive.dart';
import 'package:xml/xml.dart';

/// Structural kind of an extracted block inside an EPUB chapter.
enum EpubBlockKind { heading, paragraph, listItem, quote, codeBlock, tableRow }

/// Single structural block inside an [EpubChapterModel] with exact character offsets.
class EpubBlockNode {
  final String id;
  final int chapterIndex;
  final int paragraphIndex;
  final EpubBlockKind kind;
  final String text;
  final int? headingLevel;
  final int startOffset;
  final int endOffset;

  const EpubBlockNode({
    required this.id,
    required this.chapterIndex,
    required this.paragraphIndex,
    required this.kind,
    required this.text,
    this.headingLevel,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Ordered spine chapter extracted from an EPUB archive.
class EpubChapterModel {
  final int chapterIndex;
  final String href;
  final String title;
  final List<EpubBlockNode> blocks;
  final int startOffset;
  final int endOffset;

  const EpubChapterModel({
    required this.chapterIndex,
    required this.href,
    required this.title,
    required this.blocks,
    required this.startOffset,
    required this.endOffset,
  });
}

/// Table of Contents entry pointing to a chapter inside an [EpubBookModel].
class EpubTocItem {
  final String title;
  final int chapterIndex;
  final int level;
  final String href;

  const EpubTocItem({required this.title, required this.chapterIndex, this.level = 1, required this.href});
}

/// Complete structured EPUB book shared between [EpubDocumentParser] (indexing)
/// and the internal EPUB chapter reader.
class EpubBookModel {
  final String? title;
  final String? author;
  final String? language;
  final String? description;
  final String rawText;
  final List<EpubChapterModel> chapters;
  final List<EpubTocItem> toc;
  final List<EmbeddedImageAsset> embeddedImages;

  const EpubBookModel({
    this.title,
    this.author,
    this.language,
    this.description,
    required this.rawText,
    required this.chapters,
    required this.toc,
    this.embeddedImages = const [],
  });
}

/// Replaceable pure-Dart EPUB 2 & EPUB 3 parser.
///
/// Reads `META-INF/container.xml`, parses the `.opf` package manifest, Dublin
/// Core metadata, ordered `<spine>` chapters, EPUB 3 Nav / EPUB 2 NCX table of
/// contents, rejects DRM-encrypted content archives cleanly, and extracts
/// headings, paragraphs, lists, quotes, code blocks, and table rows anchored by
/// chapter & paragraph index.
class EpubDocumentParser implements IDocumentParser {
  static const int maxChapters = 500;

  static const Set<String> _fontObfuscationAlgorithms = {'http://www.idpf.org/2008/embedding', 'http://ns.adobe.com/pdf/enc#rc'};

  static const Map<String, String> _htmlNamedEntities = {
    'nbsp': ' ',
    'mdash': '\u2014',
    'ndash': '\u2013',
    'rsquo': '\u2019',
    'lsquo': '\u2018',
    'rdquo': '\u201D',
    'ldquo': '\u201C',
    'hellip': '\u2026',
    'copy': '\u00A9',
    'reg': '\u00AE',
    'trade': '\u2122',
    'times': '\u00D7',
    'sect': '\u00A7',
    'laquo': '\u00AB',
    'raquo': '\u00BB',
    'bull': '\u2022',
    'middot': '\u00B7',
    'deg': '\u00B0',
    'plusmn': '\u00B1',
    'euro': '\u20AC',
    'pound': '\u00A3',
    'yen': '\u00A5',
    'zwnj': '\u200C',
    'zwj': '\u200D',
  };

  const EpubDocumentParser();

  @override
  String get id => 'epub';

  @override
  String get formatName => 'EPUB Book';

  @override
  Set<String> get supportedExtensions => const {'epub'};

  @override
  Set<String> get supportedMimeTypes => const {'application/epub+zip'};

  @override
  int get maxFileBytes => DocumentParseInput.unlimitedMaxBytes;

  @override
  bool get runsInDedicatedWorker => false;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final ext = _extensionOf(fileName);
    if (supportedExtensions.contains(ext)) return true;
    return supportedMimeTypes.contains(mimeType.toLowerCase());
  }

  @override
  ExtractedDocument parse(DocumentParseInput input) {
    final effectiveLimit = input.maxBytes > 0 ? input.maxBytes : maxFileBytes;
    final book = parseBook(input.bytes, maxBytes: effectiveLimit, locator: input.locator);

    final blocks = <ExtractedBlock>[];
    final chapterCount = book.chapters.length;

    for (final chapter in book.chapters) {
      for (final node in chapter.blocks) {
        final blockType = switch (node.kind) {
          EpubBlockKind.heading => ExtractedBlockType.heading,
          EpubBlockKind.paragraph => ExtractedBlockType.paragraph,
          EpubBlockKind.listItem => ExtractedBlockType.listItem,
          EpubBlockKind.quote => ExtractedBlockType.quote,
          EpubBlockKind.codeBlock => ExtractedBlockType.codeBlock,
          EpubBlockKind.tableRow => ExtractedBlockType.tableRow,
        };
        blocks.add(
          ExtractedBlock(
            type: blockType,
            text: node.text,
            startOffset: node.startOffset,
            endOffset: node.endOffset,
            heading: node.kind == EpubBlockKind.heading ? node.text : chapter.title,
            headingLevel: node.headingLevel,
            locationMetadata: {
              'kind': 'epub',
              'chapterIndex': chapter.chapterIndex,
              'chapterNumber': chapter.chapterIndex + 1,
              'chapterTitle': chapter.title,
              'chapterCount': chapterCount,
              'paragraphId': node.id,
              'paragraphIndex': node.paragraphIndex,
              'headingPath': chapter.title,
            },
          ),
        );
      }
    }

    return ExtractedDocument(
      rawText: book.rawText,
      format: id,
      encoding: 'utf-8',
      title: book.title,
      metadata: {
        if (book.title != null) 'title': book.title,
        if (book.author != null) 'author': book.author,
        if (book.language != null) 'language': book.language,
        if (book.description != null) 'description': book.description,
        'chapterCount': chapterCount,
        'tocCount': book.toc.length,
        'embeddedImageCount': book.embeddedImages.length,
      },
      blocks: blocks,
      embeddedImages: book.embeddedImages,
    );
  }

  /// Parses raw `.epub` bytes into a structured [EpubBookModel] shared between
  /// indexing and the internal EPUB chapter reader.
  static EpubBookModel parseBook(
    Uint8List bytes, {
    int maxBytes = DocumentParseInput.defaultRichDocumentMaxBytes,
    int maxTotalDecompressedBytes = SafeZipArchive.defaultMaxTotalDecompressedBytes,
    int maxEntryDecompressedBytes = SafeZipArchive.defaultMaxEntryDecompressedBytes,
    String? locator,
  }) {
    final zip = SafeZipArchive.open(
      bytes,
      format: 'epub',
      formatLabel: 'EPUB',
      maxBytes: maxBytes,
      maxTotalDecompressedBytes: maxTotalDecompressedBytes,
      maxEntryDecompressedBytes: maxEntryDecompressedBytes,
      locator: locator,
    );

    _checkDrmEncryption(zip, locator: locator);

    final opfPath = _resolveOpfPath(zip, locator: locator);
    final opfXml = zip.readUtf8(opfPath);
    if (opfXml == null || opfXml.trim().isEmpty) {
      throw DocumentParseException('EPUB package document ($opfPath) is missing or empty.', locator: locator, format: 'epub');
    }

    final XmlDocument opfDoc;
    try {
      opfDoc = XmlDocument.parse(opfXml);
    } catch (e) {
      throw DocumentParseException('EPUB OPF metadata XML is malformed.', locator: locator, format: 'epub', cause: e);
    }

    final metadataEl = XmlNav.firstDescendant(opfDoc.rootElement, 'metadata');
    String? readMeta(String localName) {
      if (metadataEl == null) return null;
      final el = XmlNav.firstDescendant(metadataEl, localName);
      final text = el?.innerText.trim();
      return (text == null || text.isEmpty) ? null : text;
    }

    final title = readMeta('title');
    final author = readMeta('creator');
    final language = readMeta('language');
    final description = readMeta('description');

    // Parse `<manifest>` entries resolved relative to OPF path.
    final manifest = <String, ({String path, String mediaType, String properties})>{};
    String? navDocPath;
    String? ncxPath;

    final manifestEl = XmlNav.firstDescendant(opfDoc.rootElement, 'manifest');
    if (manifestEl != null) {
      for (final item in XmlNav.directChildren(manifestEl, 'item')) {
        final itemId = XmlNav.attr(item, 'id');
        final href = XmlNav.attr(item, 'href');
        if (itemId == null || href == null) continue;
        final resolved = SafeZipArchive.resolveRelativePath(opfPath, href);
        if (resolved == null) continue;
        final mediaType = (XmlNav.attr(item, 'media-type') ?? '').toLowerCase();
        final properties = (XmlNav.attr(item, 'properties') ?? '').toLowerCase();
        manifest[itemId] = (path: resolved, mediaType: mediaType, properties: properties);
        if (properties.split(RegExp(r'\s+')).contains('nav')) {
          navDocPath = resolved;
        }
        if (mediaType == 'application/x-dtbncx+xml') {
          ncxPath = resolved;
        }
      }
    }

    // Parse ordered `<spine>` entries.
    final spinePaths = <String>[];
    final spineEl = XmlNav.firstDescendant(opfDoc.rootElement, 'spine');
    if (spineEl != null) {
      final tocId = XmlNav.attr(spineEl, 'toc');
      if (tocId != null && manifest.containsKey(tocId)) {
        ncxPath ??= manifest[tocId]!.path;
      }
      for (final itemref in XmlNav.directChildren(spineEl, 'itemref')) {
        final idref = XmlNav.attr(itemref, 'idref');
        if (idref == null) continue;
        final entry = manifest[idref];
        if (entry == null) continue;
        if (!zip.containsPath(entry.path)) continue;
        if (_isHtmlContentMediaType(entry.mediaType, entry.path)) {
          spinePaths.add(entry.path);
        }
        if (spinePaths.length >= maxChapters) break;
      }
    }

    // Fallback: discover XHTML/HTML files if spine was empty or missing.
    if (spinePaths.isEmpty) {
      for (final entry in manifest.values) {
        if (zip.containsPath(entry.path) && _isHtmlContentMediaType(entry.mediaType, entry.path)) {
          spinePaths.add(entry.path);
          if (spinePaths.length >= maxChapters) break;
        }
      }
    }

    if (spinePaths.isEmpty) {
      throw DocumentParseException('EPUB contains no readable XHTML chapters.', locator: locator, format: 'epub');
    }

    // Parse TOC (prefer EPUB 3 Nav, fall back to EPUB 2 NCX).
    final rawTocEntries = _parseTocEntries(zip, navDocPath: navDocPath, ncxPath: ncxPath);
    final titleByLowerHref = <String, String>{};
    for (final entry in rawTocEntries) {
      titleByLowerHref.putIfAbsent(entry.href.toLowerCase(), () => entry.title);
    }

    final rawBuffer = StringBuffer();
    final chapters = <EpubChapterModel>[];
    final chapterIndexByLowerHref = <String, int>{};
    final imageCollector = EmbeddedImageCollector();

    for (var chIdx = 0; chIdx < spinePaths.length; chIdx++) {
      final path = spinePaths[chIdx];
      chapterIndexByLowerHref[path.toLowerCase()] = chIdx;
      final content = zip.readUtf8(path);
      if (content == null || content.trim().isEmpty) continue;

      final extracted = _extractChapterBlocks(content);
      final chapterTitle =
          titleByLowerHref[path.toLowerCase()] ?? extracted.firstHeading ?? extracted.headTitle ?? 'Chapter ${chapters.length + 1}';

      final actualChapterIndex = chapters.length;
      chapterIndexByLowerHref[path.toLowerCase()] = actualChapterIndex;

      // Collect embedded raster images referenced inside this chapter (`<img src>`, `<image href>`).
      for (final imgRef in _extractChapterImageRefs(content)) {
        final resolved = SafeZipArchive.resolveRelativePath(path, imgRef.src);
        if (resolved == null || !zip.containsPath(resolved)) continue;
        imageCollector.collectFromZip(
          zip,
          zipPath: resolved,
          sourceName: '${locator ?? 'book.epub'}#ch=${actualChapterIndex + 1}&media=$resolved',
          altText: imgRef.alt,
          heading: chapterTitle,
          locationMetadata: {
            'kind': 'epub_image_ocr',
            'chapterIndex': actualChapterIndex,
            'chapterNumber': actualChapterIndex + 1,
            'chapterTitle': chapterTitle,
            'headingPath': chapterTitle,
            if (imgRef.alt != null && imgRef.alt!.isNotEmpty) 'altText': imgRef.alt,
          },
        );
      }

      final blockNodes = <EpubBlockNode>[];
      int? chStart;
      var chEnd = rawBuffer.length;

      for (var bIdx = 0; bIdx < extracted.blocks.length; bIdx++) {
        final b = extracted.blocks[bIdx];
        if (rawBuffer.isNotEmpty) {
          rawBuffer.write('\n\n');
        }
        final start = rawBuffer.length;
        rawBuffer.write(b.text);
        final end = rawBuffer.length;
        chStart ??= start;
        chEnd = end;

        blockNodes.add(
          EpubBlockNode(
            id: 'ch-$actualChapterIndex-p-$bIdx',
            chapterIndex: actualChapterIndex,
            paragraphIndex: bIdx,
            kind: b.kind,
            text: b.text,
            headingLevel: b.headingLevel,
            startOffset: start,
            endOffset: end,
          ),
        );
      }

      if (blockNodes.isNotEmpty) {
        chapters.add(
          EpubChapterModel(
            chapterIndex: actualChapterIndex,
            href: path,
            title: chapterTitle,
            blocks: blockNodes,
            startOffset: chStart ?? rawBuffer.length,
            endOffset: chEnd,
          ),
        );
      }
    }

    // Fallback: collect any manifest raster images not already referenced directly in spine HTML.
    for (final entry in manifest.values) {
      if (entry.mediaType.startsWith('image/') && zip.containsPath(entry.path)) {
        imageCollector.collectFromZip(
          zip,
          zipPath: entry.path,
          sourceName: '${locator ?? 'book.epub'}#${entry.path}',
          heading: title ?? chapters.firstOrNull?.title,
          locationMetadata: {
            'kind': 'epub_image_ocr',
            'chapterIndex': 0,
            'chapterNumber': 1,
            if (chapters.isNotEmpty) 'chapterTitle': chapters.first.title,
          },
        );
      }
    }

    // Build final TOC mapped to extracted chapter indices.
    final toc = <EpubTocItem>[];
    for (final entry in rawTocEntries) {
      final chIdx = chapterIndexByLowerHref[entry.href.toLowerCase()];
      if (chIdx != null && chIdx < chapters.length) {
        toc.add(EpubTocItem(title: entry.title, chapterIndex: chIdx, level: entry.level, href: entry.href));
      }
    }
    if (toc.isEmpty) {
      for (final ch in chapters) {
        toc.add(EpubTocItem(title: ch.title, chapterIndex: ch.chapterIndex, level: 1, href: ch.href));
      }
    }

    final resolvedTitle = title ?? chapters.firstOrNull?.title;
    return EpubBookModel(
      title: resolvedTitle,
      author: author,
      language: language,
      description: description,
      rawText: rawBuffer.toString(),
      chapters: chapters,
      toc: toc,
      embeddedImages: imageCollector.assets,
    );
  }

  static List<({String src, String? alt})> _extractChapterImageRefs(String rawHtml) {
    final refs = <({String src, String? alt})>[];
    final imgPattern = RegExp(r'<img\b([^>]*)/?>', caseSensitive: false);
    final srcAttr = RegExp(r'''src\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    final altAttr = RegExp(r'''alt\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    for (final match in imgPattern.allMatches(rawHtml)) {
      final attrs = match.group(1) ?? '';
      final src = srcAttr.firstMatch(attrs)?.group(1)?.trim();
      if (src == null || src.isEmpty || src.startsWith('data:')) continue;
      final alt = altAttr.firstMatch(attrs)?.group(1)?.trim();
      refs.add((src: src, alt: (alt != null && alt.isNotEmpty) ? _collapseWhitespace(_stripTagsAndDecode(alt)) : null));
    }
    final svgImagePattern = RegExp(r'<image\b([^>]*)/?>', caseSensitive: false);
    final hrefAttr = RegExp(r'''(?:xlink:)?href\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    for (final match in svgImagePattern.allMatches(rawHtml)) {
      final attrs = match.group(1) ?? '';
      final href = hrefAttr.firstMatch(attrs)?.group(1)?.trim();
      if (href == null || href.isEmpty || href.startsWith('data:')) continue;
      refs.add((src: href, alt: null));
    }
    return refs;
  }

  static void _checkDrmEncryption(SafeZipArchive zip, {String? locator}) {
    final encXml = zip.readUtf8('META-INF/encryption.xml');
    if (encXml == null || encXml.trim().isEmpty) return;

    try {
      final doc = XmlDocument.parse(encXml);
      for (final encData in XmlNav.allDescendants(doc.rootElement, 'EncryptedData')) {
        final methodEl = XmlNav.firstDescendant(encData, 'EncryptionMethod');
        final algorithm = (methodEl != null ? XmlNav.attr(methodEl, 'Algorithm') : null)?.toLowerCase() ?? '';
        if (_fontObfuscationAlgorithms.contains(algorithm)) {
          continue;
        }
        final cipherRef = XmlNav.firstDescendant(encData, 'CipherReference');
        final uri = (cipherRef != null ? XmlNav.attr(cipherRef, 'URI') : null)?.toLowerCase() ?? '';
        // Reject if content files or package document are encrypted (DRM).
        if (uri.isEmpty ||
            uri.endsWith('.xhtml') ||
            uri.endsWith('.html') ||
            uri.endsWith('.htm') ||
            uri.endsWith('.xml') ||
            uri.endsWith('.opf')) {
          throw DocumentParseException('EPUB is DRM-encrypted and cannot be indexed.', locator: locator, format: 'epub');
        }
      }
    } on DocumentParseException {
      rethrow;
    } catch (_) {
      throw DocumentParseException(
        'EPUB contains an unreadable encryption manifest and cannot be indexed.',
        locator: locator,
        format: 'epub',
      );
    }
  }

  static String _resolveOpfPath(SafeZipArchive zip, {String? locator}) {
    final containerXml = zip.readUtf8('META-INF/container.xml');
    if (containerXml != null && containerXml.trim().isNotEmpty) {
      try {
        final doc = XmlDocument.parse(containerXml);
        final rootfile = XmlNav.firstDescendant(doc.rootElement, 'rootfile');
        final fullPath = rootfile != null ? XmlNav.attr(rootfile, 'full-path') : null;
        if (fullPath != null && fullPath.trim().isNotEmpty) {
          final norm = SafeZipArchive.normalizeZipPath(fullPath.trim());
          if (norm != null && zip.containsPath(norm)) {
            return norm;
          }
        }
      } catch (_) {
        // Fall back to OPF discovery below.
      }
    }

    for (final path in zip.paths) {
      if (path.toLowerCase().endsWith('.opf')) {
        return path;
      }
    }
    throw DocumentParseException('EPUB archive is missing META-INF/container.xml and OPF package file.', locator: locator, format: 'epub');
  }

  static List<({String title, String href, int level})> _parseTocEntries(
    SafeZipArchive zip, {
    required String? navDocPath,
    required String? ncxPath,
  }) {
    if (navDocPath != null) {
      final navContent = zip.readUtf8(navDocPath);
      if (navContent != null && navContent.trim().isNotEmpty) {
        final navItems = _parseEpub3Nav(navContent, navDocPath: navDocPath);
        if (navItems.isNotEmpty) return navItems;
      }
    }
    if (ncxPath != null) {
      final ncxContent = zip.readUtf8(ncxPath);
      if (ncxContent != null && ncxContent.trim().isNotEmpty) {
        final ncxItems = _parseEpub2Ncx(ncxContent, ncxPath: ncxPath);
        if (ncxItems.isNotEmpty) return ncxItems;
      }
    }
    return const [];
  }

  static List<({String title, String href, int level})> _parseEpub3Nav(String html, {required String navDocPath}) {
    final sanitized = _prepareXmlHtml(html);
    try {
      final doc = XmlDocument.parse(sanitized);
      XmlElement? tocNav;
      for (final nav in XmlNav.allDescendants(doc.rootElement, 'nav')) {
        final epubType = (XmlNav.attr(nav, 'type') ?? '').toLowerCase();
        if (epubType.split(RegExp(r'\s+')).contains('toc')) {
          tocNav = nav;
          break;
        }
        tocNav ??= nav;
      }
      if (tocNav == null) return const [];

      final items = <({String title, String href, int level})>[];
      void walkList(XmlElement container, int depth) {
        for (final child in container.children.whereType<XmlElement>()) {
          final local = child.name.local.toLowerCase();
          if (local == 'ol' || local == 'ul') {
            walkList(child, depth);
          } else if (local == 'li') {
            final link = XmlNav.directChild(child, 'a') ?? XmlNav.firstDescendant(child, 'a');
            if (link != null) {
              final href = XmlNav.attr(link, 'href');
              final label = _collapseWhitespace(link.innerText);
              if (href != null && label.isNotEmpty) {
                final resolved = SafeZipArchive.resolveRelativePath(navDocPath, href);
                if (resolved != null) {
                  items.add((title: label, href: resolved, level: depth.clamp(1, 6)));
                }
              }
            }
            for (final sub in child.children.whereType<XmlElement>()) {
              final subLocal = sub.name.local.toLowerCase();
              if (subLocal == 'ol' || subLocal == 'ul') {
                walkList(sub, depth + 1);
              }
            }
          }
        }
      }

      walkList(tocNav, 1);
      return items;
    } catch (_) {
      return const [];
    }
  }

  static List<({String title, String href, int level})> _parseEpub2Ncx(String ncxXml, {required String ncxPath}) {
    try {
      final doc = XmlDocument.parse(_prepareXmlHtml(ncxXml));
      final navMap = XmlNav.firstDescendant(doc.rootElement, 'navMap');
      if (navMap == null) return const [];
      final items = <({String title, String href, int level})>[];

      void walkPoint(XmlElement el, int depth) {
        for (final np in XmlNav.directChildren(el, 'navPoint')) {
          final labelEl = XmlNav.directChild(np, 'navLabel');
          final textEl = labelEl != null ? XmlNav.firstDescendant(labelEl, 'text') : null;
          final contentEl = XmlNav.directChild(np, 'content');
          final title = _collapseWhitespace(textEl?.innerText ?? '');
          final src = contentEl != null ? XmlNav.attr(contentEl, 'src') : null;
          if (title.isNotEmpty && src != null) {
            final resolved = SafeZipArchive.resolveRelativePath(ncxPath, src);
            if (resolved != null) {
              items.add((title: title, href: resolved, level: depth.clamp(1, 6)));
            }
          }
          walkPoint(np, depth + 1);
        }
      }

      walkPoint(navMap, 1);
      return items;
    } catch (_) {
      return const [];
    }
  }

  static ({String? headTitle, String? firstHeading, List<({EpubBlockKind kind, String text, int? headingLevel})> blocks})
  _extractChapterBlocks(String rawHtml) {
    final sanitized = _prepareXmlHtml(rawHtml);
    try {
      final doc = XmlDocument.parse(sanitized);
      final head = XmlNav.firstDescendant(doc.rootElement, 'head');
      final titleEl = head != null ? XmlNav.firstDescendant(head, 'title') : null;
      final headTitle = _nonEmptyOrNull(_collapseWhitespace(titleEl?.innerText ?? ''));

      final body = XmlNav.firstDescendant(doc.rootElement, 'body') ?? doc.rootElement;
      final blocks = <({EpubBlockKind kind, String text, int? headingLevel})>[];
      String? firstHeading;

      void emitBlock(EpubBlockKind kind, String rawText, {int? headingLevel}) {
        final cleaned = kind == EpubBlockKind.codeBlock ? rawText.trim() : _collapseWhitespace(rawText);
        if (cleaned.isEmpty) return;
        if (kind == EpubBlockKind.heading) {
          firstHeading ??= cleaned;
        }
        blocks.add((kind: kind, text: cleaned, headingLevel: headingLevel));
      }

      void walk(XmlElement element) {
        final local = element.name.local.toLowerCase();
        if (local == 'script' || local == 'style' || local == 'head' || local == 'svg' || local == 'noscript') {
          return;
        }

        final headingMatch = RegExp(r'^h([1-6])$').firstMatch(local);
        if (headingMatch != null) {
          emitBlock(EpubBlockKind.heading, _extractInlineText(element), headingLevel: int.parse(headingMatch.group(1)!));
          return;
        }

        if (local == 'p') {
          emitBlock(EpubBlockKind.paragraph, _extractInlineText(element));
          return;
        }

        if (local == 'img') {
          final alt = _collapseWhitespace(XmlNav.attr(element, 'alt') ?? '');
          if (alt.length >= 3) {
            emitBlock(EpubBlockKind.paragraph, alt);
          }
          return;
        }

        if (local == 'pre') {
          emitBlock(EpubBlockKind.codeBlock, element.innerText);
          return;
        }

        if (local == 'blockquote') {
          final nestedBlocks = element.children.whereType<XmlElement>().any((c) => _isBlockElement(c.name.local.toLowerCase()));
          if (!nestedBlocks) {
            emitBlock(EpubBlockKind.quote, _extractInlineText(element));
            return;
          }
          final quoteParts = <String>[];
          for (final child in element.children.whereType<XmlElement>()) {
            final t = _collapseWhitespace(_extractInlineText(child));
            if (t.isNotEmpty) quoteParts.add(t);
          }
          if (quoteParts.isNotEmpty) {
            emitBlock(EpubBlockKind.quote, quoteParts.join('\n'));
          }
          return;
        }

        if (local == 'li') {
          // Emit leaf list item text without duplicating nested lists.
          final directText = _extractTextExcludingSublists(element);
          if (directText.isNotEmpty) {
            emitBlock(EpubBlockKind.listItem, directText);
          }
          for (final child in element.children.whereType<XmlElement>()) {
            final sub = child.name.local.toLowerCase();
            if (sub == 'ul' || sub == 'ol') {
              walk(child);
            }
          }
          return;
        }

        if (local == 'tr') {
          final cells = <String>[];
          for (final cell in element.children.whereType<XmlElement>()) {
            final cellTag = cell.name.local.toLowerCase();
            if (cellTag == 'td' || cellTag == 'th') {
              final cellText = _collapseWhitespace(_extractInlineText(cell));
              if (cellText.isNotEmpty) cells.add(cellText);
            }
          }
          if (cells.isNotEmpty) {
            emitBlock(EpubBlockKind.tableRow, cells.join(' | '));
          }
          return;
        }

        // Container element (`body`, `section`, `div`, `article`, `ul`, `ol`, `table`, etc.)
        final hasBlockChild = element.children.whereType<XmlElement>().any((c) => _isBlockElement(c.name.local.toLowerCase()));
        if (!hasBlockChild && (local == 'div' || local == 'section' || local == 'article' || local == 'aside' || local == 'figcaption')) {
          emitBlock(EpubBlockKind.paragraph, _extractInlineText(element));
          return;
        }

        for (final child in element.children.whereType<XmlElement>()) {
          walk(child);
        }
      }

      walk(body);
      return (headTitle: headTitle, firstHeading: firstHeading, blocks: blocks);
    } catch (_) {
      return _fallbackHtmlExtract(rawHtml);
    }
  }

  /// Resilient HTML fallback for non-strict EPUB chapters that fail strict XML parsing.
  static ({String? headTitle, String? firstHeading, List<({EpubBlockKind kind, String text, int? headingLevel})> blocks})
  _fallbackHtmlExtract(String rawHtml) {
    final cleaned = rawHtml
        .replaceAll(RegExp(r'<script\b[^>]*>[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style\b[^>]*>[\s\S]*?</style>', caseSensitive: false), ' ');

    final titleMatch = RegExp(r'<title\b[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(cleaned);
    final headTitle = titleMatch != null ? _nonEmptyOrNull(_collapseWhitespace(_stripTagsAndDecode(titleMatch.group(1)!))) : null;

    final bodyMatch = RegExp(r'<body\b[^>]*>([\s\S]*?)</body>', caseSensitive: false).firstMatch(cleaned);
    final bodyHtml = bodyMatch != null ? bodyMatch.group(1)! : cleaned;

    final blocks = <({EpubBlockKind kind, String text, int? headingLevel})>[];
    String? firstHeading;

    final blockPattern = RegExp(r'<(h[1-6]|p|li|blockquote|pre|tr)\b[^>]*>([\s\S]*?)</\1>', caseSensitive: false);
    for (final match in blockPattern.allMatches(bodyHtml)) {
      final tag = match.group(1)!.toLowerCase();
      final inner = _stripTagsAndDecode(match.group(2)!);
      final text = tag == 'pre' ? inner.trim() : _collapseWhitespace(inner);
      if (text.isEmpty) continue;

      if (tag.startsWith('h') && tag.length == 2) {
        final lvl = int.tryParse(tag.substring(1));
        firstHeading ??= text;
        blocks.add((kind: EpubBlockKind.heading, text: text, headingLevel: lvl));
      } else if (tag == 'li') {
        blocks.add((kind: EpubBlockKind.listItem, text: text, headingLevel: null));
      } else if (tag == 'blockquote') {
        blocks.add((kind: EpubBlockKind.quote, text: text, headingLevel: null));
      } else if (tag == 'pre') {
        blocks.add((kind: EpubBlockKind.codeBlock, text: text, headingLevel: null));
      } else if (tag == 'tr') {
        blocks.add((kind: EpubBlockKind.tableRow, text: text, headingLevel: null));
      } else {
        blocks.add((kind: EpubBlockKind.paragraph, text: text, headingLevel: null));
      }
    }

    if (blocks.isEmpty) {
      final fallbackText = _collapseWhitespace(_stripTagsAndDecode(bodyHtml));
      if (fallbackText.isNotEmpty) {
        blocks.add((kind: EpubBlockKind.paragraph, text: fallbackText, headingLevel: null));
      }
    }

    return (headTitle: headTitle, firstHeading: firstHeading, blocks: blocks);
  }

  static String _extractInlineText(XmlNode node) {
    final buf = StringBuffer();
    void visit(XmlNode current) {
      if (current is XmlText) {
        buf.write(current.value);
      } else if (current is XmlCDATA) {
        buf.write(current.value);
      } else if (current is XmlElement) {
        final local = current.name.local.toLowerCase();
        if (local == 'script' || local == 'style') return;
        if (local == 'br') {
          buf.write('\n');
          return;
        }
        if (local == 'img') {
          final alt = (XmlNav.attr(current, 'alt') ?? '').trim();
          if (alt.length >= 3) {
            if (buf.isNotEmpty) buf.write(' ');
            buf.write(alt);
            buf.write(' ');
          }
          return;
        }
        for (final child in current.children) {
          visit(child);
        }
      }
    }

    visit(node);
    return buf.toString();
  }

  static String _extractTextExcludingSublists(XmlElement liElement) {
    final buf = StringBuffer();
    for (final child in liElement.children) {
      if (child is XmlElement) {
        final local = child.name.local.toLowerCase();
        if (local == 'ul' || local == 'ol') continue;
        buf.write(_extractInlineText(child));
      } else {
        buf.write(_extractInlineText(child));
      }
    }
    return _collapseWhitespace(buf.toString());
  }

  static bool _isBlockElement(String tag) => const {
    'h1',
    'h2',
    'h3',
    'h4',
    'h5',
    'h6',
    'p',
    'div',
    'section',
    'article',
    'aside',
    'blockquote',
    'pre',
    'ul',
    'ol',
    'li',
    'table',
    'thead',
    'tbody',
    'tfoot',
    'tr',
    'figure',
    'figcaption',
  }.contains(tag);

  static String _prepareXmlHtml(String input) {
    // Strip DOCTYPE declarations and replace common HTML named entities with Unicode.
    var out = input.replaceAll(RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false), '');
    out = out.replaceAllMapped(RegExp(r'&([a-zA-Z]+);'), (m) {
      final name = m.group(1)!;
      if (name == 'amp' || name == 'lt' || name == 'gt' || name == 'quot' || name == 'apos') {
        return m.group(0)!;
      }
      return _htmlNamedEntities[name] ?? ' ';
    });
    return out;
  }

  static String _stripTagsAndDecode(String html) {
    final withoutTags = html.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').replaceAll(RegExp(r'<[^>]+>'), ' ');
    return withoutTags
        .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
          final cp = int.tryParse(m.group(1)!, radix: 16);
          return cp != null ? String.fromCharCode(cp) : ' ';
        })
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
          final cp = int.tryParse(m.group(1)!);
          return cp != null ? String.fromCharCode(cp) : ' ';
        })
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAllMapped(RegExp(r'&([a-zA-Z]+);'), (m) {
          final name = m.group(1)!;
          if (name == 'amp') return '&';
          return _htmlNamedEntities[name] ?? ' ';
        });
  }

  static bool _isHtmlContentMediaType(String mediaType, String path) {
    if (mediaType == 'application/xhtml+xml' || mediaType == 'text/html' || mediaType == 'application/xml') {
      return true;
    }
    final lower = path.toLowerCase();
    return lower.endsWith('.xhtml') || lower.endsWith('.html') || lower.endsWith('.htm');
  }

  static String _collapseWhitespace(String input) => input.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String? _nonEmptyOrNull(String value) => value.isEmpty ? null : value;

  static String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0 || dot == fileName.length - 1) return '';
    return fileName.substring(dot + 1).toLowerCase();
  }
}
