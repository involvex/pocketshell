import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/utils/snippet_placeholder_utils.dart';

void main() {
  test('parses unique placeholders in index order', () {
    const template = r'ping -c 4 ${2:count} ${1:host} ${1:host}';
    final placeholders = parseSnippetPlaceholders(template);
    expect(placeholders, hasLength(2));
    expect(placeholders[0].index, 1);
    expect(placeholders[0].label, 'host');
    expect(placeholders[1].index, 2);
    expect(placeholders[1].label, 'count');
  });

  test('expands bash quoting for apostrophes', () {
    final expanded = expandSnippetPlaceholders(
      r'echo ${1:msg}',
      <int, String>{1: "it's"},
      shell: SnippetShellKind.bash,
    );
    expect(expanded, r"echo 'it'\''s'");
  });

  test('expands PowerShell quoting for apostrophes', () {
    final expanded = expandSnippetPlaceholders(
      r'Write-Output ${1:msg}',
      <int, String>{1: "it's"},
      shell: SnippetShellKind.powershell,
    );
    expect(expanded, "Write-Output 'it''s'");
  });

  test('infers shell from category', () {
    expect(
      snippetShellForCategory('PowerShell'),
      SnippetShellKind.powershell,
    );
    expect(snippetShellForCategory('Network'), SnippetShellKind.bash);
  });
}
