import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:folio_agent/domain/ai/ai.dart';
import 'package:folio_agent/domain/common/document_locator.dart';
import 'package:folio_agent/domain/errors.dart';
import 'package:folio_agent/domain/models/models.dart';
import 'package:folio_agent/domain/platform/i_file_system_adapter.dart';
import 'package:folio_agent/domain/platform/i_ocr_engine.dart';
import 'package:folio_agent/services/logging/log.dart';
import 'package:folio_agent/services/models/inspectors/gguf_inspector.dart';
import 'package:folio_agent/services/models/inspectors/litert_lm_inspector.dart';
import 'package:folio_agent/services/models/managers/local_llm_model_manager.dart';
import 'package:folio_agent/services/models/managers/ocr_language_pack_manager.dart';
import 'package:folio_agent/services/models/managers/ocria_nano_model_manager.dart';
import 'package:folio_agent/services/models/managers/vlm_ocr_model_manager.dart';
import 'package:folio_agent/services/platform/android/android_saf_adapter.dart';
import 'package:folio_agent/services/search/onnx/onnx_tokenizer.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Progress callback emitted while extracting and verifying a `.zip` model bundle.
typedef ModelZipImportProgressCallback = void Function(String stageMessage, {int? processedBytes, int? totalBytes});

/// Imports exported FolioAgent model `.zip` bundles on both Android (SAF) and Desktop
/// into app-managed `<storageRoot>/models/` storage.
///
/// Supports both manifest-equipped bundles (`folio_model_manifest.json`) and
/// legacy PC-exported `.zip` files (auto-detecting OCRia-nano ONNX bundles,
/// ONNX embedding/reranker bundles, Vision-Language OCR GGUF+mmproj pairs,
/// Chat LLM `.gguf`/`.litertlm`, and Tesseract `.traineddata` packs).
class ModelZipImportService {
  static const String zipImportSource = 'zip_import';
  static const int maxZipEntries = 256;
  static const int maxExtractedBytes = 32 * 1024 * 1024 * 1024; // 32 GiB safety limit

  static final RegExp _safeModelIdPattern = RegExp(r'^[a-zA-Z0-9._-]{1,128}$');

  final IModelRepository _modelRepository;
  final IFileSystemAdapter _fileSystem;
  final Future<Directory> Function() _storageRootProvider;
  final IOnnxRuntimeBackend? _onnxBackend;
  final GgufInspector _ggufInspector;
  final LiteRtLmInspector _liteRtLmInspector;
  final OcriaNanoModelManager _ocriaNanoModelManager;
  final VlmOcrModelManager _vlmOcrModelManager;
  final OcrLanguagePackManager _ocrLanguagePackManager;
  final LocalLlmModelManager _localLlmModelManager;
  final Uuid _uuid;

  ModelZipImportService({
    required IModelRepository modelRepository,
    required IFileSystemAdapter fileSystem,
    required Future<Directory> Function() storageRootProvider,
    IOnnxRuntimeBackend? onnxBackend,
    GgufInspector? ggufInspector,
    LiteRtLmInspector? liteRtLmInspector,
    required OcriaNanoModelManager ocriaNanoModelManager,
    required VlmOcrModelManager vlmOcrModelManager,
    required OcrLanguagePackManager ocrLanguagePackManager,
    required LocalLlmModelManager localLlmModelManager,
    Uuid? uuid,
  }) : _modelRepository = modelRepository,
       _fileSystem = fileSystem,
       _storageRootProvider = storageRootProvider,
       _onnxBackend = onnxBackend,
       _ggufInspector = ggufInspector ?? const GgufInspector(),
       _liteRtLmInspector = liteRtLmInspector ?? const LiteRtLmInspector(),
       _ocriaNanoModelManager = ocriaNanoModelManager,
       _vlmOcrModelManager = vlmOcrModelManager,
       _ocrLanguagePackManager = ocrLanguagePackManager,
       _localLlmModelManager = localLlmModelManager,
       _uuid = uuid ?? const Uuid();

  /// Extracts, validates, and installs an exported model `.zip` archive into
  /// app-managed model storage so it runs offline natively on Android and Desktop.
  Future<ModelAsset> importModelZip({
    required DocumentLocator zipLocator,
    required String fileName,
    ModelRole? preferredRole,
    bool setAsActive = true,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    final trimmedName = fileName.trim();
    if (!trimmedName.toLowerCase().endsWith('.zip')) {
      throw const ModelCompatibilityException('Selected model bundle must have a .zip extension.');
    }

    final availability = await _fileSystem.checkFileAvailability(zipLocator);
    if (availability != FileAvailabilityStatus.accessible) {
      throw StorageAccessException('Selected model ZIP file is not accessible.', locator: zipLocator.rawValue);
    }

    final srcMeta = await _fileSystem.getFileMetadata(zipLocator);
    final zipSizeBytes = srcMeta?.fileSize ?? 0;

    final root = await _storageRootProvider();
    final modelsRoot = Directory(p.join(root.path, 'models'));
    if (!await modelsRoot.exists()) {
      await modelsRoot.create(recursive: true);
    }
    final stagingDir = Directory(p.join(modelsRoot.path, '.zip_import_${_uuid.v4().substring(0, 8)}'));
    await stagingDir.create(recursive: true);

    try {
      onProgress?.call('Extracting model bundle...', processedBytes: 0, totalBytes: zipSizeBytes);
      await _extractZipLocator(
        zipLocator: zipLocator,
        destDir: stagingDir,
        expectedTotalBytes: zipSizeBytes,
        onProgress: (extractedBytes) {
          onProgress?.call(
            'Extracting model bundle...',
            processedBytes: extractedBytes,
            totalBytes: zipSizeBytes > extractedBytes ? zipSizeBytes : extractedBytes,
          );
        },
      );

      final contentRoot = await _unwrapSingleFolder(stagingDir);
      final manifest = await _readOptionalManifest(contentRoot);
      final files = await _listTopLevelFiles(contentRoot);
      if (files.isEmpty) {
        throw const ModelCompatibilityException('Model ZIP archive is empty or contains no recognized model files.');
      }

      onProgress?.call('Inspecting & verifying model files...');

      // 1. OCRia-nano multi-file ONNX bundle
      final ocriaInspection = OcriaNanoModelManager.inspectBundleDirectory(contentRoot);
      if ((manifest?.role == ModelRole.ocr && manifest?.format == ModelFormat.onnx) || ocriaInspection != null) {
        return await _installOcriaNanoBundle(contentRoot: contentRoot, manifest: manifest, onProgress: onProgress);
      }

      final ggufFiles = files.where((f) => p.basename(f.path).toLowerCase().endsWith('.gguf')).toList();
      final litertFiles = files.where((f) => p.basename(f.path).toLowerCase().endsWith('.litertlm')).toList();
      final onnxFiles = files.where((f) => p.basename(f.path).toLowerCase().endsWith('.onnx')).toList();
      final trainedDataFiles = files.where((f) => p.basename(f.path).toLowerCase().endsWith('.traineddata')).toList();
      final tokenizerFiles = files.where((f) {
        final lower = p.basename(f.path).toLowerCase();
        if (lower == ModelBundleManifest.fileName) return false;
        return lower.endsWith('.json') || lower.endsWith('.txt');
      }).toList();

      // 2. Vision-Language OCR GGUF pair (model.gguf + mmproj.gguf)
      final looksLikeVlmPair = ggufFiles.length >= 2 && ggufFiles.any((f) => p.basename(f.path).toLowerCase().contains('mmproj'));
      if ((manifest?.role == ModelRole.ocr && manifest?.format == ModelFormat.gguf) || looksLikeVlmPair) {
        return await _installVlmOcrBundle(
          contentRoot: contentRoot,
          ggufFiles: ggufFiles,
          zipFileName: trimmedName,
          manifest: manifest,
          setAsActive: setAsActive,
          onProgress: onProgress,
        );
      }

      // 3. Embedding / Reranker ONNX + tokenizer bundle
      if ((manifest?.format == ModelFormat.onnx && (manifest?.role == ModelRole.embedding || manifest?.role == ModelRole.reranker)) ||
          (onnxFiles.isNotEmpty && tokenizerFiles.isNotEmpty)) {
        return await _installOnnxModelBundle(
          contentRoot: contentRoot,
          onnxFiles: onnxFiles,
          tokenizerFiles: tokenizerFiles,
          zipFileName: trimmedName,
          manifest: manifest,
          preferredRole: preferredRole,
          setAsActive: setAsActive,
          onProgress: onProgress,
        );
      }

      // 4. Tesseract OCR .traineddata inside a zip
      if ((manifest?.format == ModelFormat.traineddata) || trainedDataFiles.isNotEmpty) {
        return await _installTrainedDataBundle(
          contentRoot: contentRoot,
          trainedDataFiles: trainedDataFiles,
          manifest: manifest,
          onProgress: onProgress,
        );
      }

      // 5. Chat LLM (.gguf or .litertlm) inside a zip
      if ((manifest?.role == ModelRole.chatLlm) || ggufFiles.isNotEmpty || litertFiles.isNotEmpty) {
        return await _installChatLlmBundle(
          contentRoot: contentRoot,
          ggufFiles: ggufFiles,
          litertFiles: litertFiles,
          zipFileName: trimmedName,
          manifest: manifest,
          setAsActive: setAsActive,
          onProgress: onProgress,
        );
      }

      if (onnxFiles.isNotEmpty && tokenizerFiles.isEmpty) {
        throw const ModelCompatibilityException(
          'ONNX model ZIP is missing a tokenizer file (tokenizer.json or vocab.txt).',
        );
      }

      throw const ModelCompatibilityException(
        'Unrecognized model ZIP bundle. Expected an exported FolioAgent model (.onnx + tokenizer, OCRia-nano bundle, VLM OCR .gguf + mmproj, Chat LLM .gguf/.litertlm, or .traineddata).',
      );
    } catch (e) {
      if (e is UserFacingException) rethrow;
      throw ModelCompatibilityException('Failed to import model ZIP bundle: $e');
    } finally {
      try {
        if (await stagingDir.exists()) {
          await stagingDir.delete(recursive: true);
        }
      } catch (e) {
        Log.w('Could not clean up model ZIP staging directory ${stagingDir.path}: $e');
      }
    }
  }

  Future<void> _extractZipLocator({
    required DocumentLocator zipLocator,
    required Directory destDir,
    required int expectedTotalBytes,
    void Function(int bytesExtracted)? onProgress,
  }) async {
    final fs = _fileSystem;
    if (zipLocator.isAndroidSaf && fs is AndroidSafFileSystemAdapter) {
      final transferId = 'zip_extract_${_uuid.v4().substring(0, 8)}';
      final nativeResult = await fs.extractZipToDirectory(
        zipLocator,
        destDir,
        transferId: transferId,
        maxEntries: maxZipEntries,
        maxTotalBytes: maxExtractedBytes,
        onProgress: onProgress,
      );
      if (nativeResult != null) {
        return;
      }
    }

    File localZipFile;
    File? tempStagedZip;
    if (zipLocator.isNativePath) {
      localZipFile = File(zipLocator.rawValue);
      if (!await localZipFile.exists()) {
        throw StorageAccessException('Selected ZIP file does not exist.', locator: zipLocator.rawValue);
      }
    } else {
      tempStagedZip = File(p.join(destDir.parent.path, '.staged_${_uuid.v4().substring(0, 8)}.zip'));
      if (fs is AndroidSafFileSystemAdapter && zipLocator.isAndroidSaf) {
        final copied = await fs.copyToFileWithSha256(zipLocator, tempStagedZip);
        if (copied == null) {
          await _streamLocatorToFile(zipLocator, tempStagedZip);
        }
      } else {
        await _streamLocatorToFile(zipLocator, tempStagedZip);
      }
      localZipFile = tempStagedZip;
    }

    try {
      await _extractLocalZipFile(localZipFile, destDir, onProgress: onProgress);
    } finally {
      if (tempStagedZip != null) {
        try {
          if (await tempStagedZip.exists()) await tempStagedZip.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _streamLocatorToFile(DocumentLocator locator, File destination) async {
    final sink = destination.openWrite();
    try {
      await for (final chunk in _fileSystem.openReadStream(locator)) {
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<void> _extractLocalZipFile(File zipFile, Directory destDir, {void Function(int bytesExtracted)? onProgress}) async {
    final canonicalRoot = p.normalize(destDir.absolute.path);
    final inputStream = InputFileStream(zipFile.path);
    try {
      final Archive archive;
      try {
        archive = ZipDecoder().decodeStream(inputStream);
      } catch (e) {
        throw ModelCompatibilityException('Selected file is not a valid ZIP archive: $e');
      }

      var entryCount = 0;
      var totalExtracted = 0;
      for (final entry in archive.files) {
        final normalized = _normalizeAndValidateZipEntryName(entry.name);
        if (normalized == null) continue;

        entryCount += 1;
        if (entryCount > maxZipEntries) {
          throw const ModelCompatibilityException('Model ZIP archive contains too many entries.');
        }

        final targetPath = p.normalize(p.join(canonicalRoot, normalized));
        if (targetPath != canonicalRoot && !p.isWithin(canonicalRoot, targetPath)) {
          throw ModelCompatibilityException('ZIP archive contains unsafe path "${entry.name}".');
        }

        if (!entry.isFile) {
          await Directory(targetPath).create(recursive: true);
          continue;
        }

        final outFile = File(targetPath);
        await outFile.parent.create(recursive: true);
        final outStream = OutputFileStream(outFile.path);
        try {
          entry.writeContent(outStream);
        } finally {
          await outStream.close();
        }

        final writtenLen = await outFile.length();
        totalExtracted += writtenLen;
        if (totalExtracted > maxExtractedBytes) {
          throw const ModelCompatibilityException('Extracted model ZIP exceeds the maximum allowed size.');
        }
        onProgress?.call(totalExtracted);
      }

      if (entryCount == 0) {
        throw const ModelCompatibilityException('Selected file is not a valid ZIP archive or contains no files.');
      }
    } finally {
      await inputStream.close();
    }
  }

  static String? _normalizeAndValidateZipEntryName(String rawName) {
    final normalized = rawName.replaceAll('\\', '/').trim();
    if (normalized.isEmpty) return null;
    final trimmed = normalized.startsWith('/') ? normalized.substring(1) : normalized;
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('__MACOSX/') || trimmed == '.DS_Store' || trimmed.endsWith('/.DS_Store')) {
      return null;
    }
    final segments = trimmed.split('/');
    if (segments.any((s) => s == '..')) {
      throw ModelCompatibilityException('ZIP archive contains unsafe path "$rawName".');
    }
    final base = segments.last;
    if (base.startsWith('._')) return null;
    return trimmed;
  }

  /// Unwraps a single top-level wrapper folder if the user zipped a folder containing the model files.
  Future<Directory> _unwrapSingleFolder(Directory dir) async {
    var current = dir;
    for (var depth = 0; depth < 3; depth++) {
      final entities = await current.list().toList();
      final visible = entities.where((e) {
        final name = p.basename(e.path);
        return name != '__MACOSX' && name != '.DS_Store' && !name.startsWith('._');
      }).toList();
      if (visible.length == 1 && visible.first is Directory) {
        current = visible.first as Directory;
      } else {
        break;
      }
    }
    return current;
  }

  Future<ModelBundleManifest?> _readOptionalManifest(Directory contentRoot) async {
    final manifestFile = File(p.join(contentRoot.path, ModelBundleManifest.fileName));
    if (!await manifestFile.exists()) return null;
    try {
      final raw = await manifestFile.readAsString(encoding: utf8);
      return ModelBundleManifest.tryParseJsonString(raw);
    } catch (_) {
      return null;
    }
  }

  Future<List<File>> _listTopLevelFiles(Directory dir) async {
    final result = <File>[];
    await for (final entity in dir.list(recursive: false)) {
      if (entity is File) {
        result.add(entity);
      }
    }
    result.sort((a, b) => a.path.compareTo(b.path));
    return result;
  }

  Future<ModelAsset> _installOcriaNanoBundle({
    required Directory contentRoot,
    required ModelBundleManifest? manifest,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    final inspection = OcriaNanoModelManager.inspectBundleDirectory(contentRoot);
    if (inspection == null) {
      throw const ModelCompatibilityException(
        'OCRia-nano ZIP bundle is incomplete (requires det.onnx, router.onnx, and at least one rec_<script>.onnx + charset).',
      );
    }

    onProgress?.call('Installing OCRia-nano ONNX bundle...');
    final bundleDir = await _ocriaNanoModelManager.resolveBundleDirectory(create: true);

    // Clear stale bundle files before copying the imported bundle in cleanly.
    await for (final existing in bundleDir.list()) {
      try {
        await existing.delete(recursive: true);
      } catch (_) {}
    }

    var totalBytes = 0;
    await for (final entity in contentRoot.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name == ModelBundleManifest.fileName || name.endsWith('.part')) continue;
      final destFile = File(p.join(bundleDir.path, name));
      await _moveFile(entity, destFile);
      totalBytes += await destFile.length();
    }

    final verifiedInspection = OcriaNanoModelManager.inspectBundleDirectory(bundleDir);
    if (verifiedInspection == null) {
      throw const ModelCompatibilityException('Extracted OCRia-nano bundle failed validation.');
    }

    final catalogId = verifiedInspection.isFull ? OcriaNanoCatalog.fullId : OcriaNanoCatalog.coreId;
    final catalogEntry = OcriaNanoCatalog.findById(catalogId);
    final detSha = await _computeFileSha256(File(p.join(bundleDir.path, 'det.onnx')));

    if (manifest?.checksum != null && manifest!.checksum!.length == 64 && manifest.checksum != detSha) {
      throw ModelCompatibilityException(
        'OCRia-nano bundle failed SHA-256 verification. Expected ${manifest.checksum}, got $detSha.',
        modelId: catalogId,
      );
    }

    // Remove superseded OCRia-nano DB record (e.g. Core replaced by Full in the same directory).
    final existingOcr = await _modelRepository.getModels(role: ModelRole.ocr);
    for (final item in existingOcr) {
      if (item.format == ModelFormat.onnx && item.id != catalogId) {
        await _modelRepository.deleteModel(item.id);
      }
    }

    final configPath = p.join(bundleDir.path, 'config.json');
    final manifestPath = await File(configPath).exists() ? configPath : p.join(bundleDir.path, 'det.onnx');

    final asset = ModelAsset(
      id: catalogId,
      name: manifest?.name ?? catalogEntry?.name ?? 'OCRia-nano ${verifiedInspection.version}',
      role: ModelRole.ocr,
      format: ModelFormat.onnx,
      modelPath: manifestPath,
      modelSize: totalBytes,
      modelArchitecture: manifest?.modelArchitecture ?? catalogEntry?.architecture ?? 'ocria-nano',
      quantization: manifest?.quantization ?? catalogEntry?.quantization ?? 'INT8',
      license: manifest?.license ?? catalogEntry?.license ?? 'Apache-2.0',
      checksum: detSha,
      downloadSource: zipImportSource,
      installedAt: DateTime.now().toUtc(),
    );
    await _modelRepository.upsertModel(asset);
    return asset;
  }

  Future<ModelAsset> _installVlmOcrBundle({
    required Directory contentRoot,
    required List<File> ggufFiles,
    required String zipFileName,
    required ModelBundleManifest? manifest,
    required bool setAsActive,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    File? modelFile;
    File? mmprojFile;

    if (manifest?.modelFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.modelFile!)));
      if (await candidate.exists()) modelFile = candidate;
    }
    if (manifest?.tokenizerFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.tokenizerFile!)));
      if (await candidate.exists()) mmprojFile = candidate;
    }

    for (final f in ggufFiles) {
      final lower = p.basename(f.path).toLowerCase();
      if (lower.contains('mmproj')) {
        mmprojFile ??= f;
      } else {
        modelFile ??= f;
      }
    }

    if (modelFile == null || mmprojFile == null) {
      throw const ModelCompatibilityException(
        'Vision-Language OCR ZIP bundle requires both a main .gguf model file and an mmproj .gguf projector file.',
      );
    }

    onProgress?.call('Inspecting Vision-Language OCR GGUF headers...');
    final modelMeta = await _ggufInspector.inspectFile(modelFile);
    await _ggufInspector.inspectFile(mmprojFile);

    onProgress?.call('Verifying SHA-256 checksum...');
    final modelSha = await _computeFileSha256(modelFile);
    if (manifest?.checksum != null && manifest!.checksum!.length == 64 && manifest.checksum != modelSha) {
      throw ModelCompatibilityException(
        'Vision-Language OCR model failed SHA-256 verification. Expected ${manifest.checksum}, got $modelSha.',
      );
    }

    final catalogMatch = _matchVlmCatalog(manifestId: manifest?.id, zipFileName: zipFileName, modelFileName: p.basename(modelFile.path));
    final modelId = _resolveSafeModelId(
      preferredId: catalogMatch?.id ?? manifest?.id,
      fallbackPrefix: 'zip_vlm_ocr',
      isCatalogId: catalogMatch != null,
    );

    final targetDir = await _vlmOcrModelManager.resolveModelDirectory(modelId, create: true);
    final destModelFile = File(p.join(targetDir.path, p.basename(modelFile.path)));
    final destMmprojFile = File(p.join(targetDir.path, p.basename(mmprojFile.path)));
    await _moveFile(modelFile, destModelFile);
    await _moveFile(mmprojFile, destMmprojFile);

    final totalBytes = await destModelFile.length() + await destMmprojFile.length();
    final resolvedName = manifest?.name.trim().isNotEmpty == true
        ? manifest!.name.trim()
        : (catalogMatch?.name ??
              (modelMeta.modelName?.trim().isNotEmpty == true ? modelMeta.modelName!.trim() : _cleanZipDisplayName(zipFileName)));

    final asset = ModelAsset(
      id: modelId,
      name: resolvedName,
      role: ModelRole.ocr,
      format: ModelFormat.gguf,
      modelPath: destModelFile.path,
      tokenizerPath: destMmprojFile.path,
      modelSize: totalBytes,
      modelArchitecture: manifest?.modelArchitecture ?? (modelMeta.architecture.isNotEmpty ? modelMeta.architecture : 'vlm-ocr-gguf'),
      quantization: manifest?.quantization ?? modelMeta.quantization,
      license: manifest?.license ?? catalogMatch?.license ?? (modelMeta.license ?? 'Local ZIP import'),
      checksum: modelSha,
      downloadSource: zipImportSource,
      maxSequenceLength: manifest?.maxSequenceLength ?? modelMeta.maxContextLength,
      metadataJson: modelMeta.toJsonString(),
      installedAt: DateTime.now().toUtc(),
    );

    await _modelRepository.upsertModel(asset);
    if (setAsActive) {
      await _modelRepository.setActiveModelForRole(ModelRole.ocr, asset.id);
    }
    return asset;
  }

  Future<ModelAsset> _installOnnxModelBundle({
    required Directory contentRoot,
    required List<File> onnxFiles,
    required List<File> tokenizerFiles,
    required String zipFileName,
    required ModelBundleManifest? manifest,
    required ModelRole? preferredRole,
    required bool setAsActive,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    File? modelFile;
    File? tokFile;

    if (manifest?.modelFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.modelFile!)));
      if (await candidate.exists()) modelFile = candidate;
    }
    if (manifest?.tokenizerFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.tokenizerFile!)));
      if (await candidate.exists()) tokFile = candidate;
    }

    modelFile ??= onnxFiles.where((f) => p.basename(f.path).toLowerCase() == 'model.onnx').firstOrNull ?? onnxFiles.firstOrNull;
    tokFile ??=
        tokenizerFiles.where((f) => p.basename(f.path).toLowerCase() == 'tokenizer.json').firstOrNull ??
        tokenizerFiles.where((f) => p.basename(f.path).toLowerCase() == 'vocab.txt').firstOrNull ??
        tokenizerFiles.firstOrNull;

    if (modelFile == null || tokFile == null) {
      throw const ModelCompatibilityException('ONNX model ZIP must include a .onnx model file and tokenizer.json or vocab.txt.');
    }

    onProgress?.call('Validating ONNX graph and tokenizer...');
    final tokText = await tokFile.readAsString(encoding: utf8);
    if (tokText.trim().isEmpty) {
      throw const ModelCompatibilityException('Tokenizer file inside ZIP bundle is empty.');
    }
    if (p.basename(tokFile.path).toLowerCase().endsWith('.txt')) {
      OnnxTokenizer.fromVocabTxt(tokText);
    } else {
      OnnxTokenizer.fromTokenizerJson(tokText);
    }

    final inspection = await _validateOnnxFile(modelFile);

    onProgress?.call('Verifying SHA-256 checksum...');
    final modelSha = await _computeFileSha256(modelFile);
    if (manifest?.checksum != null && manifest!.checksum!.length == 64 && manifest.checksum != modelSha) {
      throw ModelCompatibilityException(
        'ONNX model failed SHA-256 verification. Expected ${manifest.checksum}, got $modelSha.',
      );
    }

    final catalogMatch = _matchOnnxCatalog(manifestId: manifest?.id, sha256Hex: modelSha, zipFileName: zipFileName);

    final lowerZip = zipFileName.toLowerCase();
    final ModelRole resolvedRole;
    if (manifest != null && (manifest.role == ModelRole.embedding || manifest.role == ModelRole.reranker)) {
      resolvedRole = manifest.role;
    } else if (catalogMatch != null) {
      resolvedRole = catalogMatch.role;
    } else if (lowerZip.contains('rerank')) {
      resolvedRole = ModelRole.reranker;
    } else if (preferredRole == ModelRole.reranker) {
      resolvedRole = ModelRole.reranker;
    } else {
      resolvedRole = ModelRole.embedding;
    }

    final modelId = _resolveSafeModelId(
      preferredId: catalogMatch?.id ?? manifest?.id,
      fallbackPrefix: 'zip_${resolvedRole.storageKey}',
      isCatalogId: catalogMatch != null,
    );

    final root = await _storageRootProvider();
    final targetDir = Directory(p.join(root.path, 'models', resolvedRole.storageKey, modelId));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final destModelFile = File(p.join(targetDir.path, 'model.onnx'));
    final destTokFile = File(p.join(targetDir.path, p.basename(tokFile.path)));
    await _moveFile(modelFile, destModelFile);
    await _moveFile(tokFile, destTokFile);

    final totalSize = await destModelFile.length() + await destTokFile.length();
    final inferredE5 = resolvedRole == ModelRole.embedding && (lowerZip.contains('e5') || (manifest?.name.toLowerCase().contains('e5') ?? false));
    final inferredMiniLm = lowerZip.contains('minilm');

    final resolvedDims = resolvedRole == ModelRole.embedding
        ? (manifest?.embeddingDimensions ?? catalogMatch?.embeddingDimensions ?? inspection?.inferredOutputDimensions ?? 384)
        : null;
    final resolvedMaxSeq = manifest?.maxSequenceLength ?? catalogMatch?.maxSequenceLength ?? (inferredMiniLm ? 128 : 512);
    final resolvedPooling = manifest != null
        ? manifest.poolingStrategy
        : (catalogMatch?.poolingStrategy ?? EmbeddingPoolingStrategy.mean);
    final resolvedQueryPrefix = manifest?.queryPrefix ?? catalogMatch?.queryPrefix ?? (inferredE5 ? 'query: ' : null);
    final resolvedPassagePrefix = manifest?.passagePrefix ?? catalogMatch?.passagePrefix ?? (inferredE5 ? 'passage: ' : null);
    final resolvedArch =
        manifest?.modelArchitecture ??
        catalogMatch?.architecture ??
        (inferredE5 ? 'xlm-roberta-e5' : (inferredMiniLm ? 'bert-minilm' : 'onnx-transformer'));
    final resolvedName = manifest?.name.trim().isNotEmpty == true
        ? manifest!.name.trim()
        : (catalogMatch?.name ?? _cleanZipDisplayName(zipFileName));

    final asset = ModelAsset(
      id: modelId,
      name: resolvedName,
      role: resolvedRole,
      format: ModelFormat.onnx,
      modelPath: destModelFile.path,
      tokenizerPath: destTokFile.path,
      modelSize: totalSize,
      modelArchitecture: resolvedArch,
      quantization: manifest?.quantization ?? catalogMatch?.quantization ?? 'ONNX',
      license: manifest?.license ?? catalogMatch?.license ?? 'Local ZIP import',
      checksum: modelSha,
      downloadSource: zipImportSource,
      embeddingDimensions: resolvedDims,
      maxSequenceLength: resolvedMaxSeq,
      poolingStrategy: resolvedPooling,
      queryPrefix: resolvedQueryPrefix,
      passagePrefix: resolvedPassagePrefix,
      installedAt: DateTime.now().toUtc(),
    );

    await _modelRepository.upsertModel(asset);
    if (setAsActive) {
      await _modelRepository.setActiveModelForRole(resolvedRole, asset.id);
    }
    return asset;
  }

  Future<ModelAsset> _installTrainedDataBundle({
    required Directory contentRoot,
    required List<File> trainedDataFiles,
    required ModelBundleManifest? manifest,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    File? packFile;
    if (manifest?.modelFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.modelFile!)));
      if (await candidate.exists()) packFile = candidate;
    }
    packFile ??= trainedDataFiles.firstOrNull;
    if (packFile == null) {
      throw const ModelCompatibilityException('OCR ZIP bundle does not contain a .traineddata file.');
    }

    onProgress?.call('Verifying Tesseract OCR pack...');
    final fileName = p.basename(packFile.path);
    await _validateTrainedDataFile(packFile, fileName: fileName);
    final sha = await _computeFileSha256(packFile);
    if (manifest?.checksum != null && manifest!.checksum!.length == 64 && manifest.checksum != sha) {
      throw ModelCompatibilityException('OCR pack failed SHA-256 verification. Expected ${manifest.checksum}, got $sha.');
    }

    final rawCode = (manifest?.queryPrefix != null && manifest!.queryPrefix!.trim().isNotEmpty)
        ? manifest.queryPrefix!.trim().toLowerCase()
        : p.basenameWithoutExtension(fileName).trim().toLowerCase();
    final safeCode = OcrLanguageCatalog.normalizeToIso3(rawCode.replaceAll(RegExp(r'[^a-z0-9_]+'), ''));
    if (safeCode.isEmpty || safeCode.length > 16) {
      throw const ModelCompatibilityException('Could not determine a valid ISO language code from the .traineddata file.');
    }

    final tessdataDir = await _ocrLanguagePackManager.resolveTessdataDirectory(create: true);
    final destFile = File(p.join(tessdataDir.path, '$safeCode.traineddata'));
    await _moveFile(packFile, destFile);
    final size = await destFile.length();

    final catalogEntry = OcrLanguagePackCatalog.findFastPackForLanguage(safeCode);
    final modelId = catalogEntry?.id ?? 'zip_ocr_$safeCode';

    // Remove replaced pack records for the same language code.
    final existingOcr = await _modelRepository.getModels(role: ModelRole.ocr);
    for (final item in existingOcr) {
      if (item.id == modelId || item.format != ModelFormat.traineddata) continue;
      if (OcrLanguagePackManager.languageCodeForAsset(item) == safeCode) {
        await _modelRepository.deleteModel(item.id);
      }
    }

    final displayLang = OcrLanguageCatalog.displayNameFor(safeCode);
    final asset = ModelAsset(
      id: modelId,
      name: manifest?.name.trim().isNotEmpty == true ? manifest!.name.trim() : (catalogEntry?.name ?? '$displayLang OCR'),
      role: ModelRole.ocr,
      format: ModelFormat.traineddata,
      modelPath: destFile.path,
      modelSize: size,
      modelArchitecture: manifest?.modelArchitecture ?? 'tesseract-lstm',
      quantization: manifest?.quantization ?? 'TrainedData',
      license: manifest?.license ?? 'Apache-2.0',
      checksum: sha,
      downloadSource: zipImportSource,
      queryPrefix: safeCode,
      installedAt: DateTime.now().toUtc(),
    );
    await _modelRepository.upsertModel(asset);
    return asset;
  }

  Future<ModelAsset> _installChatLlmBundle({
    required Directory contentRoot,
    required List<File> ggufFiles,
    required List<File> litertFiles,
    required String zipFileName,
    required ModelBundleManifest? manifest,
    required bool setAsActive,
    ModelZipImportProgressCallback? onProgress,
  }) async {
    File? modelFile;
    if (manifest?.modelFile != null) {
      final candidate = File(p.join(contentRoot.path, p.basename(manifest!.modelFile!)));
      if (await candidate.exists()) modelFile = candidate;
    }
    modelFile ??= ggufFiles.firstOrNull ?? litertFiles.firstOrNull;
    if (modelFile == null) {
      throw const ModelCompatibilityException('Chat LLM ZIP bundle does not contain a .gguf or .litertlm file.');
    }

    final baseName = p.basename(modelFile.path);
    final format = baseName.toLowerCase().endsWith('.litertlm') ? ModelFormat.litertlm : ModelFormat.gguf;

    onProgress?.call('Inspecting ${format.displayLabel} header...');
    final metadata = format == ModelFormat.litertlm
        ? await _liteRtLmInspector.inspectFile(modelFile, fileName: baseName)
        : await _ggufInspector.inspectFile(modelFile);

    onProgress?.call('Verifying SHA-256 checksum...');
    final modelSha = await _computeFileSha256(modelFile);
    if (manifest?.checksum != null && manifest!.checksum!.length == 64 && manifest.checksum != modelSha) {
      throw ModelCompatibilityException(
        'Chat LLM model failed SHA-256 verification. Expected ${manifest.checksum}, got $modelSha.',
      );
    }

    final catalogMatch = _matchChatLlmCatalog(manifestId: manifest?.id, sha256Hex: modelSha);
    final modelId = _resolveSafeModelId(
      preferredId: catalogMatch?.id ?? manifest?.id,
      fallbackPrefix: format == ModelFormat.litertlm ? 'zip_litertlm' : 'zip_gguf',
      isCatalogId: catalogMatch != null,
    );

    final root = await _storageRootProvider();
    final targetDir = Directory(p.join(root.path, 'models', ModelRole.chatLlm.storageKey, modelId));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final destFile = File(p.join(targetDir.path, baseName));
    await _moveFile(modelFile, destFile);
    final size = await destFile.length();

    final resolvedQuant = manifest?.quantization ??
        (metadata.quantization != 'Unknown'
            ? metadata.quantization
            : (GgufFileType.inferFromFileName(baseName) ?? format.displayLabel));
    final resolvedName = manifest?.name.trim().isNotEmpty == true
        ? manifest!.name.trim()
        : (catalogMatch?.name ?? metadata.modelName ?? _cleanZipDisplayName(zipFileName));

    final asset = ModelAsset(
      id: modelId,
      name: resolvedName,
      role: ModelRole.chatLlm,
      format: format,
      modelPath: destFile.path,
      modelSize: size,
      modelArchitecture: manifest?.modelArchitecture ?? metadata.architecture,
      quantization: resolvedQuant,
      license: manifest?.license ?? catalogMatch?.license ?? (metadata.license ?? 'Local ZIP import'),
      checksum: modelSha,
      downloadSource: zipImportSource,
      maxSequenceLength: manifest?.maxSequenceLength ?? metadata.maxContextLength,
      metadataJson: metadata.toJsonString(),
      installedAt: DateTime.now().toUtc(),
    );

    await _modelRepository.upsertModel(asset);
    await _localLlmModelManager.ensureDefaultConfigForAsset(asset: asset, metadata: metadata);
    if (setAsActive) {
      await _modelRepository.setActiveModelForRole(ModelRole.chatLlm, asset.id);
    }
    return asset;
  }

  Future<OnnxModelInspection?> _validateOnnxFile(File file) async {
    final size = await file.length();
    if (size < 16) {
      throw const ModelCompatibilityException('Model file is too small to be a valid ONNX protobuf.');
    }

    final raf = await file.open();
    try {
      final header = await raf.read(16);
      if (header.length >= 4 && header[0] == 0x47 && header[1] == 0x47 && header[2] == 0x55 && header[3] == 0x46) {
        throw const ModelCompatibilityException('Model file inside ZIP is a GGUF binary rather than an ONNX model.');
      }
      final asciiStart = latin1.decode(header, allowInvalid: true).trimLeft().toLowerCase();
      if (asciiStart.startsWith('<!doctype') || asciiStart.startsWith('<html')) {
        throw const ModelCompatibilityException('Model file inside ZIP is an HTML page rather than a binary ONNX model.');
      }
    } finally {
      await raf.close();
    }

    if (_onnxBackend != null) {
      try {
        return await _onnxBackend.inspectModel(file.path);
      } catch (e) {
        if (e is ModelCompatibilityException) rethrow;
        final text = '$e';
        if (!text.contains('MissingPluginException')) {
          throw ModelCompatibilityException('ONNX Runtime rejected model file: $e');
        }
      }
    }
    return null;
  }

  static Future<void> _validateTrainedDataFile(File file, {required String fileName}) async {
    final size = await file.length();
    if (size < 64) {
      throw ModelCompatibilityException('File "$fileName" is too small ($size bytes) to be a valid Tesseract .traineddata pack.');
    }
    final raf = await file.open();
    try {
      final header = await raf.read(32);
      final ascii = latin1.decode(header, allowInvalid: true).trimLeft().toLowerCase();
      if (ascii.startsWith('<!doctype') || ascii.startsWith('<html') || ascii.startsWith('{')) {
        throw ModelCompatibilityException('File "$fileName" appears to be HTML/JSON rather than a binary Tesseract .traineddata pack.');
      }
      if (header.length >= 4 && header[0] == 0x47 && header[1] == 0x47 && header[2] == 0x55 && header[3] == 0x46) {
        throw const ModelCompatibilityException('This file is a GGUF Chat LLM, not a Tesseract .traineddata OCR pack.');
      }
    } finally {
      await raf.close();
    }
  }

  ModelCatalogEntry? _matchOnnxCatalog({String? manifestId, required String sha256Hex, required String zipFileName}) {
    if (manifestId != null && manifestId.isNotEmpty) {
      final byId = EmbeddingModelCatalog.findById(manifestId);
      if (byId != null) return byId;
    }
    for (final entry in EmbeddingModelCatalog.entries) {
      if (entry.expectedSha256 != null && entry.expectedSha256!.toLowerCase() == sha256Hex) {
        return entry;
      }
    }
    final normalizedZipSlug = _slugify(_cleanZipDisplayName(zipFileName));
    if (normalizedZipSlug.isNotEmpty) {
      for (final entry in EmbeddingModelCatalog.entries) {
        if (_slugify(entry.name) == normalizedZipSlug || _slugify(entry.id) == normalizedZipSlug) {
          return entry;
        }
      }
    }
    return null;
  }

  ModelCatalogEntry? _matchVlmCatalog({String? manifestId, required String zipFileName, required String modelFileName}) {
    if (manifestId != null && manifestId.isNotEmpty) {
      final byId = VlmOcrCatalog.findById(manifestId);
      if (byId != null) return byId;
    }
    final normalizedZipSlug = _slugify(_cleanZipDisplayName(zipFileName));
    final lowerModel = modelFileName.toLowerCase();
    for (final entry in VlmOcrCatalog.entries) {
      if (_slugify(entry.name) == normalizedZipSlug || _slugify(entry.id) == normalizedZipSlug) {
        return entry;
      }
      final files = entry.bundleFiles ?? const [];
      if (files.any((bf) => bf.relativePath.toLowerCase() == lowerModel)) {
        return entry;
      }
    }
    return null;
  }

  ModelCatalogEntry? _matchChatLlmCatalog({String? manifestId, required String sha256Hex}) {
    if (manifestId != null && manifestId.isNotEmpty) {
      final byId = LocalLlmCatalog.findById(manifestId);
      if (byId != null) return byId;
    }
    for (final entry in LocalLlmCatalog.entries) {
      if (entry.expectedSha256 != null && entry.expectedSha256!.toLowerCase() == sha256Hex) {
        return entry;
      }
    }
    return null;
  }

  String _resolveSafeModelId({required String? preferredId, required String fallbackPrefix, required bool isCatalogId}) {
    if (isCatalogId && preferredId != null && _safeModelIdPattern.hasMatch(preferredId)) {
      return preferredId;
    }
    return '${fallbackPrefix}_${_uuid.v4().substring(0, 8)}';
  }

  static String _cleanZipDisplayName(String zipFileName) {
    var name = p.basenameWithoutExtension(zipFileName).trim();
    name = name.replaceAll(RegExp(r'(_vlm_ocr|_onnx|_model|_bundle)$', caseSensitive: false), '');
    name = name.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    return name.isEmpty ? 'Imported Model' : name;
  }

  static String _slugify(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
  }

  static Future<void> _moveFile(File source, File destination) async {
    await destination.parent.create(recursive: true);
    if (await destination.exists()) {
      await destination.delete();
    }
    try {
      await source.rename(destination.path);
    } on FileSystemException {
      // Cross-device rename fallback.
      await source.copy(destination.path);
      try {
        await source.delete();
      } catch (_) {}
    }
  }

  static Future<String> _computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }
}
