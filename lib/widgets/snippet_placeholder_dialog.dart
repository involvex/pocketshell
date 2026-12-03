import 'package:material_ui/material_ui.dart';

import '../utils/snippet_placeholder_utils.dart';

/// Prompts for each `${n:label}` in [template] and returns expanded content.
///
/// Returns `null` when cancelled. Empty values are allowed.
Future<String?> promptSnippetPlaceholders(
  BuildContext context, {
  required String template,
  required SnippetShellKind shell,
  String title = 'Fill snippet',
}) async {
  final placeholders = parseSnippetPlaceholders(template);
  if (placeholders.isEmpty) {
    return template;
  }

  return showDialog<String>(
    context: context,
    builder: (BuildContext context) {
      return _SnippetPlaceholderDialog(
        title: title,
        template: template,
        placeholders: placeholders,
        shell: shell,
      );
    },
  );
}

class _SnippetPlaceholderDialog extends StatefulWidget {
  const _SnippetPlaceholderDialog({
    required this.title,
    required this.template,
    required this.placeholders,
    required this.shell,
  });

  final String title;
  final String template;
  final List<SnippetPlaceholder> placeholders;
  final SnippetShellKind shell;

  @override
  State<_SnippetPlaceholderDialog> createState() =>
      _SnippetPlaceholderDialogState();
}

class _SnippetPlaceholderDialogState extends State<_SnippetPlaceholderDialog> {
  late final Map<int, TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    _controllers = <int, TextEditingController>{
      for (final p in widget.placeholders) p.index: TextEditingController(),
    };
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    final values = <int, String>{
      for (final entry in _controllers.entries) entry.key: entry.value.text,
    };
    final expanded = expandSnippetPlaceholders(
      widget.template,
      values,
      shell: widget.shell,
    );
    Navigator.of(context).pop(expanded);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (final placeholder in widget.placeholders)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TextField(
                  controller: _controllers[placeholder.index],
                  decoration: InputDecoration(
                    labelText: placeholder.label,
                    border: const OutlineInputBorder(),
                  ),
                  textInputAction: placeholder == widget.placeholders.last
                      ? TextInputAction.done
                      : TextInputAction.next,
                  onSubmitted: (_) {
                    if (placeholder == widget.placeholders.last) {
                      _submit();
                    }
                  },
                  autofocus: placeholder == widget.placeholders.first,
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Insert'),
        ),
      ],
    );
  }
}
