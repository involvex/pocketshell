import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/utils/terminal_scrollback.dart';
import 'package:xterm/xterm.dart';

void main() {
  test('extracts written scrollback text', () {
    final terminal = Terminal(maxLines: 100);
    terminal.write('hello\r\nworld\r\n');
    final text = terminalScrollbackText(terminal);
    expect(text.contains('hello'), isTrue);
    expect(text.contains('world'), isTrue);
  });

  test('returns empty string for blank terminal', () {
    final terminal = Terminal(maxLines: 100);
    expect(terminalScrollbackText(terminal), isEmpty);
  });
}
