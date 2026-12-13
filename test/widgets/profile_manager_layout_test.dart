import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssh_app/models/ssh_profile.dart';
import 'package:ssh_app/providers/ssh_provider.dart';
import 'package:ssh_app/services/config_repository.dart';
import 'package:ssh_app/services/config_service.dart';
import 'package:ssh_app/widgets/profile_manager.dart';

void _setPhoneSurface(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(360, 800);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await ConfigService.init();
  });

  testWidgets(
    'edit profile dialog with long jump-host label does not overflow',
    (WidgetTester tester) async {
      _setPhoneSurface(tester);

      final List<FlutterErrorDetails> overflowErrors = <FlutterErrorDetails>[];
      final FlutterExceptionHandler? originalHandler = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (details.exceptionAsString().contains('overflowed')) {
          overflowErrors.add(details);
        } else {
          originalHandler?.call(details);
        }
      };
      addTearDown(() {
        FlutterError.onError = originalHandler;
      });

      final SSHProfile editTarget = SSHProfile(
        id: 'edit-me',
        name: 'Lukas',
        host: '192.168.178.69',
        username: 'lukas',
      );
      final SSHProfile longJumpHost = SSHProfile(
        id: 'jump-long',
        name: 'Very Long Jump Host Name For Overflow',
        host: 'bastion.example.internal.corp.lan',
        username: 'jump',
      );

      final SSHProvider ssh = SSHProvider(config: FakeConfigRepository());
      ssh.profiles = <SSHProfile>[editTarget, longJumpHost];

      await tester.pumpWidget(
        ChangeNotifierProvider<SSHProvider>.value(
          value: ssh,
          child: MaterialApp(
            home: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: TextButton(
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (BuildContext _) => const ProfileManager(),
                      );
                    },
                    child: const Text('Open profiles'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open profiles'));
      await tester.pumpAndSettle();

      expect(find.text('Lukas'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.edit).first);
      await tester.pumpAndSettle();

      expect(find.text('Edit Profile'), findsOneWidget);
      expect(find.text('Via jump host'), findsOneWidget);
      expect(find.text('None (direct)'), findsOneWidget);
      expect(overflowErrors, isEmpty);
    },
  );
}
