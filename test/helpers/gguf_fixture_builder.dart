import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:folio_agent/domain/platform/i_hardware_detector.dart';
import 'package:llamadart/backend.dart';
import 'package:llamadart/llamadart.dart';

/// Constructs genuine binary GGUF v2/v3 test fixtures
/// so `GgufInspector` and `LocalLlmModelManager` can be tested end-to-end without
/// committing multi-gigabyte weight files.
abstract final class Phase7GgufFixtureBuilder {
  static const int _typeUint32 = 4;
  static const int _typeBool = 7;
  static const int _typeString = 8;
  static const int _typeArray = 9;

  /// Builds a valid binary GGUF header + KV metadata payload (plus optional padding
  /// bytes to simulate a specific model size).
  static Uint8List buildGguf({
    int version = 3,
    int tensorCount = 24,
    String architecture = 'qwen2',
    String name = 'Qwen2.5 1.5B Test',
    int fileTypeId = 15, // Q4_K_M
    int contextLength = 32768,
    int blockCount = 28,
    int embeddingLength = 1536,
    int headCount = 12,
    int headCountKv = 2,
    String? sizeLabel = '1.5B',
    String? license = 'Apache-2.0',
    String? chatTemplate = '{% for message in messages %}{{ message.content }}{% endfor %}',
    List<String> sampleTokens = const ['<|bos|>', 'hello', 'world', 'folio', 'agent'],
    int trailingPaddingBytes = 64,
  }) {
    final builder = BytesBuilder(copy: false);

    // Magic: "GGUF"
    builder.add(const [0x47, 0x47, 0x55, 0x46]);
    _writeUint32(builder, version);
    _writeUint64(builder, tensorCount);

    final kvEntries = <void Function(BytesBuilder)>[
      (b) => _writeKvString(b, 'general.architecture', architecture),
      (b) => _writeKvString(b, 'general.name', name),
      (b) => _writeKvUint32(b, 'general.file_type', fileTypeId),
      (b) => _writeKvUint32(b, '$architecture.context_length', contextLength),
      (b) => _writeKvUint32(b, '$architecture.block_count', blockCount),
      (b) => _writeKvUint32(b, '$architecture.embedding_length', embeddingLength),
      (b) => _writeKvUint32(b, '$architecture.attention.head_count', headCount),
      (b) => _writeKvUint32(b, '$architecture.attention.head_count_kv', headCountKv),
      (b) => _writeKvBool(b, 'general.quantized', true),
      if (sizeLabel != null) (b) => _writeKvString(b, 'general.size_label', sizeLabel),
      if (license != null) (b) => _writeKvString(b, 'general.license', license),
      if (chatTemplate != null) (b) => _writeKvString(b, 'tokenizer.chat_template', chatTemplate),
      if (sampleTokens.isNotEmpty) (b) => _writeKvStringArray(b, 'tokenizer.ggml.tokens', sampleTokens),
    ];

    _writeUint64(builder, kvEntries.length);
    for (final writeEntry in kvEntries) {
      writeEntry(builder);
    }

    if (trailingPaddingBytes > 0) {
      builder.add(Uint8List(trailingPaddingBytes));
    }

    return builder.toBytes();
  }

  static void _writeUint32(BytesBuilder b, int value) {
    final bd = ByteData(4)..setUint32(0, value, Endian.little);
    b.add(bd.buffer.asUint8List());
  }

  static void _writeUint64(BytesBuilder b, int value) {
    final bd = ByteData(8)..setUint64(0, value, Endian.little);
    b.add(bd.buffer.asUint8List());
  }

  static void _writeString(BytesBuilder b, String value) {
    final bytes = utf8.encode(value);
    _writeUint64(b, bytes.length);
    b.add(bytes);
  }

  static void _writeKvString(BytesBuilder b, String key, String value) {
    _writeString(b, key);
    _writeUint32(b, _typeString);
    _writeString(b, value);
  }

  static void _writeKvUint32(BytesBuilder b, String key, int value) {
    _writeString(b, key);
    _writeUint32(b, _typeUint32);
    _writeUint32(b, value);
  }

  static void _writeKvBool(BytesBuilder b, String key, bool value) {
    _writeString(b, key);
    _writeUint32(b, _typeBool);
    b.addByte(value ? 1 : 0);
  }

  static void _writeKvStringArray(BytesBuilder b, String key, List<String> values) {
    _writeString(b, key);
    _writeUint32(b, _typeArray);
    _writeUint32(b, _typeString);
    _writeUint64(b, values.length);
    for (final s in values) {
      _writeString(b, s);
    }
  }
}

/// Deterministic [IHardwareDetector] fake for unit and widget tests.
class FakeHardwareDetector implements IHardwareDetector {
  HardwareCapabilities capabilities;

  FakeHardwareDetector(this.capabilities);

  @override
  Future<HardwareCapabilities> detect({String? storagePath}) async => capabilities;

  @override
  Future<int> getAvailableRamBytes() async => capabilities.availableRamBytes;

  @override
  Future<int?> getFreeDiskSpaceBytes(String directoryPath) async => capabilities.freeDiskBytes;
}

/// Scriptable fake [LlamaBackend] for testing `LlamadartLocalRuntime` end-to-end
/// (GPU load failure -> automatic CPU fallback, streaming, cancellation, unload).
class FakeLlamaBackend implements LlamaBackend, BackendAvailability, BackendRuntimeDiagnostics {
  final bool failOnGpuLoad;
  final Set<GpuBackend> failingGpuBackends;
  final String? gpuFailureMessage;
  final List<String> streamedChunks;
  final Completer<void>? holdLoadGate;
  final Completer<void>? holdStreamGate;

  final List<ModelParams> recordedLoadParams = [];
  final List<GenerationParams> recordedGenerationParams = [];
  final List<String> loadedModelPaths = [];
  int modelFreeCount = 0;
  int contextFreeCount = 0;
  int cancelCalls = 0;
  bool disposed = false;

  bool _isReady = false;
  bool _cancelled = false;
  int _resolvedGpuLayers = 0;
  String _activeBackendName = 'CPU';
  int _activeContextSize = 4096;

  FakeLlamaBackend({
    this.failOnGpuLoad = false,
    this.failingGpuBackends = const {},
    this.gpuFailureMessage,
    this.streamedChunks = const ['Hello ', 'from ', 'local ', 'llama.cpp!'],
    this.holdLoadGate,
    this.holdStreamGate,
  });

  @override
  bool get isReady => _isReady;

  @override
  bool get supportsUrlLoading => false;

  @override
  Future<int> modelLoad(String path, ModelParams params) async {
    recordedLoadParams.add(params);
    loadedModelPaths.add(path);
    if (holdLoadGate != null) {
      await holdLoadGate!.future;
    }
    final isGpuAttempt = params.gpuLayers > 0 && params.device != ComputeDevice.cpu && params.preferredBackend != GpuBackend.cpu;
    if (isGpuAttempt && (failOnGpuLoad || failingGpuBackends.contains(params.preferredBackend))) {
      throw LlamaModelException(gpuFailureMessage ?? 'Simulated Vulkan driver init failure');
    }
    _isReady = true;
    _resolvedGpuLayers = isGpuAttempt ? params.gpuLayers : 0;
    _activeBackendName = isGpuAttempt ? params.preferredBackend.name.toUpperCase() : 'CPU';
    _activeContextSize = params.contextSize;
    return 1;
  }

  @override
  Future<int> modelLoadFromUrl(String url, ModelParams params, {void Function(double progress)? onProgress}) {
    throw UnimplementedError();
  }

  @override
  Future<void> modelFree(int modelHandle) async {
    modelFreeCount += 1;
    _isReady = false;
  }

  @override
  Future<int> contextCreate(int modelHandle, ModelParams params) async {
    _activeContextSize = params.contextSize;
    return 10;
  }

  @override
  Future<void> contextFree(int contextHandle) async {
    contextFreeCount += 1;
  }

  @override
  Future<int> getContextSize(int contextHandle) async => _activeContextSize;

  @override
  Stream<List<int>> generate(int contextHandle, String prompt, GenerationParams params, {List<LlamaContentPart>? parts}) async* {
    recordedGenerationParams.add(params);
    _cancelled = false;

    for (var i = 0; i < streamedChunks.length; i++) {
      if (_cancelled) break;
      yield utf8.encode(streamedChunks[i]);
      if (i == 0 && holdStreamGate != null) {
        final cancelPoll = Stream<void>.periodic(const Duration(milliseconds: 5)).firstWhere((_) => _cancelled);
        await Future.any<void>([holdStreamGate!.future, cancelPoll]);
      } else if (i < streamedChunks.length - 1) {
        await Future<void>.delayed(Duration.zero);
      }
    }
  }

  @override
  void cancelGeneration() {
    cancelCalls += 1;
    _cancelled = true;
  }

  @override
  Future<List<int>> tokenize(int modelHandle, String text, {bool addSpecial = true}) async =>
      List<int>.generate((text.length / 4).ceil().clamp(1, 512), (i) => i + 1);

  @override
  Future<String> detokenize(int modelHandle, List<int> tokens, {bool special = false}) async => 'tok' * tokens.length;

  @override
  Future<Map<String, String>> modelMetadata(int modelHandle) async => const {
    'general.architecture': 'qwen2',
    'general.name': 'Fake Local GGUF',
    'qwen2.context_length': '32768',
  };

  @override
  Future<String> getBackendName() async => _activeBackendName;

  @override
  Future<String> getAvailableBackends() async => 'CPU, Vulkan';

  @override
  Future<int?> getResolvedGpuLayers() async => _resolvedGpuLayers;

  @override
  Future<bool> isGpuSupported() async => !failOnGpuLoad;

  @override
  Future<void> setLogLevel(LlamaLogLevel level) async {}

  @override
  Future<void> dispose() async {
    disposed = true;
    _isReady = false;
  }

  @override
  Future<({int total, int free})> getVramInfo() async => (total: 4 * 1024 * 1024 * 1024, free: 3 * 1024 * 1024 * 1024);

  @override
  Future<String> applyChatTemplate(
    int modelHandle,
    List<Map<String, dynamic>> messages, {
    String? customTemplate,
    bool addAssistant = true,
  }) async {
    return messages.map((m) => '${m['role']}: ${m['content']}').join('\n');
  }
}
