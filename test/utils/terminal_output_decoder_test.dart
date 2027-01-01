import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/utils/terminal_output_decoder.dart';

void main() {
  group('TerminalOutputDecoder', () {
    test('decodes umlauts and emoji split byte-by-byte across chunks', () {
      final output = StringBuffer();
      final decoder = TerminalOutputDecoder(onText: output.write);
      const text = 'äöüÄÖÜß € 😀 héllo wörld\r\n';
      final bytes = utf8.encode(text);
      for (final byte in bytes) {
        decoder.add(Uint8List.fromList(<int>[byte]));
      }
      decoder.close();
      expect(output.toString(), text);
      expect(output.toString(), isNot(contains('\uFFFD')));
    });

    test('decodes every two-chunk split position losslessly', () {
      const text = 'Größe: 12 € — 日本語 😀 ß';
      final bytes = utf8.encode(text);
      for (var split = 0; split <= bytes.length; split++) {
        final output = StringBuffer();
        final decoder = TerminalOutputDecoder(onText: output.write);
        decoder.add(bytes.sublist(0, split));
        decoder.add(bytes.sublist(split));
        decoder.close();
        expect(output.toString(), text, reason: 'split at $split');
      }
    });

    test('handles rapid large output delivered in many small chunks', () {
      final output = StringBuffer();
      final decoder = TerminalOutputDecoder(onText: output.write);
      final text =
          List<String>.generate(200, (i) => 'Zeile $i: äöü €\n').join();
      final bytes = utf8.encode(text);
      const chunkSize = 7;
      for (var i = 0; i < bytes.length; i += chunkSize) {
        final end = i + chunkSize > bytes.length ? bytes.length : i + chunkSize;
        decoder.add(bytes.sublist(i, end));
      }
      decoder.close();
      expect(output.toString(), text);
    });

    test('independent decoders do not share buffered state', () {
      final stdoutOut = StringBuffer();
      final stderrOut = StringBuffer();
      final stdoutDecoder = TerminalOutputDecoder(onText: stdoutOut.write);
      final stderrDecoder = TerminalOutputDecoder(onText: stderrOut.write);
      final stdoutBytes = utf8.encode('ä');
      // Leave stdout mid-sequence, then feed stderr: stderr must not be
      // polluted by stdout's buffered lead byte.
      stdoutDecoder.add(stdoutBytes.sublist(0, 1));
      stderrDecoder.add(utf8.encode('ok'));
      stderrDecoder.close();
      stdoutDecoder.add(stdoutBytes.sublist(1));
      stdoutDecoder.close();
      expect(stderrOut.toString(), 'ok');
      expect(stdoutOut.toString(), 'ä');
    });

    test('close flushes an incomplete trailing sequence as replacement', () {
      final output = StringBuffer();
      final decoder = TerminalOutputDecoder(onText: output.write);
      decoder.add(utf8.encode('abc'));
      // Lone lead byte of a 2-byte sequence, never completed.
      decoder.add(Uint8List.fromList(<int>[0xC3]));
      decoder.close();
      expect(output.toString(), startsWith('abc'));
      expect(output.toString(), contains('\uFFFD'));
    });

    test('ignores empty chunks and input after close', () {
      final output = StringBuffer();
      final decoder = TerminalOutputDecoder(onText: output.write);
      decoder.add(const <int>[]);
      decoder.add(utf8.encode('x'));
      decoder.close();
      decoder.add(utf8.encode('y'));
      decoder.close();
      expect(output.toString(), 'x');
    });
  });
}
