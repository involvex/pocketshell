import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/port_forward_rule.dart';

void main() {
  group('PortForwardRule reverse helpers', () {
    test('reverse summary and startable flags', () {
      final rule = PortForwardRule(
        localPort: 80,
        remoteHost: '127.0.0.1',
        remotePort: 8080,
        kind: PortForwardKind.remote,
      );
      expect(rule.isStartable, isTrue);
      expect(rule.summary, 'remote:8080 → 127.0.0.1:80');
    });

    test('dynamic socks preset binds 1080', () {
      expect(PortForwardRule.socksPreset.kind, PortForwardKind.dynamic);
      expect(PortForwardRule.socksPreset.localPort, 1080);
      expect(PortForwardRule.socksPreset.summary, 'SOCKS 127.0.0.1:1080');
    });
  });
}
