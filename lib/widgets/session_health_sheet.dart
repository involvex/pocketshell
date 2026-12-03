import 'package:material_ui/material_ui.dart';

import '../models/session_entry.dart';

/// Shows uptime, reconnects, last error, and active local forwards.
Future<void> showSessionHealthSheet(
  BuildContext context,
  SessionEntry session,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext context) {
      return SessionHealthSheet(session: session);
    },
  );
}

class SessionHealthSheet extends StatelessWidget {
  const SessionHealthSheet({required this.session, super.key});

  final SessionEntry session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connectedAt = session.connectedAt;
    final uptime = connectedAt == null
        ? '—'
        : _formatDuration(DateTime.now().difference(connectedAt));
    final lastActivity = session.lastActivityAt;
    final lastError = session.lastError;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              session.name,
              style: theme.textTheme.titleMedium,
            ),
            Text(
              '${session.profile.username}@${session.profile.host}:'
              '${session.profile.port}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            const SizedBox(height: 16),
            _HealthRow(
              icon: session.isConnected
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              label: 'Status',
              value: session.isConnected ? 'Connected' : 'Disconnected',
            ),
            _HealthRow(
              icon: Icons.timer_outlined,
              label: 'Uptime',
              value: uptime,
            ),
            _HealthRow(
              icon: Icons.sync,
              label: 'Reconnect attempts',
              value: '${session.reconnectAttempts}',
            ),
            _HealthRow(
              icon: Icons.touch_app_outlined,
              label: 'Last activity',
              value: lastActivity == null
                  ? '—'
                  : _formatRelative(lastActivity),
            ),
            if (lastError != null && lastError.isNotEmpty)
              _HealthRow(
                icon: Icons.warning_amber_outlined,
                label: 'Last error',
                value: lastError,
              ),
            const SizedBox(height: 8),
            Text(
              'Active local forwards',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            if (session.activeForwards.isEmpty)
              Text(
                'None',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.outline,
                ),
              )
            else
              ...session.activeForwards.map((active) {
                final rule = active.rule;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.swap_horiz, size: 20),
                  title: Text(rule.label.isEmpty ? 'Forward' : rule.label),
                  subtitle: Text(
                    'localhost:${rule.localPort} → '
                    '${rule.remoteHost}:${rule.remotePort}',
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  static String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    if (minutes > 0) {
      return '${minutes}m ${seconds}s';
    }
    return '${seconds}s';
  }

  static String _formatRelative(DateTime time) {
    final delta = DateTime.now().difference(time);
    if (delta.inSeconds < 5) {
      return 'just now';
    }
    if (delta.inMinutes < 1) {
      return '${delta.inSeconds}s ago';
    }
    if (delta.inHours < 1) {
      return '${delta.inMinutes}m ago';
    }
    return '${delta.inHours}h ago';
  }
}

class _HealthRow extends StatelessWidget {
  const _HealthRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                ),
                Text(value, style: Theme.of(context).textTheme.bodyMedium),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
