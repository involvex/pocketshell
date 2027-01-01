import 'package:ssh_app/utils/remote_path_utils.dart';

/// Pure helpers for safe remote copy destination resolution.
///
/// Copying a file onto itself must never truncate the original to 0 bytes:
/// opening the destination with truncate before reading the source empties
/// the source when both paths are the same. These helpers detect that case
/// and pick a unique sibling name instead.
abstract final class SftpCopyUtils {
  /// Whether [a] and [b] denote the same remote file.
  ///
  /// Paths are normalized first (backslashes, trailing slash). Windows drive
  /// paths (`C:/...`) are compared case-insensitively because Windows
  /// filesystems are case-insensitive; POSIX paths stay case-sensitive.
  static bool isSameRemotePath(String a, String b) {
    final left = RemotePath.normalize(a);
    final right = RemotePath.normalize(b);
    if (left == right) {
      return true;
    }
    final leftIsDrive = _isDrivePath(left);
    final rightIsDrive = _isDrivePath(right);
    if (leftIsDrive && rightIsDrive) {
      return left.toLowerCase() == right.toLowerCase();
    }
    return false;
  }

  static bool _isDrivePath(String path) {
    return RegExp(r'^[A-Za-z]:/').hasMatch(path) ||
        RegExp(r'^[A-Za-z]:$').hasMatch(path);
  }

  /// Base name of a normalized remote path.
  static String baseName(String path) {
    final normalized = RemotePath.normalize(path);
    final index = normalized.lastIndexOf('/');
    if (index < 0) {
      return normalized;
    }
    return normalized.substring(index + 1);
  }

  /// Splits a file name into stem and extension (including the dot).
  /// Leading-dot files (`.env`) and names without a dot have no extension.
  static (String stem, String extension) splitName(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return (fileName, '');
    }
    return (fileName.substring(0, dot), fileName.substring(dot));
  }

  /// Returns a copy name for [fileName] that is not in [existingNames]:
  /// `name (copy).ext`, then `name (copy 2).ext`, `name (copy 3).ext`, ...
  static String uniqueCopyName(String fileName, Set<String> existingNames) {
    final (stem, extension) = splitName(fileName);
    var candidate = '$stem (copy)$extension';
    var counter = 2;
    while (existingNames.contains(candidate)) {
      candidate = '$stem (copy $counter)$extension';
      counter++;
    }
    return candidate;
  }

  /// Resolves the destination path for copying [sourcePath] into
  /// [destinationDir], given the names already present in that directory.
  ///
  /// When the natural destination (same directory, same name) would be the
  /// source itself — or the name is taken in the destination directory — a
  /// unique copy name is chosen so the source is never overwritten.
  static String resolveCopyDestination({
    required String sourcePath,
    required String destinationDir,
    required Set<String> existingNamesInDestination,
  }) {
    final source = RemotePath.normalize(sourcePath);
    final name = baseName(source);
    final natural = RemotePath.join(destinationDir, name);
    if (isSameRemotePath(source, natural) ||
        existingNamesInDestination.contains(name)) {
      final unique = uniqueCopyName(name, existingNamesInDestination);
      return RemotePath.join(destinationDir, unique);
    }
    return natural;
  }
}
