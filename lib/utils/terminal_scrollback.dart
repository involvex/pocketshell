import 'package:xterm/xterm.dart';

import 'terminal_clipboard.dart';

/// Extracts the full terminal buffer (including scrollback) as plain text.
///
/// Trailing empty lines are trimmed. Cell NULs are skipped; CR is normalized
/// via [TerminalClipboard.sanitize].
String terminalScrollbackText(Terminal terminal) {
  final Buffer buffer = terminal.buffer;
  final List<String> lines = <String>[];
  for (var y = 0; y < buffer.height; y++) {
    final BufferLine line = buffer.lines[y];
    final StringBuffer text = StringBuffer();
    for (var x = 0; x < line.length; x++) {
      final int codePoint = line.getCodePoint(x);
      if (codePoint == 0) {
        continue;
      }
      text.writeCharCode(codePoint);
    }
    lines.add(text.toString().trimRight());
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  return TerminalClipboard.sanitize(lines.join('\n'));
}
