import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/ssh_profile.dart';
import 'package:ssh_app/providers/ssh_provider.dart';
import 'package:ssh_app/services/config_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (MethodCall methodCall) async {
        return null;
      },
    );
  });

  group('SSHProvider Config Tests', () {
    late FakeConfigRepository fakeRepo;
    late SSHProvider provider;

    setUp(() {
      fakeRepo = FakeConfigRepository();
      provider = SSHProvider(config: fakeRepo);
    });

    test('loadConfig loads profiles and last session from repository',
        () async {
      final profile = SSHProfile(
        name: 'Server 1',
        host: '192.168.1.50',
        port: 22,
        username: 'ubuntu',
      );

      await fakeRepo.saveProfiles([profile.toJson()]);
      await fakeRepo.saveLastSession(profile.toJson());

      await provider.loadConfig();

      expect(provider.profiles.length, equals(1));
      expect(provider.profiles.first.name, equals('Server 1'));
      expect(provider.profiles.first.host, equals('192.168.1.50'));
      expect(provider.lastSession, isNotNull);
      expect(provider.lastSession!.name, equals('Server 1'));
    });

    test('saveProfile persists profile through repository', () async {
      final profile = SSHProfile(
        name: 'Server 2',
        host: '10.0.0.1',
        port: 2222,
        username: 'root',
      );

      await provider.saveProfile(profile);

      final storedProfiles = await fakeRepo.getProfiles();
      expect(storedProfiles.length, equals(1));
      expect(storedProfiles.first['name'], equals('Server 2'));
      expect(storedProfiles.first['port'], equals(2222));
    });

    test(
        'imported profiles survive reload and later saves (no stale overwrite)',
        () async {
      final existing = SSHProfile(
        id: 'orig',
        name: 'Original',
        host: '10.0.0.1',
        username: 'ubuntu',
      );
      await provider.saveProfile(existing);
      expect(provider.profiles, hasLength(1));

      // Simulate BackupService.applyImportedData writing straight to
      // storage while this provider is alive (the F-Droid loss scenario):
      // the imported profile exists only in storage until a reload.
      final imported = SSHProfile(
        id: 'imported-1',
        name: 'Imported',
        host: '10.0.0.9',
        username: 'lukas',
      );
      await fakeRepo.saveProfiles(<Map<String, dynamic>>[
        existing.toJson(),
        imported.toJson(),
      ]);

      // The fix: the import flow reloads the provider from storage.
      await provider.loadConfig();
      expect(
        provider.profiles.map((p) => p.id),
        containsAll(<String>['orig', 'imported-1']),
      );

      // A later save must not clobber the imported profile with a stale
      // in-memory list.
      final later = SSHProfile(
        id: 'later',
        name: 'Later',
        host: '10.0.0.10',
        username: 'ubuntu',
      );
      await provider.saveProfile(later);

      // Simulated restart with a brand-new provider over the same storage.
      final restarted = SSHProvider(config: fakeRepo);
      await restarted.loadConfig();
      expect(
        restarted.profiles.map((p) => p.id),
        containsAll(<String>['orig', 'imported-1', 'later']),
      );
      expect(restarted.profiles, hasLength(3));
    });

    test('one malformed stored profile does not abort loading the rest',
        () async {
      final good1 = SSHProfile(
        id: 'g1',
        name: 'Good 1',
        host: '10.0.0.1',
        username: 'ubuntu',
      );
      final good2 = SSHProfile(
        id: 'g2',
        name: 'Good 2',
        host: '10.0.0.2',
        username: 'ubuntu',
      );
      await fakeRepo.saveProfiles(<Map<String, dynamic>>[
        good1.toJson(),
        // Malformed entry (host is not a string) between the good ones.
        <String, dynamic>{'id': 'bad', 'host': 42, 'username': 'x'},
        good2.toJson(),
      ]);

      await provider.loadConfig();

      expect(provider.profiles.map((p) => p.id),
          containsAll(<String>['g1', 'g2']));
      expect(provider.profiles, hasLength(2));
    });

    test('stored profile without id or name loads with generated defaults',
        () async {
      await fakeRepo.saveProfiles(<Map<String, dynamic>>[
        <String, dynamic>{
          'host': '10.0.0.7',
          'username': 'ubuntu',
          'port': 2222.0,
        },
      ]);

      await provider.loadConfig();

      expect(provider.profiles, hasLength(1));
      expect(provider.profiles.single.id, isNotEmpty);
      expect(provider.profiles.single.name, '10.0.0.7');
      expect(provider.profiles.single.port, 2222);
    });

    test('deleteProfile removes profile from repository', () async {
      final profile = SSHProfile(
        id: 'p1',
        name: 'Server 3',
        host: '10.0.0.2',
        port: 22,
        username: 'admin',
      );

      await provider.saveProfile(profile);
      expect(provider.profiles.length, equals(1));

      await provider.deleteProfile('p1');
      expect(provider.profiles, isEmpty);

      final storedProfiles = await fakeRepo.getProfiles();
      expect(storedProfiles, isEmpty);
    });
  });
}
