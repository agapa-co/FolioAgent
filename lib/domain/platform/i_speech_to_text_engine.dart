import 'dart:typed_data';

/// Formats a millisecond audio timestamp as `mm:ss` (or `h:mm:ss` when >= 1 hour).
String formatAudioTimestamp(int milliseconds) {
  final totalSec = (milliseconds < 0 ? 0 : milliseconds) ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Single timestamped speech segment produced by an offline ASR engine.
class AudioTranscriptSegment {
  final int startMs;
  final int endMs;
  final String text;
  final double confidence;

  const AudioTranscriptSegment({required this.startMs, required this.endMs, required this.text, this.confidence = 1.0});

  String get formattedStart => formatAudioTimestamp(startMs);
  String get formattedEnd => formatAudioTimestamp(endMs);
  String get rangeLabel => '[$formattedStart–$formattedEnd]';

  Map<String, Object?> toJson() => {'startMs': startMs, 'endMs': endMs, 'text': text, 'confidence': confidence};

  static AudioTranscriptSegment? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final start = (raw['startMs'] as num?)?.toInt();
    final end = (raw['endMs'] as num?)?.toInt();
    final text = raw['text']?.toString() ?? '';
    if (start == null || end == null || text.trim().isEmpty) return null;
    return AudioTranscriptSegment(
      startMs: start,
      endMs: end,
      text: text.trim(),
      confidence: (raw['confidence'] as num?)?.toDouble() ?? 1.0,
    );
  }
}

/// Offline audio transcription outcome containing timed segments and metadata.
class AudioTranscriptionResult {
  final List<AudioTranscriptSegment> segments;
  final int durationMs;
  final String? language;
  final String engineName;

  /// Normalized amplitude envelope peaks (`0.0..1.0`) for waveform scrubber rendering.
  final List<double> waveformPeaks;

  const AudioTranscriptionResult({
    this.segments = const [],
    this.durationMs = 0,
    this.language,
    this.engineName = 'offline-asr',
    this.waveformPeaks = const [],
  });
}

/// Pure-Dart contract for opt-in offline speech-to-text transcription (`ModelRole.speechToText`).
abstract interface class ISpeechToTextEngine {
  String get engineName;

  /// Whether a local quantized ONNX Whisper / Moonshine model pack is currently ready.
  bool get isReady;

  /// Transcribes raw audio bytes (`.mp3`, `.wav`, `.m4a`, `.ogg`, `.flac`) offline.
  Future<AudioTranscriptionResult> transcribeBytes({required Uint8List bytes, required String fileName, String? languageHint});

  Future<void> dispose();
}
