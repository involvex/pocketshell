import 'package:material_ui/material_ui.dart';

/// Shared SFTP transfer status banner with cancel support.
class SftpTransferBanner extends StatelessWidget {
  const SftpTransferBanner({
    required this.label,
    required this.onCancel,
    this.transferredBytes,
    this.totalBytes,
    this.queuedCount = 0,
    this.onClearQueue,
    super.key,
  });

  final String label;
  final int? transferredBytes;
  final int? totalBytes;
  final int queuedCount;
  final VoidCallback onCancel;
  final VoidCallback? onClearQueue;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool hasKnownTotal = totalBytes != null;
    final int currentBytes = transferredBytes ?? 0;
    final int? total = totalBytes;
    final int? percent = transferPercent(
      transferredBytes: currentBytes,
      totalBytes: total,
    );
    final double? progress = percent == null ? null : percent / 100.0;

    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    label,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (percent != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Text(
                      '$percent%',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                if (queuedCount > 0 && onClearQueue != null)
                  TextButton(
                    onPressed: onClearQueue,
                    child: const Text('Clear queue'),
                  ),
                TextButton(
                  onPressed: onCancel,
                  child: const Text('Cancel'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(value: progress),
            const SizedBox(height: 8),
            Text(
              hasKnownTotal
                  ? '${_formatBytes(currentBytes)} of ${_formatBytes(total!)}'
                      ' ($percent%)'
                  : 'Transferring ${_formatBytes(currentBytes)}',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// Percent complete for a transfer, or null when total is unknown.
int? transferPercent({
  required int transferredBytes,
  required int? totalBytes,
}) {
  if (totalBytes == null) {
    return null;
  }
  if (totalBytes <= 0) {
    return 100;
  }
  final ratio = transferredBytes.clamp(0, totalBytes) / totalBytes;
  return (ratio * 100).floor().clamp(0, 100);
}

String _formatBytes(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  const List<String> units = <String>['KB', 'MB', 'GB', 'TB'];
  double value = bytes / 1024;
  for (final String unit in units) {
    if (value < 1024 || unit == units.last) {
      return '${value.toStringAsFixed(value >= 10 ? 0 : 1)} $unit';
    }
    value /= 1024;
  }
  return '$bytes B';
}
