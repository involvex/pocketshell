import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/services/widget_launch_handler.dart';

void main() {
  test('parses agent deep link with sessionId', () {
    final action = WidgetLaunchHandler.parseUri(
      Uri.parse(
        'sshapp://widget/agent?profileId=abc&sessionId=ses_1',
      ),
    );
    expect(action, isNotNull);
    expect(action!.kind, WidgetLaunchKind.agent);
    expect(action.profileId, 'abc');
    expect(action.sessionId, 'ses_1');
  });

  test('parses ssh deep link without sessionId', () {
    final action = WidgetLaunchHandler.parseUri(
      Uri.parse('sshapp://widget/ssh?profileId=xyz'),
    );
    expect(action, isNotNull);
    expect(action!.kind, WidgetLaunchKind.ssh);
    expect(action.sessionId, isNull);
  });
}
