import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/ssh_profile.dart';
import 'package:ssh_app/utils/profile_filter_utils.dart';

SSHProfile _profile({
  required String id,
  required String name,
  String host = 'h',
  String username = 'u',
  bool isFavorite = false,
  String? folder,
  List<String> tags = const <String>[],
}) {
  return SSHProfile(
    id: id,
    name: name,
    host: host,
    username: username,
    isFavorite: isFavorite,
    folder: folder,
    tags: tags,
  );
}

void main() {
  group('filterAndSortProfiles', () {
    final profiles = <SSHProfile>[
      _profile(
        id: '1',
        name: 'Zeta',
        folder: 'Work',
        tags: const <String>['rdp'],
      ),
      _profile(
          id: '2', name: 'Alpha', folder: 'Home', tags: const <String>['lab']),
      _profile(id: '3', name: 'Beta'),
      _profile(
        id: '4',
        name: 'Fav',
        isFavorite: true,
        folder: 'Work',
      ),
    ];

    test('search matches tag and folder text', () {
      expect(
        filterAndSortProfiles(profiles, query: 'rdp').map((p) => p.id),
        <String>['1'],
      );
      expect(
        filterAndSortProfiles(profiles, query: 'home').map((p) => p.name),
        <String>['Alpha'],
      );
    });

    test('folder filter all, unfiled, and named', () {
      expect(
        filterAndSortProfiles(profiles).map((p) => p.id),
        <String>['4', '2', '1', '3'],
      );
      expect(
        filterAndSortProfiles(profiles, folder: '').map((p) => p.id),
        <String>['3'],
      );
      expect(
        filterAndSortProfiles(profiles, folder: 'Work').map((p) => p.id),
        <String>['4', '1'],
      );
    });

    test('favorites sort first, then folder, unfiled last', () {
      final names = filterAndSortProfiles(profiles).map((p) => p.name).toList();
      expect(names, <String>['Fav', 'Alpha', 'Zeta', 'Beta']);
    });

    test('legacy no-folder ordering stays favorite then name', () {
      final legacy = <SSHProfile>[
        _profile(id: 'a', name: 'Charlie'),
        _profile(id: 'b', name: 'Alpha', isFavorite: true),
        _profile(id: 'c', name: 'Bravo'),
      ];
      expect(
        filterAndSortProfiles(legacy).map((p) => p.name).toList(),
        <String>['Alpha', 'Bravo', 'Charlie'],
      );
    });
  });

  group('distinctFolders', () {
    test('returns sorted unique non-null folders', () {
      final profiles = <SSHProfile>[
        _profile(id: '1', name: 'a', folder: 'Work'),
        _profile(id: '2', name: 'b', folder: 'home'),
        _profile(id: '3', name: 'c', folder: 'Work'),
        _profile(id: '4', name: 'd'),
      ];
      expect(distinctFolders(profiles), <String>['home', 'Work']);
    });
  });
}
