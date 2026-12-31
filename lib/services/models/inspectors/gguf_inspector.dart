import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/gguf_metadata.dart';
import 'package:folio_agent/domain/models/model_reasoning_profile.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/platform/apple/apple_security_scoped_adapter.dart';
import 'package:path/path.dart' as p;

/// Lightweight, bounded binary GGUF v2/v3 header & KV metadata inspector.
///
/// Reads ONLY the GGUF header and metadata key-value pairs before `llama.cpp`
/// ever touches the file, skipping bulky tokenizer arrays via seek rather than
/// buffering them into Dart heap memory. Rejects HTML error pages, ONNX files,
/// truncated headers, and malformed GGUF payloads with [ModelCompatibilityException].
class GgufInspector {
  static const int _minHeaderBytes = 24;
  static const int _maxKvCount = 65536;
  static const int _maxSingleStringBytes = 1024 * 1024; // 1 MiB safety cap per string
  static const int _maxArrayElements = 2 * 1024 * 1024; // Tokenizer vocabs can exceed 256k tokens

  /// Maximum nested-array depth tolerated while skipping metadata (stack-overflow guard).
  static const int maxArrayNestingDepth = 8;

  // GGUF metadata value type IDs (https://github.com/ggml-org/ggml/blob/master/docs/gguf.md).
  static const int _typeUint8 = 0;
  static const int _typeInt8 = 1;
  static const int _typeUint16 = 2;
  static const int _typeInt16 = 3;
  static const int _typeUint32 = 4;
  static const int _typeInt32 = 5;
  static const int _typeFloat32 = 6;
  static const int _typeBool = 7;
  static const int _typeString = 8;
  static const int _typeArray = 9;
  static const int _typeUint64 = 10;
  static const int _typeInt64 = 11;
  static const int _typeFloat64 = 12;

  const GgufInspector();

  /// Inspects a GGUF file on disk without loading tensor weights into memory.
  Future<GgufModelMetadata> inspectFile(File file) async {
    if (!await file.exists()) {
      throw ModelCompatibilityException('Model file does not exist at "${file.path}".');
    }
    final fileSize = await file.length();
    if (fileSize < _minHeaderBytes) {
      throw ModelCompatibilityException('File "${p.basename(file.path)}" is too small ($fileSize bytes) to be a valid GGUF model.');
    }

    final raf = await file.open();
    try {
      final reader = _RafReader(raf, fileSize);
      return await _parse(reader, fileName: p.basename(file.path), fileSizeBytes: fileSize);
    } on ModelCompatibilityException {
      rethrow;
    } catch (e) {
      throw ModelCompatibilityException('Failed to parse GGUF header for "${p.basename(file.path)}": $e');
    } finally {
      await raf.close();
    }
  }

  /// Inspects a GGUF file referenced by [locator] (native path or Android SAF URI)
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
        return inspectFile(file);
      }
    }

    final meta = knownSizeBytes != null && knownSizeBytes > 0 ? null : await fileSystem.getFileMetadata(locator);
    final fileSize = knownSizeBytes ?? meta?.fileSize ?? 0;

    if ((fileSystem is AndroidSafFileSystemAdapter && locator.isAndroidSaf) ||
        (fileSystem is AppleSecurityScopedFileSystemAdapter && locator.isAppleSecurityScoped)) {
      if (fileSize < _minHeaderBytes) {
        throw ModelCompatibilityException('File "$effectiveName" is too small ($fileSize bytes) to be a valid GGUF model.');
      }
      try {
        final reader = _RangeReader(
          totalLength: fileSize,
          readRange: (offset, length) => fileSystem is AndroidSafFileSystemAdapter
              ? fileSystem.readChunkAt(locator, offset: offset, length: length)
              : (fileSystem as AppleSecurityScopedFileSystemAdapter).readChunkAt(locator, offset: offset, length: length),
        );
        return await _parse(reader, fileName: effectiveName, fileSizeBytes: fileSize);
      } on ModelCompatibilityException {
        rethrow;
      } catch (e) {
        throw ModelCompatibilityException('Failed to parse GGUF header for "$effectiveName": $e');
      }
    }

    // Fallback for in-memory/test IFileSystemAdapters: read bounded header prefix from stream.
    const maxHeaderProbeBytes = 16 * 1024 * 1024;
    final builder = BytesBuilder(copy: false);
    var totalRead = 0;
    await for (final chunk in fileSystem.openReadStream(locator)) {
      final remainingBudget = maxHeaderProbeBytes - totalRead;
      if (remainingBudget <= 0) break;
      if (chunk.length <= remainingBudget) {
        builder.add(chunk);
        totalRead += chunk.length;
      } else {
        builder.add(chunk.sublist(0, remainingBudget));
        totalRead += remainingBudget;
        break;
      }
    }
    final bytes = builder.takeBytes();
    final effectiveSize = fileSize > 0 ? fileSize : bytes.length;
    return inspectBytes(bytes, fileName: effectiveName, totalFileSizeBytes: effectiveSize);
  }

  /// Inspects GGUF header bytes directly in memory (useful for unit tests and
  /// validating streaming downloads).
  Future<GgufModelMetadata> inspectBytes(Uint8List bytes, {String fileName = 'model.gguf', int? totalFileSizeBytes}) async {
    final effectiveSize = totalFileSizeBytes ?? bytes.length;
    if (bytes.length < _minHeaderBytes) {
      throw ModelCompatibilityException('File "$fileName" is too small (${bytes.length} bytes) to be a valid GGUF model.');
    }
    try {
      final reader = _MemoryReader(bytes);
      return await _parse(reader, fileName: fileName, fileSizeBytes: effectiveSize);
    } on ModelCompatibilityException {
      rethrow;
    } catch (e) {
      throw ModelCompatibilityException('Failed to parse GGUF header for "$fileName": $e');
    }
  }

  Future<GgufModelMetadata> _parse(_BinaryReader reader, {required String fileName, required int fileSizeBytes}) async {
    final magic = await reader.readExact(4);
    final isGguf = magic[0] == 0x47 && magic[1] == 0x47 && magic[2] == 0x55 && magic[3] == 0x46; // 'GGUF'
    if (!isGguf) {
      // Detect common mistaken files so users get actionable error messages.
      final probeLen = reader.length < 32 ? reader.length - 4 : 28;
      final rest = probeLen > 0 ? await reader.readExact(probeLen) : Uint8List(0);
      final sample = Uint8List(magic.length + rest.length)
        ..setAll(0, magic)
        ..setAll(magic.length, rest);
      final ascii = latin1.decode(sample, allowInvalid: true).trimLeft().toLowerCase();
      if (ascii.startsWith('<!doctype') || ascii.startsWith('<html')) {
        throw const ModelCompatibilityException(
          'Downloaded file is an HTML page instead of a GGUF binary. Check the download URL or repository access.',
        );
      }
      if (fileName.toLowerCase().endsWith('.onnx')) {
        throw const ModelCompatibilityException(
          'This file is an ONNX model, not a GGUF Chat LLM. Import ONNX models under the Embedding or Reranker tab.',
        );
      }
      throw ModelCompatibilityException('File "$fileName" is not a valid GGUF model (missing GGUF magic header).');
    }

    final version = await reader.readUint32();
    if (version < 2 || version > 3) {
      throw ModelCompatibilityException('Unsupported GGUF format version $version in "$fileName". FolioAgent requires GGUF v2 or v3.');
    }

    final tensorCount = await reader.readUint64();
    final kvCount = await reader.readUint64();
    if (tensorCount < 0 || kvCount < 0 || kvCount > _maxKvCount) {
      throw ModelCompatibilityException('Malformed GGUF header in "$fileName" (unexpected metadata entry count: $kvCount).');
    }

    final kv = <String, Object?>{};
    var hasChatTemplate = false;
    bool? templateSupportsThinking;

    for (var i = 0; i < kvCount; i++) {
      final key = await _readString(reader, maxLen: 4096);
      final valueType = await reader.readUint32();

      if (key == 'tokenizer.chat_template') {
        final rawTemplate = await _readValue(reader, valueType, retainString: true);
        if (rawTemplate is String && rawTemplate.trim().isNotEmpty) {
          hasChatTemplate = true;
          templateSupportsThinking = ModelReasoningDetector.detectThinkingInChatTemplate(rawTemplate);
        }
        continue;
      }

      final shouldRetain = _isInterestingKey(key);
      final value = await _readValue(reader, valueType, retainString: shouldRetain);
      if (shouldRetain && value != null) {
        kv[key] = value;
      }
    }

    final architecture = (kv['general.architecture'] as String?)?.trim();
    final resolvedArch = (architecture != null && architecture.isNotEmpty) ? architecture : 'unknown';

    final fileTypeId = _asInt(kv['general.file_type']);
    final quantization = GgufFileType.labelFromFileTypeId(fileTypeId) ?? GgufFileType.inferFromFileName(fileName) ?? 'Unknown';

    final maxContextLength =
        _asInt(kv['$resolvedArch.context_length']) ??
        _asInt(kv['llama.context_length']) ??
        _asInt(kv['llm.context_length']) ??
        GgufModelMetadata.defaultContextFallback;

    final blockCount = _asInt(kv['$resolvedArch.block_count']) ?? _asInt(kv['llama.block_count']);
    final embeddingLength = _asInt(kv['$resolvedArch.embedding_length']) ?? _asInt(kv['llama.embedding_length']);
    final headCount = _asInt(kv['$resolvedArch.attention.head_count']) ?? _asInt(kv['llama.attention.head_count']);
    final headCountKv = _asInt(kv['$resolvedArch.attention.head_count_kv']) ?? _asInt(kv['llama.attention.head_count_kv']);
    final feedForwardLength = _asInt(kv['$resolvedArch.feed_forward_length']) ?? _asInt(kv['llama.feed_forward_length']);

    return GgufModelMetadata(
      ggufVersion: version,
      tensorCount: tensorCount,
      kvCount: kvCount,
      architecture: resolvedArch,
      modelName: _asNonEmptyString(kv['general.name']),
      quantization: quantization,
      fileTypeId: fileTypeId,
      fileSizeBytes: fileSizeBytes,
      maxContextLength: maxContextLength.clamp(256, 2097152),
      blockCount: blockCount,
      embeddingLength: embeddingLength,
      headCount: headCount,
      headCountKv: headCountKv,
      feedForwardLength: feedForwardLength,
      sizeLabel: _asNonEmptyString(kv['general.size_label']),
      hasChatTemplate: hasChatTemplate,
      templateSupportsThinking: templateSupportsThinking,
      license: _asNonEmptyString(kv['general.license']) ?? _asNonEmptyString(kv['general.license.name']),
      author: _asNonEmptyString(kv['general.author']) ?? _asNonEmptyString(kv['general.organization']),
    );
  }

  static bool _isInterestingKey(String key) {
    if (key.startsWith('general.')) {
      return key == 'general.architecture' ||
          key == 'general.name' ||
          key == 'general.file_type' ||
          key == 'general.size_label' ||
          key == 'general.license' ||
          key == 'general.license.name' ||
          key == 'general.author' ||
          key == 'general.organization';
    }
    return key.endsWith('.context_length') ||
        key.endsWith('.block_count') ||
        key.endsWith('.embedding_length') ||
        key.endsWith('.attention.head_count') ||
        key.endsWith('.attention.head_count_kv') ||
        key.endsWith('.feed_forward_length');
  }

  Future<Object?> _readValue(_BinaryReader reader, int valueType, {required bool retainString}) async {
    switch (valueType) {
      case _typeUint8:
        return (await reader.readExact(1))[0];
      case _typeInt8:
        return ByteData.sublistView(await reader.readExact(1)).getInt8(0);
      case _typeUint16:
        return ByteData.sublistView(await reader.readExact(2)).getUint16(0, Endian.little);
      case _typeInt16:
        return ByteData.sublistView(await reader.readExact(2)).getInt16(0, Endian.little);
      case _typeUint32:
        return reader.readUint32();
      case _typeInt32:
        return ByteData.sublistView(await reader.readExact(4)).getInt32(0, Endian.little);
      case _typeFloat32:
        return ByteData.sublistView(await reader.readExact(4)).getFloat32(0, Endian.little);
      case _typeBool:
        return (await reader.readExact(1))[0] != 0;
      case _typeString:
        if (!retainString) {
          await _skipString(reader);
          return null;
        }
        return _readString(reader, maxLen: _maxSingleStringBytes);
      case _typeUint64:
        return reader.readUint64();
      case _typeInt64:
        return ByteData.sublistView(await reader.readExact(8)).getInt64(0, Endian.little);
      case _typeFloat64:
        return ByteData.sublistView(await reader.readExact(8)).getFloat64(0, Endian.little);
      case _typeArray:
        await _skipArray(reader);
        return null;
      default:
        throw ModelCompatibilityException('Unsupported GGUF metadata value type: $valueType.');
    }
  }

  Future<String> _readString(_BinaryReader reader, {required int maxLen}) async {
    final len = await reader.readUint64();
    if (len < 0 || len > maxLen || len > reader.remaining) {
      throw ModelCompatibilityException('Corrupt GGUF string length ($len bytes).');
    }
    if (len == 0) return '';
    final bytes = await reader.readExact(len);
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> _skipString(_BinaryReader reader) async {
    final len = await reader.readUint64();
    if (len < 0 || len > reader.remaining) {
      throw ModelCompatibilityException('Corrupt GGUF string length ($len bytes).');
    }
    await reader.skip(len);
  }

  Future<void> _skipArray(_BinaryReader reader, {int depth = 0}) async {
    if (depth >= maxArrayNestingDepth) {
      throw const ModelCompatibilityException('Malformed GGUF array: nesting is too deep.');
    }
    final elemType = await reader.readUint32();
    final count = await reader.readUint64();
    if (count < 0 || count > _maxArrayElements) {
      throw ModelCompatibilityException('Malformed GGUF array length ($count elements).');
    }

    final fixedSize = _fixedElementWidth(elemType);
    if (fixedSize != null) {
      final totalSkip = count * fixedSize;
      if (totalSkip > reader.remaining) {
        throw const ModelCompatibilityException('Truncated GGUF array payload.');
      }
      await reader.skip(totalSkip);
      return;
    }

    if (elemType == _typeString) {
      for (var i = 0; i < count; i++) {
        await _skipString(reader);
      }
      return;
    }

    if (elemType == _typeArray) {
      for (var i = 0; i < count; i++) {
        await _skipArray(reader, depth: depth + 1);
      }
      return;
    }

    throw ModelCompatibilityException('Unsupported GGUF array element type: $elemType.');
  }

  static int? _fixedElementWidth(int type) => switch (type) {
    _typeUint8 || _typeInt8 || _typeBool => 1,
    _typeUint16 || _typeInt16 => 2,
    _typeUint32 || _typeInt32 || _typeFloat32 => 4,
    _typeUint64 || _typeInt64 || _typeFloat64 => 8,
    _ => null,
  };

  static int? _asInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return null;
  }

  static String? _asNonEmptyString(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

abstract interface class _BinaryReader {
  int get length;
  int get remaining;
  Future<Uint8List> readExact(int count);
  Future<int> readUint32();
  Future<int> readUint64();
  Future<void> skip(int count);
}

class _RafReader implements _BinaryReader {
  static const int _bufferSize = 64 * 1024;

  final RandomAccessFile _raf;
  @override
  final int length;
  int _pos = 0;
  Uint8List _buf = Uint8List(0);
  int _bufOffset = 0;
  int _bufLength = 0;

  _RafReader(this._raf, this.length);

  @override
  int get remaining => length - _pos;

  int get _bufferedRemaining => _bufLength - _bufOffset;

  @override
  Future<Uint8List> readExact(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF file while reading header.');
    }
    if (count == 0) return Uint8List(0);

    // Fast path: served straight from our 64 KiB read buffer with zero syscalls.
    if (count <= _bufferedRemaining) {
      final slice = Uint8List.sublistView(_buf, _bufOffset, _bufOffset + count);
      _bufOffset += count;
      _pos += count;
      return slice;
    }

    // Large read spanning beyond a single buffer window: assemble directly.
    final out = Uint8List(count);
    var outOffset = 0;

    if (_bufferedRemaining > 0) {
      out.setRange(0, _bufferedRemaining, _buf, _bufOffset);
      outOffset = _bufferedRemaining;
      _pos += _bufferedRemaining;
      _bufOffset = 0;
      _bufLength = 0;
    }

    while (outOffset < count) {
      final stillNeeded = count - outOffset;
      if (stillNeeded >= _bufferSize) {
        final chunk = await _raf.read(stillNeeded);
        if (chunk.isEmpty) {
          throw const ModelCompatibilityException('Unexpected end of GGUF file while reading header.');
        }
        out.setRange(outOffset, outOffset + chunk.length, chunk);
        outOffset += chunk.length;
        _pos += chunk.length;
      } else {
        final toRead = remaining < _bufferSize ? remaining : _bufferSize;
        final chunk = await _raf.read(toRead);
        if (chunk.isEmpty) {
          throw const ModelCompatibilityException('Unexpected end of GGUF file while reading header.');
        }
        _buf = chunk;
        _bufOffset = 0;
        _bufLength = chunk.length;

        final take = stillNeeded < _bufLength ? stillNeeded : _bufLength;
        out.setRange(outOffset, outOffset + take, _buf, 0);
        outOffset += take;
        _bufOffset += take;
        _pos += take;
      }
    }

    return out;
  }

  @override
  Future<int> readUint32() async {
    final bytes = await readExact(4);
    return ByteData.sublistView(bytes).getUint32(0, Endian.little);
  }

  @override
  Future<int> readUint64() async {
    final bytes = await readExact(8);
    return ByteData.sublistView(bytes).getUint64(0, Endian.little);
  }

  @override
  Future<void> skip(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF file while skipping metadata.');
    }
    if (count <= _bufferedRemaining) {
      _bufOffset += count;
      _pos += count;
      return;
    }
    _bufOffset = 0;
    _bufLength = 0;
    _pos += count;
    await _raf.setPosition(_pos);
  }
}

class _MemoryReader implements _BinaryReader {
  final Uint8List _bytes;
  int _pos = 0;

  _MemoryReader(this._bytes);

  @override
  int get length => _bytes.length;

  @override
  int get remaining => _bytes.length - _pos;

  @override
  Future<Uint8List> readExact(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF payload while reading header.');
    }
    final slice = Uint8List.sublistView(_bytes, _pos, _pos + count);
    _pos += count;
    return slice;
  }

  @override
  Future<int> readUint32() async {
    final bytes = await readExact(4);
    return ByteData.sublistView(bytes).getUint32(0, Endian.little);
  }

  @override
  Future<int> readUint64() async {
    final bytes = await readExact(8);
    return ByteData.sublistView(bytes).getUint64(0, Endian.little);
  }

  @override
  Future<void> skip(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF payload while skipping metadata.');
    }
    _pos += count;
  }
}

class _RangeReader implements _BinaryReader {
  static const int _bufferSize = 64 * 1024;

  final int _length;
  final Future<Uint8List> Function(int offset, int length) _readRange;
  int _pos = 0;

  Uint8List _buf = Uint8List(0);
  int _bufOffset = 0;
  int _bufLength = 0;

  _RangeReader({required int totalLength, required Future<Uint8List> Function(int offset, int length) readRange})
    : _length = totalLength,
      _readRange = readRange;

  @override
  int get length => _length;

  @override
  int get remaining => _length - _pos;

  int get _bufferedRemaining => _bufLength - _bufOffset;

  @override
  Future<Uint8List> readExact(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF file while reading header.');
    }
    if (count == 0) return Uint8List(0);

    if (count <= _bufferedRemaining) {
      final slice = Uint8List.sublistView(_buf, _bufOffset, _bufOffset + count);
      _bufOffset += count;
      _pos += count;
      return slice;
    }

    final out = Uint8List(count);
    var outOffset = 0;

    if (_bufferedRemaining > 0) {
      out.setRange(0, _bufferedRemaining, _buf, _bufOffset);
      outOffset = _bufferedRemaining;
      _pos += _bufferedRemaining;
      _bufOffset = 0;
      _bufLength = 0;
    }

    while (outOffset < count) {
      final stillNeeded = count - outOffset;
      final toRead = stillNeeded >= _bufferSize ? stillNeeded : (remaining < _bufferSize ? remaining : _bufferSize);
      final chunk = await _readRange(_pos, toRead);
      if (chunk.isEmpty) {
        throw const ModelCompatibilityException('Unexpected end of GGUF file while reading header.');
      }
      if (stillNeeded >= chunk.length) {
        out.setRange(outOffset, outOffset + chunk.length, chunk);
        outOffset += chunk.length;
        _pos += chunk.length;
      } else {
        _buf = chunk;
        _bufOffset = 0;
        _bufLength = chunk.length;
        out.setRange(outOffset, outOffset + stillNeeded, _buf, 0);
        outOffset += stillNeeded;
        _bufOffset += stillNeeded;
        _pos += stillNeeded;
      }
    }

    return out;
  }

  @override
  Future<int> readUint32() async {
    final bytes = await readExact(4);
    return ByteData.sublistView(bytes).getUint32(0, Endian.little);
  }

  @override
  Future<int> readUint64() async {
    final bytes = await readExact(8);
    return ByteData.sublistView(bytes).getUint64(0, Endian.little);
  }

  @override
  Future<void> skip(int count) async {
    if (count < 0 || count > remaining) {
      throw const ModelCompatibilityException('Unexpected end of GGUF file while skipping metadata.');
    }
    if (count <= _bufferedRemaining) {
      _bufOffset += count;
      _pos += count;
      return;
    }
    _bufOffset = 0;
    _bufLength = 0;
    _pos += count;
  }
}
