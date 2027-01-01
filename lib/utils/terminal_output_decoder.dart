import 'dart:convert';

/// Stateful UTF-8 decoder for terminal output streams.
///
/// SSH transports deliver bytes in arbitrary chunks, so a multi-byte UTF-8
/// sequence (e.g. `ä`, `€`, emoji) can be split across two chunks. Decoding
/// each chunk independently with `utf8.decode` corrupts or drops those
/// characters. This decoder buffers incomplete trailing sequences via a
/// chunked conversion sink and only emits text once it is complete.
///
/// One instance must be used per independent byte stream (stdout and stderr
/// are decoded separately). Call [close] when the stream ends to flush any
/// trailing incomplete sequence (emitted as U+FFFD with malformed allowed).
class TerminalOutputDecoder {
  TerminalOutputDecoder({required void Function(String text) onText})
      : _sink = const Utf8Decoder(allowMalformed: true)
            .startChunkedConversion(_CallbackSink(onText));

  final ByteConversionSink _sink;
  bool _closed = false;

  /// Feeds one raw chunk from the transport. May emit zero or more strings
  /// to the callback once complete characters are available.
  void add(List<int> chunk) {
    if (_closed || chunk.isEmpty) {
      return;
    }
    _sink.add(chunk);
  }

  /// Flushes any buffered incomplete sequence and ends decoding.
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    _sink.close();
  }
}

class _CallbackSink extends StringConversionSink {
  _CallbackSink(this._onText);

  final void Function(String text) _onText;

  @override
  void add(String data) {
    if (data.isNotEmpty) {
      _onText(data);
    }
  }

  @override
  void addSlice(String string, int startUnit, int endUnit, bool isFinal) {
    add(string.substring(startUnit, endUnit));
  }

  @override
  void close() {}
}
