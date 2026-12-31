import 'dart:async';
import 'dart:convert';

/// Parsed Server-Sent Event frame (`event:` + concatenated `data:` lines).
class SseEvent {
  final String? event;
  final String data;

  const SseEvent({this.event, required this.data});
}

/// Decodes a UTF-8 HTTP byte stream into framed [SseEvent] items, handling
/// multi-byte UTF-8 boundaries, `\r\n` / `\n` newlines, comment lines (`:`),
/// and multi-line `data:` payloads cleanly.
Stream<SseEvent> parseSseStream(Stream<List<int>> byteStream) async* {
  String? currentEvent;
  final dataLines = <String>[];

  final lines = const Utf8Decoder(allowMalformed: true).bind(byteStream).transform(const LineSplitter());

  await for (final line in lines) {
    if (line.isEmpty) {
      if (dataLines.isNotEmpty) {
        yield SseEvent(event: currentEvent, data: dataLines.join('\n'));
        dataLines.clear();
        currentEvent = null;
      } else {
        currentEvent = null;
      }
      continue;
    }

    if (line.startsWith(':')) {
      // SSE comment / keep-alive heartbeat.
      continue;
    }

    if (line.startsWith('event:')) {
      currentEvent = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      var payload = line.substring(5);
      if (payload.startsWith(' ')) {
        payload = payload.substring(1);
      }
      dataLines.add(payload);
    }
  }

  // Flush final event if the stream closed without a trailing blank line.
  if (dataLines.isNotEmpty) {
    yield SseEvent(event: currentEvent, data: dataLines.join('\n'));
  }
}

/// Decodes an NDJSON byte stream (used by Ollama `/api/chat`) into non-empty
/// trimmed JSON lines.
Stream<String> parseNdjsonStream(Stream<List<int>> byteStream) async* {
  final lines = const Utf8Decoder(allowMalformed: true).bind(byteStream).transform(const LineSplitter());
  await for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.isNotEmpty) {
      yield trimmed;
    }
  }
}
