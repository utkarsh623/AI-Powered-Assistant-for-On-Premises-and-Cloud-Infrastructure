import 'dart:async';
import 'dart:convert';

class SseEvent {
  const SseEvent({required this.event, required this.data});

  final String event;
  final Map<String, dynamic> data;
}

/// Incremental Server-Sent Events parser safe across arbitrary UTF-8 chunk boundaries.
class SseStreamParser {
  final StringBuffer _buffer = StringBuffer();
  bool _previousEndedWithCr = false;

  Iterable<SseEvent> addChunk(String textChunk) sync* {
    if (textChunk.isEmpty) return;
    // A CRLF split across two network packets is a single line ending.
    if (_previousEndedWithCr && textChunk.startsWith('\n')) {
      textChunk = textChunk.substring(1);
    }
    _previousEndedWithCr = textChunk.endsWith('\r');
    final normalizedChunk = textChunk
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    _buffer.write(normalizedChunk);
    var buffered = _buffer.toString();

    var separatorIndex = buffered.indexOf('\n\n');
    while (separatorIndex != -1) {
      final rawFrame = buffered.substring(0, separatorIndex);
      buffered = buffered.substring(separatorIndex + 2);
      final parsed = _parseFrame(rawFrame);
      if (parsed != null) {
        yield parsed;
      }
      separatorIndex = buffered.indexOf('\n\n');
    }

    _buffer
      ..clear()
      ..write(buffered);
  }

  Iterable<SseEvent> flush() sync* {
    _previousEndedWithCr = false;
    final remaining = _buffer.toString().trim();
    _buffer.clear();
    if (remaining.isEmpty) {
      return;
    }
    final parsed = _parseFrame(remaining);
    if (parsed != null) {
      yield parsed;
    }
  }

  SseEvent? _parseFrame(String rawFrame) {
    if (rawFrame.trim().isEmpty) {
      return null;
    }
    var eventName = 'message';
    final dataLines = <String>[];

    for (final line in rawFrame.split('\n')) {
      if (line.startsWith(':')) {
        continue;
      }
      if (line.startsWith('event:')) {
        eventName = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        dataLines.add(line.substring(5).trimLeft());
      }
    }

    if (dataLines.isEmpty) {
      return null;
    }

    final payloadText = dataLines.join('\n').trim();
    if (payloadText.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(payloadText);
      if (decoded is Map<String, dynamic>) {
        return SseEvent(event: eventName, data: decoded);
      }
      return SseEvent(
        event: eventName,
        data: <String, dynamic>{'value': decoded},
      );
    } catch (_) {
      return SseEvent(
        event: eventName,
        data: <String, dynamic>{'raw': payloadText},
      );
    }
  }

  static Stream<SseEvent> transform(Stream<List<int>> byteStream) {
    final parser = SseStreamParser();
    final controller = StreamController<SseEvent>();
    late final StreamSubscription<String> sub;

    sub = byteStream
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          (chunk) {
            for (final evt in parser.addChunk(chunk)) {
              if (!controller.isClosed) {
                controller.add(evt);
              }
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) {
              controller.addError(error, stackTrace);
            }
          },
          onDone: () {
            for (final evt in parser.flush()) {
              if (!controller.isClosed) {
                controller.add(evt);
              }
            }
            if (!controller.isClosed) {
              controller.close();
            }
          },
        );

    controller.onCancel = () => sub.cancel();
    return controller.stream;
  }
}
