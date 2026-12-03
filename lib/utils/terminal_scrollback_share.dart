import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:xterm/xterm.dart';

import 'package:ssh_app/constants/app_metadata.dart';
import 'package:ssh_app/utils/terminal_scrollback.dart';

/// Shares the full terminal scrollback as a text file via the system sheet.
Future<void> shareTerminalScrollback(
  BuildContext context,
  Terminal terminal, {
  String sessionName = 'session',
}) async {
  final text = terminalScrollbackText(terminal);
  if (text.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scrollback is empty')),
      );
    }
    return;
  }

  final safeName = sessionName
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_')
      .replaceAll(RegExp(r'\s+'), '_');
  final stamp = DateTime.now()
      .toIso8601String()
      .replaceAll(':', '-')
      .split('.')
      .first;
  final fileName =
      'pocketshell_${safeName.isEmpty ? 'session' : safeName}_$stamp.txt';

  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/$fileName');
  await file.writeAsString(text);

  Rect? origin;
  if (context.mounted) {
    final box = context.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      origin = box.localToGlobal(Offset.zero) & box.size;
    }
  }

  try {
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[
          XFile(file.path, mimeType: 'text/plain'),
        ],
        subject: '$kAppDisplayName scrollback',
        sharePositionOrigin: origin,
      ),
    );
  } finally {
    // ignore: unawaited_futures
    Future<void>.delayed(const Duration(seconds: 60), () async {
      if (await file.exists()) {
        await file.delete();
      }
    });
  }
}
