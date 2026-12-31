import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/platform/i_document_renderer.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_rust/folio_rust.dart';

/// Pure-Dart visual region detector and spatial deduplicator for mixed-content
/// PDF pages (pages combining selectable native text with embedded images,
/// diagrams, charts, screenshots, or scanned regions).
abstract final class PdfVisualRegionDetector {
  /// Minimum normalized width of a non-text visual region worth OCR'ing.
  static const double minRegionWidth = 0.06;

  /// Minimum normalized height of a non-text visual region worth OCR'ing.
  static const double minRegionHeight = 0.04;

  /// Minimum normalized area (`w * h`) of a non-text visual region worth OCR'ing.
  static const double minRegionArea = 0.006;

  /// Maximum distinct visual crops OCR'd individually per page before falling
  /// back to a single full-page masked OCR pass.
  static const int maxRegionsPerPage = 6;

  /// Detects normalized `[0..1]` visual regions on [thumbnail] that lie outside
  /// [nativeTextRects] (e.g. embedded photos, charts, screenshots, or scanned
  /// pages carrying a selectable header/footer).
  ///
  /// Returns an empty list on pure-text pages (ignoring thin divider lines and
  /// tiny bullet/icon artifacts).
  static List<OcrBoundingBox> detectNonTextRegions(RenderedPageBitmap thumbnail, {required List<RenderedTextRect> nativeTextRects}) {
    final w = thumbnail.width;
    final h = thumbnail.height;
    final pixels = thumbnail.bgraPixels;
    if (w < 8 || h < 8 || pixels.length < w * h * 4) return const [];

    // Native Rust visual region detection fast-path.
    final native = FolioRustEngine.tryLoad();
    if (native != null) {
      try {
        final rustRegions = FolioRustVision(native).detectNonTextRegions(
          pixels,
          width: w,
          height: h,
          nativeTextRects: [for (final r in nativeTextRects) RustTextRect(left: r.left, top: r.top, right: r.right, bottom: r.bottom)],
        );
        return [for (final r in rustRegions) OcrBoundingBox(x: r.x, y: r.y, width: r.width, height: r.height)];
      } catch (_) {}
    }

    final bg = _estimateBackgroundBgr(pixels, w, h);

    // Build a pixel mask covering all native selectable text boxes (with small padding).
    final masked = Uint8List(w * h);
    final padX = math.max(2, (w * 0.012).round());
    final padY = math.max(2, (h * 0.010).round());
    for (final rect in nativeTextRects) {
      final x0 = ((rect.left * w).floor() - padX).clamp(0, w);
      final y0 = ((rect.top * h).floor() - padY).clamp(0, h);
      final x1 = ((rect.right * w).ceil() + padX).clamp(0, w);
      final y1 = ((rect.bottom * h).ceil() + padY).clamp(0, h);
      if (x1 <= x0 || y1 <= y0) continue;
      for (var y = y0; y < y1; y++) {
        final row = y * w;
        masked.fillRange(row + x0, row + x1, 1);
      }
    }

    // Evaluate ink density on a coarse grid to suppress single-pixel noise/rules.
    final cellSize = math.max(4, math.min(w, h) ~/ 48);
    final cols = (w + cellSize - 1) ~/ cellSize;
    final rows = (h + cellSize - 1) ~/ cellSize;
    final activeGrid = Uint8List(cols * rows);

    for (var gy = 0; gy < rows; gy++) {
      final py0 = gy * cellSize;
      final py1 = math.min(h, py0 + cellSize);
      for (var gx = 0; gx < cols; gx++) {
        final px0 = gx * cellSize;
        final px1 = math.min(w, px0 + cellSize);
        var unmaskedPixels = 0;
        var inkPixels = 0;
        for (var y = py0; y < py1; y++) {
          final maskRow = y * w;
          final pixRow = maskRow * 4;
          for (var x = px0; x < px1; x++) {
            if (masked[maskRow + x] != 0) continue;
            unmaskedPixels += 1;
            final p = pixRow + x * 4;
            final diff = (pixels[p] - bg.b).abs() + (pixels[p + 1] - bg.g).abs() + (pixels[p + 2] - bg.r).abs();
            if (diff > 45) {
              inkPixels += 1;
            }
          }
        }
        // Require at least 12% ink within the unmasked cell (filters out 1px rules/borders).
        if (unmaskedPixels >= 4 && inkPixels * 100 >= unmaskedPixels * 12) {
          activeGrid[gy * cols + gx] = 1;
        }
      }
    }

    // 8-connected component labeling with 1-cell dilation gap bridging.
    final visited = Uint8List(cols * rows);
    final rawBoxes = <({int minGx, int minGy, int maxGx, int maxGy, int activeCells})>[];
    final queue = <int>[];

    for (var gy = 0; gy < rows; gy++) {
      for (var gx = 0; gx < cols; gx++) {
        final start = gy * cols + gx;
        if (activeGrid[start] == 0 || visited[start] != 0) continue;
        visited[start] = 1;
        queue.clear();
        queue.add(start);

        var minGx = gx;
        var maxGx = gx;
        var minGy = gy;
        var maxGy = gy;
        var activeCells = 0;
        var head = 0;

        while (head < queue.length) {
          final idx = queue[head++];
          activeCells += 1;
          final cx = idx % cols;
          final cy = idx ~/ cols;
          if (cx < minGx) minGx = cx;
          if (cx > maxGx) maxGx = cx;
          if (cy < minGy) minGy = cy;
          if (cy > maxGy) maxGy = cy;

          for (var dy = -2; dy <= 2; dy++) {
            final ny = cy + dy;
            if (ny < 0 || ny >= rows) continue;
            for (var dx = -2; dx <= 2; dx++) {
              final nx = cx + dx;
              if (nx < 0 || nx >= cols) continue;
              final nIdx = ny * cols + nx;
              if (activeGrid[nIdx] != 0 && visited[nIdx] == 0) {
                visited[nIdx] = 1;
                queue.add(nIdx);
              }
            }
          }
        }

        // Ignore ultra-thin horizontal/vertical decorative lines.
        final cellW = maxGx - minGx + 1;
        final cellH = maxGy - minGy + 1;
        if (cellW <= 1 || cellH <= 1) continue;
        final aspect = math.max(cellW / cellH, cellH / cellW);
        if (aspect > 24.0 && activeCells < math.max(cellW, cellH) * 2) continue;

        rawBoxes.add((minGx: minGx, minGy: minGy, maxGx: maxGx, maxGy: maxGy, activeCells: activeCells));
      }
    }

    if (rawBoxes.isEmpty) return const [];

    final regions = <OcrBoundingBox>[];
    for (final b in rawBoxes) {
      final left = ((b.minGx * cellSize) / w).clamp(0.0, 1.0);
      final top = ((b.minGy * cellSize) / h).clamp(0.0, 1.0);
      final right = (math.min(w, (b.maxGx + 1) * cellSize) / w).clamp(0.0, 1.0);
      final bottom = (math.min(h, (b.maxGy + 1) * cellSize) / h).clamp(0.0, 1.0);
      final nw = right - left;
      final nh = bottom - top;
      if (nw < minRegionWidth || nh < minRegionHeight || (nw * nh) < minRegionArea) {
        continue;
      }
      regions.add(OcrBoundingBox(x: left, y: top, width: nw, height: nh));
    }

    if (regions.isEmpty) return const [];
    final merged = _mergeOverlappingBoxes(regions);
    merged.sort((a, b) {
      final dy = a.y.compareTo(b.y);
      return dy != 0 ? dy : a.x.compareTo(b.x);
    });
    return merged;
  }

  /// Extracts a BGRA8888 crop of [fullBitmap] around [region] (with a small margin),
  /// painting background color over any [nativeTextRects] intersecting the crop so
  /// OCR focuses strictly on visual image content.
  static ({RenderedPageBitmap cropBitmap, OcrBoundingBox effectiveRegion}) maskNativeTextAndCrop(
    RenderedPageBitmap fullBitmap, {
    required List<RenderedTextRect> nativeTextRects,
    required OcrBoundingBox region,
  }) {
    final w = fullBitmap.width;
    final h = fullBitmap.height;
    final src = fullBitmap.bgraPixels;

    // Native Rust native-text masking and crop fast-path.
    final native = FolioRustEngine.tryLoad();
    if (native != null && w > 0 && h > 0 && src.length >= w * h * 4) {
      try {
        final res = FolioRustVision(native).maskNativeTextAndCrop(
          src,
          width: w,
          height: h,
          nativeTextRects: [for (final r in nativeTextRects) RustTextRect(left: r.left, top: r.top, right: r.right, bottom: r.bottom)],
          region: RustNormalizedBox(x: region.x, y: region.y, width: region.width, height: region.height),
        );
        return (
          cropBitmap: RenderedPageBitmap(pageNumber: fullBitmap.pageNumber, width: res.width, height: res.height, bgraPixels: res.cropBgra),
          effectiveRegion: OcrBoundingBox(
            x: res.effectiveRegion.x,
            y: res.effectiveRegion.y,
            width: res.effectiveRegion.width,
            height: res.effectiveRegion.height,
          ),
        );
      } catch (_) {}
    }

    final bg = _estimateBackgroundBgr(src, w, h);

    const margin = 0.012;
    final rx0 = (region.x - margin).clamp(0.0, 1.0);
    final ry0 = (region.y - margin).clamp(0.0, 1.0);
    final rx1 = (region.right + margin).clamp(0.0, 1.0);
    final ry1 = (region.bottom + margin).clamp(0.0, 1.0);

    final x0 = (rx0 * w).floor().clamp(0, w - 1);
    final y0 = (ry0 * h).floor().clamp(0, h - 1);
    final x1 = (rx1 * w).ceil().clamp(x0 + 1, w);
    final y1 = (ry1 * h).ceil().clamp(y0 + 1, h);
    final cw = x1 - x0;
    final ch = y1 - y0;

    final out = Uint8List(cw * ch * 4);
    for (var cy = 0; cy < ch; cy++) {
      final srcOffset = ((y0 + cy) * w + x0) * 4;
      final dstOffset = cy * cw * 4;
      out.setRange(dstOffset, dstOffset + cw * 4, src, srcOffset);
    }

    // Mask out overlapping native text rectangles with page background color.
    final padX = math.max(2, (w * 0.004).round());
    final padY = math.max(2, (h * 0.004).round());
    for (final rect in nativeTextRects) {
      final mx0 = ((rect.left * w).floor() - padX).clamp(x0, x1) - x0;
      final my0 = ((rect.top * h).floor() - padY).clamp(y0, y1) - y0;
      final mx1 = ((rect.right * w).ceil() + padX).clamp(x0, x1) - x0;
      final my1 = ((rect.bottom * h).ceil() + padY).clamp(y0, y1) - y0;
      if (mx1 <= mx0 || my1 <= my0) continue;
      for (var y = my0; y < my1; y++) {
        final row = y * cw * 4;
        for (var x = mx0; x < mx1; x++) {
          final p = row + x * 4;
          out[p] = bg.b;
          out[p + 1] = bg.g;
          out[p + 2] = bg.r;
          out[p + 3] = 255;
        }
      }
    }

    final effectiveRegion = OcrBoundingBox(x: x0 / w, y: y0 / h, width: cw / w, height: ch / h);
    return (
      cropBitmap: RenderedPageBitmap(pageNumber: fullBitmap.pageNumber, width: cw, height: ch, bgraPixels: out),
      effectiveRegion: effectiveRegion,
    );
  }

  /// Remaps OCR bounding boxes produced on [cropRegion] back into full-page `[0..1]` coordinates.
  static OcrResult remapOcrResultToFullPage(
    OcrResult cropResult, {
    required OcrBoundingBox cropRegion,
    required int fullPageWidth,
    required int fullPageHeight,
  }) {
    OcrBoundingBox remapBox(OcrBoundingBox box) {
      final nx = (cropRegion.x + box.x * cropRegion.width).clamp(0.0, 1.0);
      final ny = (cropRegion.y + box.y * cropRegion.height).clamp(0.0, 1.0);
      final nw = (box.width * cropRegion.width).clamp(0.0, 1.0 - nx);
      final nh = (box.height * cropRegion.height).clamp(0.0, 1.0 - ny);
      return OcrBoundingBox(x: nx, y: ny, width: nw, height: nh);
    }

    final remappedBlocks = <OcrTextBlock>[
      for (final block in cropResult.blocks)
        OcrTextBlock(
          text: block.text,
          boundingBox: remapBox(block.boundingBox),
          words: [
            for (final word in block.words)
              OcrWordBox(text: word.text, boundingBox: remapBox(word.boundingBox), confidence: word.confidence),
          ],
          confidence: block.confidence,
          role: block.role,
        ),
    ];

    return OcrResult(
      fullText: cropResult.fullText,
      blocks: remappedBlocks,
      imageWidth: fullPageWidth,
      imageHeight: fullPageHeight,
      languageCode: cropResult.languageCode,
      engineName: cropResult.engineName,
      elapsed: cropResult.elapsed,
    );
  }

  /// Filters out OCR blocks that duplicate text already present in [nativePageText]
  /// (checked via normalized token overlap and spatial intersection against [nativeTextRects]).
  static List<OcrTextBlock> deduplicateOcrBlocks(
    List<OcrTextBlock> ocrBlocks, {
    required List<RenderedTextRect> nativeTextRects,
    required String nativePageText,
  }) {
    if (ocrBlocks.isEmpty) return const [];
    final normalizedNative = _normalizeForDedup(nativePageText);
    if (normalizedNative.isEmpty) return ocrBlocks;

    final nativeTokens = _tokenize(normalizedNative);
    final kept = <OcrTextBlock>[];

    for (final block in ocrBlocks) {
      final normBlock = _normalizeForDedup(block.text);
      if (normBlock.isEmpty) continue;

      // Exact/substring match against native page text when spatially overlapping native text.
      final overlapRatio = _maxBoxOverlapRatio(block.boundingBox, nativeTextRects);
      if (normalizedNative.contains(normBlock)) {
        if (nativeTextRects.isEmpty || overlapRatio >= 0.25 || normBlock.length >= 12) {
          continue;
        }
      }

      // High token overlap + spatial overlap indicates OCR re-read native text.
      if (overlapRatio >= 0.45 && nativeTokens.isNotEmpty) {
        final blockTokens = _tokenize(normBlock);
        if (blockTokens.isNotEmpty) {
          final matched = blockTokens.where(nativeTokens.contains).length;
          if (matched / blockTokens.length >= 0.75) {
            continue;
          }
        }
      }

      kept.add(block);
    }

    return kept;
  }

  static List<OcrBoundingBox> _mergeOverlappingBoxes(List<OcrBoundingBox> boxes) {
    final result = List<OcrBoundingBox>.of(boxes);
    var mergedAny = true;
    while (mergedAny) {
      mergedAny = false;
      for (var i = 0; i < result.length; i++) {
        for (var j = i + 1; j < result.length; j++) {
          if (_boxesNearOrOverlap(result[i], result[j], margin: 0.02)) {
            result[i] = result[i].union(result[j]);
            result.removeAt(j);
            mergedAny = true;
            break;
          }
        }
        if (mergedAny) break;
      }
    }
    return result;
  }

  static bool _boxesNearOrOverlap(OcrBoundingBox a, OcrBoundingBox b, {double margin = 0.0}) {
    return a.x - margin <= b.right && a.right + margin >= b.x && a.y - margin <= b.bottom && a.bottom + margin >= b.y;
  }

  static double _maxBoxOverlapRatio(OcrBoundingBox box, List<RenderedTextRect> nativeRects) {
    if (nativeRects.isEmpty || box.isEmpty) return 0.0;
    final boxArea = box.width * box.height;
    if (boxArea <= 0) return 0.0;
    var coveredArea = 0.0;
    for (final rect in nativeRects) {
      final ix0 = math.max(box.x, rect.left);
      final iy0 = math.max(box.y, rect.top);
      final ix1 = math.min(box.right, rect.right);
      final iy1 = math.min(box.bottom, rect.bottom);
      if (ix1 > ix0 && iy1 > iy0) {
        coveredArea += (ix1 - ix0) * (iy1 - iy0);
      }
    }
    return (coveredArea / boxArea).clamp(0.0, 1.0);
  }

  static ({int b, int g, int r}) _estimateBackgroundBgr(Uint8List bgra, int w, int h) {
    // Sample 16 border pixels and take median channel values so dark/colored slides work cleanly too.
    final bs = <int>[];
    final gs = <int>[];
    final rs = <int>[];
    void sample(int x, int y) {
      final p = (y * w + x) * 4;
      if (p + 3 >= bgra.length) return;
      bs.add(bgra[p]);
      gs.add(bgra[p + 1]);
      rs.add(bgra[p + 2]);
    }

    final stepX = math.max(1, w ~/ 4);
    final stepY = math.max(1, h ~/ 4);
    for (var x = 0; x < w; x += stepX) {
      sample(x, 0);
      sample(x, h - 1);
    }
    for (var y = 0; y < h; y += stepY) {
      sample(0, y);
      sample(w - 1, y);
    }
    if (bs.isEmpty) return (b: 255, g: 255, r: 255);
    bs.sort();
    gs.sort();
    rs.sort();
    final mid = bs.length ~/ 2;
    return (b: bs[mid], g: gs[mid], r: rs[mid]);
  }

  static String _normalizeForDedup(String text) {
    return text.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static Set<String> _tokenize(String normalized) {
    return normalized.split(RegExp(r'[\s\p{P}]+', unicode: true)).where((t) => t.isNotEmpty).toSet();
  }
}
