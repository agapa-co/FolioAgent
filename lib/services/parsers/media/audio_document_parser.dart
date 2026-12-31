import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:folio_agent/domain/documents/entities/extracted_document.dart';
import 'package:folio_agent/domain/documents/contracts/i_document_parser.dart';
import 'package:folio_agent/domain/platform/i_speech_to_text_engine.dart';

/// Offline audio & voice memo parser supporting `.mp3`, `.wav`, `.m4a`, `.ogg`, `.flac`
///.
///
/// Uses an opt-in [ISpeechToTextEngine] (`ModelRole.speechToText` quantized ONNX Whisper / Moonshine)
/// when installed, recording exact `[startMs, endMs]` chunk spans so search hits and AI `[1]`
/// citations jump straight to `[mm:ss]` inside `AudioTranscriptViewerScreen`.
class AudioDocumentParser implements IDocumentParser {
  static const Set<String> audioExtensions = {'mp3', 'wav', 'm4a', 'ogg', 'flac'};
  static const Set<String> audioMimeTypes = {
    'audio/mpeg',
    'audio/mp3',
    'audio/wav',
    'audio/x-wav',
    'audio/mp4',
    'audio/m4a',
    'audio/ogg',
    'audio/flac',
    'audio/x-flac',
  };

  final ISpeechToTextEngine? speechToTextEngine;

  const AudioDocumentParser({this.speechToTextEngine});

  @override
  String get id => 'audio';

  @override
  String get formatName => 'Audio & Voice Memo';

  @override
  Set<String> get supportedExtensions => audioExtensions;

  @override
  Set<String> get supportedMimeTypes => audioMimeTypes;

  @override
  int get maxFileBytes => 200 * 1024 * 1024; // 200 MB cap per audio file

  @override
  bool get runsInDedicatedWorker => true;

  @override
  bool canParse({required String fileName, required String mimeType}) {
    final lower = fileName.toLowerCase();
    final dot = lower.lastIndexOf('.');
    final ext = dot >= 0 ? lower.substring(dot + 1) : '';
    return audioExtensions.contains(ext) || audioMimeTypes.contains(mimeType.toLowerCase());
  }

  /// Parses audio bytes synchronously when pre-transcribed segments are provided,
  /// or extracts container duration/waveform peaks for instant metadata indexing.
  static ExtractedDocument buildFromTranscription({required String fileName, required AudioTranscriptionResult result}) {
    final rawBuf = StringBuffer();
    final blocks = <ExtractedBlock>[];

    for (var i = 0; i < result.segments.length; i++) {
      final seg = result.segments[i];
      final line = '${seg.rangeLabel} ${seg.text.trim()}';
      if (rawBuf.isNotEmpty) rawBuf.write('\n');
      final start = rawBuf.length;
      rawBuf.write(line);
      final end = rawBuf.length;

      blocks.add(
        ExtractedBlock(
          type: ExtractedBlockType.paragraph,
          text: seg.text.trim(),
          startOffset: start,
          endOffset: end,
          heading: '${seg.formattedStart} · $fileName',
          locationMetadata: {
            'kind': 'audio',
            'segmentIndex': i,
            'audioStartMs': seg.startMs,
            'audioEndMs': seg.endMs,
            'durationMs': result.durationMs,
            'asrEngine': result.engineName,
            if (result.language != null) 'language': result.language,
          },
        ),
      );
    }

    return ExtractedDocument(
      rawText: rawBuf.toString(),
      format: 'audio',
      encoding: 'pcm-transcript',
      title: fileName,
      metadata: {
        'durationMs': result.durationMs,
        'segmentCount': result.segments.length,
        'asrEngine': result.engineName,
        if (result.waveformPeaks.isNotEmpty) 'waveformPeaks': result.waveformPeaks,
      },
      blocks: blocks,
    );
  }

  /// Async transcription entry point invoked by [DocumentExtractionWorker] when an
  /// opt-in Speech-to-Text model pack is active.
  Future<ExtractedDocument> parseAsync(DocumentParseInput input) async {
    final engine = speechToTextEngine;
    if (engine != null && engine.isReady) {
      final transcription = await engine.transcribeBytes(bytes: input.bytes, fileName: input.fileName);
      if (transcription.segments.isNotEmpty) {
        return buildFromTranscription(fileName: input.fileName, result: transcription);
      }
    }
    return _parseSync(input);
  }

  @override
  FutureOr<ExtractedDocument> parse(DocumentParseInput input) {
    final engine = speechToTextEngine;
    if (engine != null && engine.isReady) {
      return parseAsync(input);
    }
    return _parseSync(input);
  }

  ExtractedDocument _parseSync(DocumentParseInput input) {
    final wavInfo = inspectWavHeader(input.bytes);
    final durationMs = wavInfo?.durationMs ?? 0;
    final peaks = wavInfo?.waveformPeaks ?? estimateByteEnvelopePeaks(input.bytes, bins: 64);

    // Check for optional embedded sidecar/metadata caption chunk (e.g. WAV LIST/INFO ICMT)
    final embeddedCaption = extractEmbeddedCommentText(input.bytes);
    if (embeddedCaption != null && embeddedCaption.trim().isNotEmpty) {
      return buildFromTranscription(
        fileName: input.fileName,
        result: AudioTranscriptionResult(
          durationMs: durationMs,
          engineName: 'embedded-metadata',
          waveformPeaks: peaks,
          segments: [AudioTranscriptSegment(startMs: 0, endMs: durationMs, text: embeddedCaption.trim())],
        ),
      );
    }

    return ExtractedDocument(
      rawText: '',
      format: 'audio',
      encoding: 'binary-audio',
      title: input.fileName,
      metadata: {'durationMs': durationMs, 'requiresSpeechToTextPack': true, 'waveformPeaks': peaks},
      blocks: const [],
    );
  }

  /// Inspects a RIFF/WAVE header in pure Dart to compute exact duration and waveform peaks.
  static ({int durationMs, List<double> waveformPeaks})? inspectWavHeader(Uint8List bytes) {
    if (bytes.length < 44) return null;
    if (bytes[0] != 0x52 || bytes[1] != 0x49 || bytes[2] != 0x46 || bytes[3] != 0x46) return null;
    if (bytes[8] != 0x57 || bytes[9] != 0x41 || bytes[10] != 0x56 || bytes[11] != 0x45) return null;

    final bd = ByteData.sublistView(bytes);
    var pos = 12;
    var channels = 1;
    var sampleRate = 16000;
    var bitsPerSample = 16;
    var dataOffset = -1;
    var dataLength = 0;

    while (pos + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
      final size = bd.getUint32(pos + 4, Endian.little);
      pos += 8;
      if (pos + size > bytes.length) break;
      if (id == 'fmt ' && size >= 16) {
        channels = math.max(1, bd.getUint16(pos + 2, Endian.little));
        sampleRate = math.max(1, bd.getUint32(pos + 4, Endian.little));
        bitsPerSample = math.max(8, bd.getUint16(pos + 14, Endian.little));
      } else if (id == 'data') {
        dataOffset = pos;
        dataLength = size;
      }
      pos += size + (size & 1);
    }

    if (dataOffset < 0 || dataLength <= 0) return null;
    final bytesPerFrame = channels * (bitsPerSample ~/ 8);
    if (bytesPerFrame <= 0) return null;
    final totalFrames = dataLength ~/ bytesPerFrame;
    final durationMs = (totalFrames * 1000) ~/ sampleRate;

    final peaks = <double>[];
    const bins = 64;
    if (bitsPerSample == 16 && totalFrames > 0) {
      final framesPerBin = math.max(1, totalFrames ~/ bins);
      for (var b = 0; b < bins; b++) {
        final startFrame = b * framesPerBin;
        if (startFrame >= totalFrames) break;
        final endFrame = math.min(totalFrames, startFrame + framesPerBin);
        final stride = math.max(1, (endFrame - startFrame) ~/ 64);
        var peak = 0.0;
        for (var f = startFrame; f < endFrame; f += stride) {
          final sample = bd.getInt16(dataOffset + f * bytesPerFrame, Endian.little).abs() / 32768.0;
          if (sample > peak) peak = sample;
        }
        peaks.add(peak.clamp(0.0, 1.0));
      }
    }
    return (durationMs: durationMs, waveformPeaks: peaks);
  }

  /// Computes a deterministic coarse amplitude envelope for compressed containers when not decoded.
  static List<double> estimateByteEnvelopePeaks(Uint8List bytes, {int bins = 64}) {
    if (bytes.isEmpty || bins <= 0) return const [];
    final step = math.max(1, bytes.length ~/ bins);
    final peaks = <double>[];
    for (var b = 0; b < bins; b++) {
      final start = b * step;
      if (start >= bytes.length) break;
      final end = math.min(bytes.length, start + step);
      var energy = 0.0;
      final stride = math.max(1, (end - start) ~/ 32);
      var count = 0;
      for (var i = start; i < end; i += stride) {
        energy += (bytes[i] - 128).abs() / 128.0;
        count += 1;
      }
      peaks.add((count == 0 ? 0.1 : energy / count).clamp(0.08, 1.0));
    }
    return peaks;
  }

  /// Extracts an optional `FOLIO_TRANSCRIPT:` UTF-8 metadata comment if present in a WAV chunk.
  static String? extractEmbeddedCommentText(Uint8List bytes) {
    final marker = utf8.encode('FOLIO_TRANSCRIPT:');
    if (bytes.length < marker.length + 1) return null;
    for (var i = 0; i <= bytes.length - marker.length; i++) {
      var match = true;
      for (var j = 0; j < marker.length; j++) {
        if (bytes[i + j] != marker[j]) {
          match = false;
          break;
        }
      }
      if (match) {
        final start = i + marker.length;
        var end = start;
        while (end < bytes.length && bytes[end] != 0 && end - start < 65536) {
          end += 1;
        }
        return utf8.decode(bytes.sublist(start, end), allowMalformed: true);
      }
    }
    return null;
  }
}
