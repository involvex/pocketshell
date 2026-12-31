import 'dart:convert';

import 'package:dartssh2/dartssh2.dart';

import 'package:ssh_app/utils/error_redaction.dart';
import 'package:ssh_app/utils/remote_path_utils.dart';

/// Archive formats supported for remote create/extract over SSH exec.
enum SftpArchiveFormat {
  zip('.zip', 'ZIP'),
  tar('.tar', 'TAR'),
  tarGz('.tar.gz', 'TAR.GZ');

  const SftpArchiveFormat(this.extension, this.label);

  final String extension;
  final String label;
}

/// Outcome of one remote exec command run by [SftpArchiveService].
class SftpArchiveExecResult {
  const SftpArchiveExecResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
  });

  final int? exitCode;
  final String stdout;
  final String stderr;

  bool get succeeded => exitCode == 0;
}

typedef SftpArchiveExec =
    Future<SftpArchiveExecResult> Function(String command);

/// Creates and extracts zip/tar archives on the remote host via SSH exec.
///
/// Commands are tried as POSIX shell first, then as a PowerShell script
/// (Windows OpenSSH hosts ship `tar.exe` and `Compress-Archive`). Both
/// attempts fail fast and non-destructively when the tool/shell is missing,
/// so the fallback only ever overwrites a partial archive from attempt one.
class SftpArchiveService {
  SftpArchiveService({SSHClient? client, SftpArchiveExec? exec})
      : assert(client != null || exec != null),
        _exec = exec ?? _clientExec(client!);

  final SftpArchiveExec _exec;

  static SftpArchiveExec _clientExec(SSHClient client) {
    return (String command) async {
      final SSHRunResult result = await client.runWithResult(command);
      return SftpArchiveExecResult(
        exitCode: result.exitCode,
        stdout: utf8.decode(result.stdout, allowMalformed: true),
        stderr: utf8.decode(result.stderr, allowMalformed: true),
      );
    };
  }

  /// Creates [archiveName] inside [directory] holding [entryNames].
  Future<void> createArchive({
    required String directory,
    required String archiveName,
    required List<String> entryNames,
    required SftpArchiveFormat format,
  }) async {
    final String dir = RemotePath.normalize(directory);
    RemotePath.assertNoTraversal(dir);
    final String archive = _requireBasename(archiveName, 'archive name');
    if (entryNames.isEmpty) {
      throw StateError('Select at least one entry to archive.');
    }
    final List<String> entries = <String>[
      for (final String name in entryNames)
        _requireBasename(name, 'archive entry'),
    ];
    final String archivePath = RemotePath.join(dir, archive);
    await _runWithFallback(
      posixCommand: posixCreateCommand(
        directory: dir,
        archiveName: archive,
        entryNames: entries,
        format: format,
      ),
      powerShellCommand: powerShellCreateCommand(
        directory: dir,
        archivePath: archivePath,
        entryNames: entries,
        format: format,
      ),
      failurePrefix: 'Could not create the ${format.label} archive',
    );
  }

  /// Extracts [archivePath] into [destinationDir] (created if missing).
  Future<void> extractArchive({
    required String archivePath,
    required String destinationDir,
    required SftpArchiveFormat format,
  }) async {
    final String archive = RemotePath.normalize(archivePath);
    final String dest = RemotePath.normalize(destinationDir);
    RemotePath.assertNoTraversal(archive);
    RemotePath.assertNoTraversal(dest);
    await _runWithFallback(
      posixCommand: posixExtractCommand(
        archivePath: archive,
        destinationDir: dest,
        format: format,
      ),
      powerShellCommand: powerShellExtractCommand(
        archivePath: archive,
        destinationDir: dest,
        format: format,
      ),
      failurePrefix: 'Could not extract the ${format.label} archive',
    );
  }

  Future<void> _runWithFallback({
    required String posixCommand,
    required String powerShellCommand,
    required String failurePrefix,
  }) async {
    final List<String> failures = <String>[];
    final List<(String, String)> attempts = <(String, String)>[
      ('POSIX', posixCommand),
      ('PowerShell', powerShellCommand),
    ];
    for (final (String label, String command) in attempts) {
      try {
        final SftpArchiveExecResult result = await _exec(command);
        if (result.succeeded) {
          return;
        }
        final String detail = _summarize(result.stderr.isNotEmpty
            ? result.stderr
            : result.stdout);
        failures.add(
          detail.isEmpty
              ? '$label exited ${result.exitCode ?? 'without a code'}'
              : '$label: $detail',
        );
      } catch (e) {
        failures.add('$label: ${_summarize(redactErrorForDisplay(e))}');
      }
    }
    throw StateError(
      '$failurePrefix on this host. ${failures.join(' · ')}. '
      'Make sure zip/tar is installed on the host, or try another format.',
    );
  }

  static String _summarize(String text) {
    for (final String line in text.split(RegExp(r'\r?\n'))) {
      final String trimmed = line.trim();
      if (trimmed.isNotEmpty) {
        return trimmed.length > 140
            ? '${trimmed.substring(0, 140)}…'
            : trimmed;
      }
    }
    return '';
  }

  static String _requireBasename(String name, String what) {
    final String trimmed = name.trim();
    if (trimmed.isEmpty ||
        trimmed == '.' ||
        trimmed == '..' ||
        trimmed.contains('/') ||
        trimmed.contains(r'\')) {
      throw StateError('Invalid $what: "$name"');
    }
    return trimmed;
  }

  // --- POSIX commands -------------------------------------------------------

  static String posixCreateCommand({
    required String directory,
    required String archiveName,
    required List<String> entryNames,
    required SftpArchiveFormat format,
  }) {
    final String quotedEntries =
        entryNames.map(shellQuotePosix).join(' ');
    return switch (format) {
      SftpArchiveFormat.zip =>
        'cd -- ${shellQuotePosix(directory)} && zip -r -q -- '
            '${shellQuotePosix(archiveName)} -- $quotedEntries',
      SftpArchiveFormat.tar =>
        'tar -cf ${shellQuotePosix(RemotePath.join(directory, archiveName))} '
            '-C ${shellQuotePosix(directory)} -- $quotedEntries',
      SftpArchiveFormat.tarGz =>
        'tar -czf ${shellQuotePosix(RemotePath.join(directory, archiveName))} '
            '-C ${shellQuotePosix(directory)} -- $quotedEntries',
    };
  }

  static String posixExtractCommand({
    required String archivePath,
    required String destinationDir,
    required SftpArchiveFormat format,
  }) {
    final String tool = switch (format) {
      SftpArchiveFormat.zip =>
        'unzip -o -q -- ${shellQuotePosix(archivePath)} '
            '-d ${shellQuotePosix(destinationDir)}',
      SftpArchiveFormat.tar ||
      SftpArchiveFormat.tarGz =>
        'tar -xf ${shellQuotePosix(archivePath)} '
            '-C ${shellQuotePosix(destinationDir)}',
    };
    return 'mkdir -p -- ${shellQuotePosix(destinationDir)} && $tool';
  }

  // --- PowerShell commands --------------------------------------------------

  static String powerShellCreateCommand({
    required String directory,
    required String archivePath,
    required List<String> entryNames,
    required SftpArchiveFormat format,
  }) {
    final String quotedEntries =
        entryNames.map(shellQuotePowerShell).join(' ');
    final String script = switch (format) {
      SftpArchiveFormat.zip =>
        'Compress-Archive -LiteralPath @('
            '${entryNames.map((String n) => shellQuotePowerShell(RemotePath.join(directory, n))).join(', ')}) '
            '-DestinationPath ${shellQuotePowerShell(archivePath)} -Force',
      SftpArchiveFormat.tar =>
        'tar -cf ${shellQuotePowerShell(archivePath)} '
            '-C ${shellQuotePowerShell(directory)} -- $quotedEntries',
      SftpArchiveFormat.tarGz =>
        'tar -czf ${shellQuotePowerShell(archivePath)} '
            '-C ${shellQuotePowerShell(directory)} -- $quotedEntries',
    };
    return _powerShellWrap(script);
  }

  static String powerShellExtractCommand({
    required String archivePath,
    required String destinationDir,
    required SftpArchiveFormat format,
  }) {
    final String script = switch (format) {
      SftpArchiveFormat.zip =>
        'Expand-Archive -LiteralPath ${shellQuotePowerShell(archivePath)} '
            '-DestinationPath ${shellQuotePowerShell(destinationDir)} -Force',
      SftpArchiveFormat.tar ||
      SftpArchiveFormat.tarGz =>
        'New-Item -ItemType Directory -Force '
            '-Path ${shellQuotePowerShell(destinationDir)} | Out-Null; '
            'tar -xf ${shellQuotePowerShell(archivePath)} '
            '-C ${shellQuotePowerShell(destinationDir)}',
    };
    return _powerShellWrap(script);
  }

  static String _powerShellWrap(String script) {
    return 'powershell -NoProfile -Command "$script"';
  }

  // --- Quoting --------------------------------------------------------------

  static String shellQuotePosix(String value) {
    return "'${value.replaceAll(r"'", r"'\''")}'";
  }

  static String shellQuotePowerShell(String value) {
    return "'${value.replaceAll("'", "''")}'";
  }

  // --- Name helpers ---------------------------------------------------------

  static SftpArchiveFormat? formatForName(String name) {
    final String lower = name.toLowerCase();
    if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
      return SftpArchiveFormat.tarGz;
    }
    if (lower.endsWith('.zip')) {
      return SftpArchiveFormat.zip;
    }
    if (lower.endsWith('.tar')) {
      return SftpArchiveFormat.tar;
    }
    return null;
  }

  static bool isArchiveName(String name) => formatForName(name) != null;

  static String stripArchiveExtension(String name) {
    final String lower = name.toLowerCase();
    if (lower.endsWith('.tar.gz')) {
      return name.substring(0, name.length - 7);
    }
    if (lower.endsWith('.tgz')) {
      return name.substring(0, name.length - 4);
    }
    if (lower.endsWith('.zip')) {
      return name.substring(0, name.length - 4);
    }
    if (lower.endsWith('.tar')) {
      return name.substring(0, name.length - 4);
    }
    return name;
  }

  static String ensureArchiveExtension(
    String name,
    SftpArchiveFormat format,
  ) {
    final String trimmed = name.trim();
    if (trimmed.toLowerCase().endsWith(format.extension)) {
      return trimmed;
    }
    return '$trimmed${format.extension}';
  }

  /// Folder an archive extracts into, named after the archive base name.
  static String extractFolderName(String archiveName) {
    final String base = stripArchiveExtension(archiveName.trim())
        .replaceAll(RegExp(r'[/\\]'), '_')
        .trim();
    if (base.isEmpty || base == '.' || base == '..') {
      return 'archive';
    }
    return base;
  }

  /// Default archive file name for a single entry (e.g. `proj` → `proj.zip`).
  static String suggestedArchiveName(
    String entryName,
    SftpArchiveFormat format,
  ) {
    final String base = formatForName(entryName) != null
        ? stripArchiveExtension(entryName)
        : entryName;
    return ensureArchiveExtension(base, format);
  }
}
