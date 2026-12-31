import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/ssh_profile.dart';

void main() {
  group('SSHProfile folder and tags', () {
    test('defaults folder to null and tags to empty', () {
      final profile = SSHProfile(
        name: 'win',
        host: 'h',
        username: 'u',
      );
      expect(profile.folder, isNull);
      expect(profile.tags, isEmpty);
    });

    test('normalizes folder and tags on construction', () {
      final profile = SSHProfile(
        name: 'win',
        host: 'h',
        username: 'u',
        folder: '  Work  ',
        tags: const <String>[' rdp ', '', 'Lab', 'RDP', 'lab'],
      );
      expect(profile.folder, 'Work');
      expect(profile.tags, <String>['rdp', 'Lab']);
      expect(
        () => profile.tags.add('extra'),
        throwsUnsupportedError,
      );
    });

    test('empty or whitespace folder becomes null', () {
      expect(
        SSHProfile(
          name: 'n',
          host: 'h',
          username: 'u',
          folder: '   ',
        ).folder,
        isNull,
      );
    });

    test('toJson omits unset folder and tags', () {
      final json = SSHProfile(
        name: 'n',
        host: 'h',
        username: 'u',
      ).toJson();
      expect(json.containsKey('folder'), isFalse);
      expect(json.containsKey('tags'), isFalse);
    });

    test('toJson emits folder and tags when set', () {
      final json = SSHProfile(
        name: 'n',
        host: 'h',
        username: 'u',
        folder: 'Work',
        tags: const <String>['rdp', 'lab'],
      ).toJson();
      expect(json['folder'], 'Work');
      expect(json['tags'], <String>['rdp', 'lab']);
    });

    test('fromJson defaults missing folder and tags', () {
      final profile = SSHProfile.fromJson(<String, dynamic>{
        'id': 'legacy',
        'name': 'n',
        'host': 'h',
        'username': 'u',
      });
      expect(profile.folder, isNull);
      expect(profile.tags, isEmpty);
    });

    test('fromJson round-trips folder and tags', () {
      final restored = SSHProfile.fromJson(
        SSHProfile(
          name: 'n',
          host: 'h',
          username: 'u',
          folder: 'Work',
          tags: const <String>['rdp', 'lab'],
        ).toJson(),
      );
      expect(restored.folder, 'Work');
      expect(restored.tags, <String>['rdp', 'lab']);
    });

    test('fromJson tolerates malformed tags', () {
      final nonList = SSHProfile.fromJson(<String, dynamic>{
        'id': 'p1',
        'name': 'n',
        'host': 'h',
        'username': 'u',
        'tags': 'rdp',
      });
      expect(nonList.tags, isEmpty);

      final mixed = SSHProfile.fromJson(<String, dynamic>{
        'id': 'p2',
        'name': 'n',
        'host': 'h',
        'username': 'u',
        'folder': 12,
        'tags': <Object>['rdp', 3, 'lab', true],
      });
      expect(mixed.folder, isNull);
      expect(mixed.tags, <String>['rdp', 'lab']);
    });

    test('copyWith sets folder and tags and can clear folder', () {
      final profile = SSHProfile(
        name: 'n',
        host: 'h',
        username: 'u',
        folder: 'Work',
        tags: const <String>['rdp'],
      );
      final updated = profile.copyWith(
        folder: 'Home',
        tags: const <String>['lab'],
      );
      expect(updated.folder, 'Home');
      expect(updated.tags, <String>['lab']);

      final cleared = updated.copyWith(clearFolder: true);
      expect(cleared.folder, isNull);
      expect(cleared.tags, <String>['lab']);
    });
  });
}
