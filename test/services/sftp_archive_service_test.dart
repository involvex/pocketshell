import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/services/sftp_archive_service.dart';

void main() {
  group('SftpArchiveService name helpers', () {
    test('detects formats from extensions case-insensitively', () {
      expect(
        SftpArchiveService.formatForName('bundle.zip'),
        SftpArchiveFormat.zip,
      );
      expect(
        SftpArchiveService.formatForName('BACKUP.TAR.GZ'),
        SftpArchiveFormat.tarGz,
      );
      expect(
        SftpArchiveService.formatForName('logs.tgz'),
        SftpArchiveFormat.tarGz,
      );
      expect(
        SftpArchiveService.formatForName('data.tar'),
        SftpArchiveFormat.tar,
      );
      expect(SftpArchiveService.formatForName('notes.txt'), isNull);
      expect(SftpArchiveService.isArchiveName('a.zip'), isTrue);
      expect(SftpArchiveService.isArchiveName('a.txt'), isFalse);
    });

    test('strips archive extensions for folder and suggested names', () {
      expect(
        SftpArchiveService.stripArchiveExtension('photos.tar.gz'),
        'photos',
      );
      expect(SftpArchiveService.stripArchiveExtension('logs.tgz'), 'logs');
      expect(SftpArchiveService.stripArchiveExtension('a.zip'), 'a');
      expect(SftpArchiveService.stripArchiveExtension('a.txt'), 'a.txt');
      expect(
        SftpArchiveService.extractFolderName('photos.tar.gz'),
        'photos',
      );
      expect(SftpArchiveService.extractFolderName('.zip'), 'archive');
      expect(
        SftpArchiveService.suggestedArchiveName(
          'proj',
          SftpArchiveFormat.zip,
        ),
        'proj.zip',
      );
      expect(
        SftpArchiveService.suggestedArchiveName(
          'readme.txt',
          SftpArchiveFormat.tarGz,
        ),
        'readme.txt.tar.gz',
      );
      expect(
        SftpArchiveService.suggestedArchiveName(
          'old.zip',
          SftpArchiveFormat.zip,
        ),
        'old.zip',
      );
    });

    test('ensureArchiveExtension appends only when missing', () {
      expect(
        SftpArchiveService.ensureArchiveExtension(
          'x',
          SftpArchiveFormat.tar,
        ),
        'x.tar',
      );
      expect(
        SftpArchiveService.ensureArchiveExtension(
          'x.tar',
          SftpArchiveFormat.tar,
        ),
        'x.tar',
      );
      expect(
        SftpArchiveService.ensureArchiveExtension(
          'x.zip',
          SftpArchiveFormat.tar,
        ),
        'x.zip.tar',
      );
    });
  });

  group('SftpArchiveService POSIX commands', () {
    test('zip create cds into the directory and quotes entries', () {
      final String command = SftpArchiveService.posixCreateCommand(
        directory: '/home/user/docs',
        archiveName: 'docs.zip',
        entryNames: <String>['a b.txt', "o'brien.txt"],
        format: SftpArchiveFormat.zip,
      );

      expect(
        command,
        r"cd -- '/home/user/docs' && zip -r -q -- 'docs.zip' -- "
        r"'a b.txt' 'o'\''brien.txt'",
      );
    });

    test('tar create uses -C with the directory', () {
      final String command = SftpArchiveService.posixCreateCommand(
        directory: 'C:/Users/me',
        archiveName: 'me.tar.gz',
        entryNames: <String>['proj'],
        format: SftpArchiveFormat.tarGz,
      );

      expect(
        command,
        "tar -czf 'C:/Users/me/me.tar.gz' -C 'C:/Users/me' -- 'proj'",
      );
    });

    test('extract creates the destination and runs the right tool', () {
      expect(
        SftpArchiveService.posixExtractCommand(
          archivePath: '/docs/bundle.zip',
          destinationDir: '/docs/bundle',
          format: SftpArchiveFormat.zip,
        ),
        "mkdir -p -- '/docs/bundle' && unzip -o -q -- '/docs/bundle.zip' "
        "-d '/docs/bundle'",
      );
      expect(
        SftpArchiveService.posixExtractCommand(
          archivePath: 'C:/docs/data.tar',
          destinationDir: 'C:/docs/data',
          format: SftpArchiveFormat.tar,
        ),
        "mkdir -p -- 'C:/docs/data' && tar -xf 'C:/docs/data.tar' "
        "-C 'C:/docs/data'",
      );
    });
  });

  group('SftpArchiveService PowerShell commands', () {
    test('zip create uses Compress-Archive with full literal paths', () {
      final String command = SftpArchiveService.powerShellCreateCommand(
        directory: 'C:/docs',
        archivePath: 'C:/docs/docs.zip',
        entryNames: <String>['a.txt', "o'b.txt"],
        format: SftpArchiveFormat.zip,
      );

      expect(
        command,
        'powershell -NoProfile -Command "Compress-Archive -LiteralPath '
        "@('C:/docs/a.txt', 'C:/docs/o''b.txt') "
        "-DestinationPath 'C:/docs/docs.zip' -Force\"",
      );
    });

    test('tar create and zip extract wrap in powershell -Command', () {
      final String tarCommand = SftpArchiveService.powerShellCreateCommand(
        directory: 'C:/docs',
        archivePath: 'C:/docs/docs.tar',
        entryNames: <String>['proj'],
        format: SftpArchiveFormat.tar,
      );
      expect(tarCommand, startsWith('powershell -NoProfile -Command "'));
      expect(tarCommand, contains("-cf 'C:/docs/docs.tar'"));
      expect(tarCommand, contains("-C 'C:/docs' -- 'proj'"));
      expect(tarCommand, endsWith('"'));

      final String zipCommand = SftpArchiveService.powerShellExtractCommand(
        archivePath: 'C:/docs/bundle.zip',
        destinationDir: 'C:/docs/bundle',
        format: SftpArchiveFormat.zip,
      );
      expect(zipCommand, startsWith('powershell -NoProfile -Command "'));
      expect(zipCommand, contains('Expand-Archive -LiteralPath'));
      expect(
        zipCommand,
        contains("-DestinationPath 'C:/docs/bundle' -Force"),
      );
      expect(zipCommand, endsWith('"'));
    });
  });

  group('SftpArchiveService exec fallback', () {
    test('POSIX success runs exactly one command', () async {
      final List<String> commands = <String>[];
      final SftpArchiveService service = SftpArchiveService(
        exec: (String command) async {
          commands.add(command);
          return const SftpArchiveExecResult(exitCode: 0);
        },
      );

      await service.createArchive(
        directory: '/docs',
        archiveName: 'docs.zip',
        entryNames: <String>['a.txt'],
        format: SftpArchiveFormat.zip,
      );

      expect(commands, hasLength(1));
      expect(commands.single, startsWith("cd -- '/docs'"));
    });

    test('falls back to PowerShell when POSIX exits non-zero', () async {
      final List<String> commands = <String>[];
      final SftpArchiveService service = SftpArchiveService(
        exec: (String command) async {
          commands.add(command);
          if (commands.length == 1) {
            return const SftpArchiveExecResult(
              exitCode: 127,
              stderr: 'zip: command not found',
            );
          }
          return const SftpArchiveExecResult(exitCode: 0);
        },
      );

      await service.extractArchive(
        archivePath: 'C:/docs/bundle.zip',
        destinationDir: 'C:/docs/bundle',
        format: SftpArchiveFormat.zip,
      );

      expect(commands, hasLength(2));
      expect(commands.last, startsWith('powershell -NoProfile -Command'));
    });

    test('both failures surface a friendly StateError naming both shells',
        () async {
      final SftpArchiveService service = SftpArchiveService(
        exec: (String command) async => const SftpArchiveExecResult(
          exitCode: 1,
          stderr: 'boom',
        ),
      );

      await expectLater(
        service.createArchive(
          directory: '/docs',
          archiveName: 'docs.tar',
          entryNames: <String>['a.txt'],
          format: SftpArchiveFormat.tar,
        ),
        throwsA(
          isA<StateError>().having(
            (StateError e) => e.message,
            'message',
            allOf(
              contains('POSIX: boom'),
              contains('PowerShell: boom'),
              contains('zip/tar is installed'),
            ),
          ),
        ),
      );
    });

    test('exec throwing on POSIX still tries PowerShell', () async {
      var calls = 0;
      final SftpArchiveService service = SftpArchiveService(
        exec: (String command) async {
          calls++;
          if (calls == 1) {
            throw StateError('channel closed');
          }
          return const SftpArchiveExecResult(exitCode: 0);
        },
      );

      await service.createArchive(
        directory: '/docs',
        archiveName: 'docs.tar.gz',
        entryNames: <String>['proj'],
        format: SftpArchiveFormat.tarGz,
      );

      expect(calls, 2);
    });

    test('rejects traversal and nested names before running anything',
        () async {
      var calls = 0;
      final SftpArchiveService service = SftpArchiveService(
        exec: (String command) async {
          calls++;
          return const SftpArchiveExecResult(exitCode: 0);
        },
      );

      await expectLater(
        service.createArchive(
          directory: '/docs',
          archiveName: 'sub/docs.zip',
          entryNames: <String>['a.txt'],
          format: SftpArchiveFormat.zip,
        ),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        service.createArchive(
          directory: '/docs',
          archiveName: 'docs.zip',
          entryNames: <String>['../evil'],
          format: SftpArchiveFormat.zip,
        ),
        throwsA(isA<StateError>()),
      );
      expect(calls, 0);
    });
  });
}
