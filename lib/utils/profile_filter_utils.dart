import 'package:ssh_app/models/ssh_profile.dart';

/// Filters by [folder] and [query], then sorts favorites first.
///
/// [folder] `null` means all profiles, `''` means unfiled only, otherwise an
/// exact folder-name match. [query] matches name, host, username, folder, or
/// any tag (case-insensitive).
List<SSHProfile> filterAndSortProfiles(
  List<SSHProfile> profiles, {
  String query = '',
  String? folder,
}) {
  final String q = query.trim().toLowerCase();
  Iterable<SSHProfile> filtered = profiles;

  if (folder != null) {
    if (folder.isEmpty) {
      filtered = filtered.where((SSHProfile p) => p.folder == null);
    } else {
      filtered = filtered.where((SSHProfile p) => p.folder == folder);
    }
  }

  if (q.isNotEmpty) {
    filtered = filtered.where((SSHProfile p) => _matchesQuery(p, q));
  }

  final List<SSHProfile> result = filtered.toList();
  result.sort(_compareProfiles);
  return result;
}

/// Distinct non-null folder names, sorted case-insensitively.
List<String> distinctFolders(List<SSHProfile> profiles) {
  final Set<String> seen = <String>{};
  final List<String> folders = <String>[];
  for (final SSHProfile profile in profiles) {
    final String? folder = profile.folder;
    if (folder != null && seen.add(folder)) {
      folders.add(folder);
    }
  }
  folders.sort(
    (String a, String b) => a.toLowerCase().compareTo(b.toLowerCase()),
  );
  return folders;
}

bool _matchesQuery(SSHProfile profile, String query) {
  if (profile.name.toLowerCase().contains(query) ||
      profile.host.toLowerCase().contains(query) ||
      profile.username.toLowerCase().contains(query)) {
    return true;
  }
  final String? folder = profile.folder;
  if (folder != null && folder.toLowerCase().contains(query)) {
    return true;
  }
  return profile.tags.any((String tag) => tag.toLowerCase().contains(query));
}

int _compareProfiles(SSHProfile a, SSHProfile b) {
  if (a.isFavorite != b.isFavorite) {
    return a.isFavorite ? -1 : 1;
  }
  final int folderCmp = _compareFolder(a.folder, b.folder);
  if (folderCmp != 0) {
    return folderCmp;
  }
  return a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

int _compareFolder(String? a, String? b) {
  if (a == null && b == null) {
    return 0;
  }
  if (a == null) {
    return 1;
  }
  if (b == null) {
    return -1;
  }
  return a.toLowerCase().compareTo(b.toLowerCase());
}
