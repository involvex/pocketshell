/// Shell used when quoting filled snippet placeholder values.
enum SnippetShellKind {
  bash,
  powershell,
}

/// One `${n:label}` (or `${n}`) slot in a snippet template.
class SnippetPlaceholder {
  const SnippetPlaceholder({
    required this.index,
    required this.label,
    required this.raw,
  });

  /// Numeric index from the template (`1` in `${1:host}`).
  final int index;

  /// Display label (`host` in `${1:host}`), or `Value N` when omitted.
  final String label;

  /// Exact matched token, used for replacement.
  final String raw;
}

final RegExp _placeholderPattern = RegExp(r'\$\{(\d+)(?::([^}]*))?\}');

/// Whether [content] contains at least one placeholder token.
bool snippetHasPlaceholders(String content) =>
    _placeholderPattern.hasMatch(content);

/// Unique placeholders in template order (first occurrence wins per index).
List<SnippetPlaceholder> parseSnippetPlaceholders(String content) {
  final seen = <int>{};
  final result = <SnippetPlaceholder>[];
  for (final match in _placeholderPattern.allMatches(content)) {
    final index = int.parse(match.group(1)!);
    if (!seen.add(index)) {
      continue;
    }
    final labelGroup = match.group(2);
    final label = (labelGroup != null && labelGroup.trim().isNotEmpty)
        ? labelGroup.trim()
        : 'Value $index';
    result.add(
      SnippetPlaceholder(
        index: index,
        label: label,
        raw: match.group(0)!,
      ),
    );
  }
  result.sort((a, b) => a.index.compareTo(b.index));
  return result;
}

/// Quotes [value] so it is safe to inject into the target shell.
String quoteForSnippetShell(String value, SnippetShellKind shell) {
  switch (shell) {
    case SnippetShellKind.powershell:
      return "'${value.replaceAll("'", "''")}'";
    case SnippetShellKind.bash:
      return "'${value.replaceAll("'", r"'\''")}'";
  }
}

/// Infers quoting rules from a snippet [category] (`PowerShell` → PowerShell).
SnippetShellKind snippetShellForCategory(String category) {
  final normalized = category.trim().toLowerCase();
  if (normalized == 'powershell' || normalized == 'windows') {
    return SnippetShellKind.powershell;
  }
  return SnippetShellKind.bash;
}

/// Replaces placeholders using [valuesByIndex]. Values are quoted for [shell].
///
/// Missing indices keep the original `${n:label}` token.
String expandSnippetPlaceholders(
  String content,
  Map<int, String> valuesByIndex, {
  required SnippetShellKind shell,
  bool quoteValues = true,
}) {
  return content.replaceAllMapped(_placeholderPattern, (match) {
    final index = int.parse(match.group(1)!);
    final value = valuesByIndex[index];
    if (value == null) {
      return match.group(0)!;
    }
    if (!quoteValues) {
      return value;
    }
    return quoteForSnippetShell(value, shell);
  });
}
