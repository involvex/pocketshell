import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/ssh_profile.dart';
import '../providers/agent_provider.dart';
import '../providers/ssh_provider.dart';
import '../screens/home_screen.dart';
import '../constants/agents.dart';
import '../utils/error_redaction.dart';

enum WidgetLaunchKind { ssh, agent }

class WidgetLaunchAction {
  const WidgetLaunchAction({
    required this.kind,
    required this.profileId,
    this.sessionId,
  });

  final WidgetLaunchKind kind;
  final String profileId;

  /// Optional OpenCode session to open after connecting (agent launches).
  final String? sessionId;
}

class WidgetLaunchHandler {
  static WidgetLaunchAction? parseUri(Uri? uri) {
    if (uri == null) {
      return null;
    }
    if (uri.scheme != 'sshapp' || uri.host != 'widget') {
      return null;
    }

    final profileId = uri.queryParameters['profileId'];
    if (profileId == null || profileId.isEmpty) {
      return null;
    }
    final sessionId = uri.queryParameters['sessionId'];
    final resolvedSession =
        (sessionId != null && sessionId.isNotEmpty) ? sessionId : null;

    final path = uri.path;
    if (path == '/ssh' || path == 'ssh') {
      return WidgetLaunchAction(
        kind: WidgetLaunchKind.ssh,
        profileId: profileId,
      );
    }
    if (path == '/agent' || path == 'agent') {
      return WidgetLaunchAction(
        kind: WidgetLaunchKind.agent,
        profileId: profileId,
        sessionId: resolvedSession,
      );
    }
    return null;
  }

  static Future<void> execute(
    BuildContext context,
    WidgetLaunchAction action, {
    void Function(AppTab tab)? onTabSelected,
  }) async {
    final ssh = Provider.of<SSHProvider>(context, listen: false);
    final agent = Provider.of<AgentProvider>(context, listen: false);

    SSHProfile? profile;
    for (final p in ssh.profiles) {
      if (p.id == action.profileId) {
        profile = p;
        break;
      }
    }

    if (profile == null || profile.isServer) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile not found'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    try {
      switch (action.kind) {
        case WidgetLaunchKind.ssh:
          final entry =
              ssh.createSessionFromProfile(profile, name: profile.name);
          await ssh.connectSession(entry.id);
          onTabSelected?.call(AppTab.client);
        case WidgetLaunchKind.agent:
          if (!kAgentsEnabled) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Agents are disabled in this build'),
                ),
              );
            }
            return;
          }
          final connection = await agent.connectFromProfile(profile);
          final preferredSession = action.sessionId;
          if (preferredSession != null &&
              connection.sessions.any((s) => s.id == preferredSession)) {
            await agent.selectSession(connection.id, preferredSession);
          } else {
            final recent =
                connection.sessions.where((s) => s.id != null).firstOrNull;
            if (recent?.id != null) {
              await agent.selectSession(connection.id, recent!.id!);
            }
          }
          onTabSelected?.call(AppTab.agents);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Connection failed: ${redactErrorForDisplay(e)}'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }
}
