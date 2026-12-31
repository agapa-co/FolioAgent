import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:path/path.dart' as p;

/// Lightweight binary magic-header inspector for `.litertlm` model bundles.
///
/// Reads only the leading header bytes before `litert_lm` native runtime touches
/// the file. Rejects HTML error pages, GGUF binaries, ONNX models, truncated
/// files, and malformed payloads with [ModelCompatibilityException].
class LiteRtLmInspector {
  static const int _minHeaderBytes = 16;

  /// Default upper context ceiling for `.litertlm` bundles (since `.litertlm`
  /// magic headers do not carry a GGUF context KV, while modern Gemma/Qwen
  /// LiteRT-LM models support 8K–32K+ context when RAM permits).
  static const int defaultMaxContextLength = 32768;

  /// Canonical 8-byte ASCII magic header at byte offset 0 of `.litertlm` files.
  static const List<int> magicBytes = <int>[0x4C, 0x49, 0x54, 0x45, 0x52, 0x54, 0x4C, 0x4D]; // 'LITERTLM'

  static final RegExp _quantPattern = RegExp(
    r'(?:^|[._\-])(INT4|INT8|Q4_K_M|Q4_K_S|Q4_0|Q8_0|Q4|Q8|FP16|F16|BF16|F32|FP32)(?:[._\-]|$)',
    caseSensitive: false,
  );
  static final RegExp _sizePattern = RegExp(r'(?:^|[._\-])(\d+(?:\.\d+)?[BM])(?:[._\-]|$)', caseSensitive: false);

  const LiteRtLmInspector();

  /// Inspects a `.litertlm` file on disk without loading weights into memory.
  Future<GgufModelMetadata> inspectFile(File file, {String? fileName}) async {
    final effectiveName = (fileName != null && fileName.trim().isNotEmpty) ? fileName.trim() : p.basename(file.path);
    if (!await file.exists()) {
      throw ModelCompatibilityException('Model file does not exist at "${file.path}".');
    }
    final fileSize = await file.length();
    if (fileSize < _minHeaderBytes) {
      throw ModelCompatibilityException('File "$effectiveName" is too small ($fileSize bytes) to be a valid LiteRT-LM model.');
    }

    final raf = await file.open();
    try {
      final headerLen = fileSize < 64 ? fileSize : 64;
      final bytes = await raf.read(headerLen);
      return await inspectBytes(bytes, fileName: effectiveName, totalFileSizeBytes: fileSize);
    } on ModelCompatibilityException {
      rethrow;
    } catch (e) {
      throw ModelCompatibilityException('Failed to inspect LiteRT-LM header for "$effectiveName": $e');
    } finally {
      await raf.close();
    }
  }

  /// Inspects a `.litertlm` file referenced by [locator] (native path or Android SAF URI)
  /// directly in place without copying the file into app storage.
  Future<GgufModelMetadata> inspectLocator(
    DocumentLocator locator,
    IFileSystemAdapter fileSystem, {
    String? fileName,
    int? knownSizeBytes,
  }) async {
    final effectiveName = (fileName != null && fileName.trim().isNotEmpty) ? fileName.trim() : locator.displayLabel;
    if (locator.isNativePath) {
      final file = File(locator.rawValue);
      if (await file.exists()) {
        return inspectFile(file, fileName: effectiveName);
      }
    }

    final meta = knownSizeBytes != null && knownSizeBytes > 0 ? null : await fileSystem.getFileMetadata(locator);
    final fileSize = knownSizeBytes ?? meta?.fileSize ?? 0;

    final builder = BytesBuilder(copy: false);
    await for (final chunk in fileSystem.openReadStream(locator)) {
      final needed = 64 - builder.length;
      if (needed <= 0) break;
      if (chunk.length <= needed) {
        builder.add(chunk);
      } else {
        builder.add(chunk.sublist(0, needed));
        break;
      }
    }
    final header = builder.takeBytes();
    final effectiveSize = fileSize > 0 ? fileSize : header.length;
    return inspectBytes(header, fileName: effectiveName, totalFileSizeBytes: effectiveSize);
  }

  /// Inspects `.litertlm` header bytes directly in memory.
  Future<GgufModelMetadata> inspectBytes(Uint8List bytes, {String fileName = 'model.litertlm', int? totalFileSizeBytes}) async {
    final effectiveSize = totalFileSizeBytes ?? bytes.length;
    if (bytes.length < _minHeaderBytes) {
      throw ModelCompatibilityException('File "$fileName" is too small (${bytes.length} bytes) to be a valid LiteRT-LM model.');
    }

    final hasMagic = _matchesMagic(bytes, magicBytes);
    if (!hasMagic) {
      final sampleLen = bytes.length < 32 ? bytes.length : 32;
      final ascii = latin1.decode(bytes.sublist(0, sampleLen), allowInvalid: true).trimLeft().toLowerCase();
      if (ascii.startsWith('<!doctype') || ascii.startsWith('<html')) {
        throw const ModelCompatibilityException(
          'Downloaded file is an HTML page instead of a LiteRT-LM binary. Check the download URL or repository access.',
        );
      }
      if (_matchesMagic(bytes, const [0x47, 0x47, 0x55, 0x46])) {
        throw const ModelCompatibilityException(
          'This file is a GGUF model, not a LiteRT-LM (.litertlm) model. Import it with a .gguf extension.',
        );
      }
      if (fileName.toLowerCase().endsWith('.onnx')) {
        throw const ModelCompatibilityException(
          'This file is an ONNX model, not a LiteRT-LM Chat LLM. Import ONNX models under the Embedding or Reranker tab.',
        );
      }
      throw ModelCompatibilityException('File "$fileName" is not a valid LiteRT-LM model (missing LITERTLM magic header).');
    }

    final stem = p.basenameWithoutExtension(fileName);
    final quantization = _inferQuantization(stem) ?? GgufFileType.inferFromFileName(stem) ?? 'Unknown';
    final sizeLabel = _sizePattern.firstMatch(stem)?.group(1)?.toUpperCase();
    final architecture = _inferArchitecture(stem);

    return GgufModelMetadata(
      ggufVersion: 0,
      tensorCount: 0,
      kvCount: 0,
      architecture: architecture,
      modelName: stem.isEmpty ? fileName : stem,
      quantization: quantization,
      fileSizeBytes: effectiveSize,
      maxContextLength: defaultMaxContextLength,
      sizeLabel: sizeLabel,
      hasChatTemplate: true,
    );
  }

  static bool _matchesMagic(Uint8List bytes, List<int> magic) {
    if (bytes.length < magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  static String? _inferQuantization(String stem) {
    final raw = _quantPattern.firstMatch(stem)?.group(1)?.toUpperCase();
    if (raw == null) return null;
    return switch (raw) {
      'Q4' => 'INT4',
      'Q8' => 'INT8',
      'FP16' => 'F16',
      'FP32' => 'F32',
      _ => raw,
    };
  }

  static String _inferArchitecture(String stem) {
    final lower = stem.toLowerCase();
    if (lower.contains('gemma')) return 'gemma';
    if (lower.contains('qwen')) return 'qwen';
    if (lower.contains('llama')) return 'llama';
    if (lower.contains('phi')) return 'phi';
    if (lower.contains('deepseek')) return 'deepseek';
    if (lower.contains('mistral')) return 'mistral';
    return 'litertlm';
  }
}
