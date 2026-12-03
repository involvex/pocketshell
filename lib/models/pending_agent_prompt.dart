import 'package:uuid/uuid.dart';

import 'agent_prompt_attachment.dart';

/// A prompt waiting to send after the agent connection comes back.
class PendingAgentPrompt {
  PendingAgentPrompt({
    required this.text,
    List<AgentPromptAttachment>? attachments,
    String? id,
    DateTime? queuedAt,
  })  : id = id ?? const Uuid().v4(),
        attachments = List<AgentPromptAttachment>.unmodifiable(
          attachments ?? const <AgentPromptAttachment>[],
        ),
        queuedAt = queuedAt ?? DateTime.now();

  final String id;
  final String text;
  final List<AgentPromptAttachment> attachments;
  final DateTime queuedAt;

  String get preview {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      final count = attachments.length;
      if (count == 0) {
        return '(empty)';
      }
      return count == 1 ? '1 attachment' : '$count attachments';
    }
    if (trimmed.length <= 80) {
      return trimmed;
    }
    return '${trimmed.substring(0, 77)}...';
  }
}
