import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/utils/sftp_copy_utils.dart';

void main() {
  group('SftpCopyUtils.isSameRemotePath', () {
    test('identical paths are the same file', () {
      expect(SftpCopyUtils.isSameRemotePath('/a/b.txt', '/a/b.txt'), isTrue);
    });

    test('trailing slash and backslashes are normalized away', () {
      expect(SftpCopyUtils.isSameRemotePath('/a/b.txt/', '/a/b.txt'), isTrue);
      expect(
        SftpCopyUtils.isSameRemotePath(r'C:\docs\b.txt', 'C:/docs/b.txt'),
        isTrue,
      );
    });

    test('Windows drive paths compare case-insensitively', () {
      expect(
        SftpCopyUtils.isSameRemotePath('C:/Docs/B.TXT', 'c:/docs/b.txt'),
        isTrue,
      );
    });

    test('different names or directories are not the same file', () {
      expect(SftpCopyUtils.isSameRemotePath('/a/b.txt', '/a/c.txt'), isFalse);
      expect(SftpCopyUtils.isSameRemotePath('/a/b.txt', '/x/b.txt'), isFalse);
      expect(
        SftpCopyUtils.isSameRemotePath('C:/a/b.txt', 'D:/a/b.txt'),
        isFalse,
      );
    });

    test('POSIX paths stay case-sensitive', () {
      expect(SftpCopyUtils.isSameRemotePath('/A/b.txt', '/a/b.txt'), isFalse);
    });
  });

  group('SftpCopyUtils.uniqueCopyName', () {
    test('appends (copy) before the extension', () {
      expect(
        SftpCopyUtils.uniqueCopyName('notes.txt', const <String>{'notes.txt'}),
        'notes (copy).txt',
      );
    });

    test('skips taken copy names with increasing counters', () {
      expect(
        SftpCopyUtils.uniqueCopyName(
          'notes.txt',
          const <String>{'notes.txt', 'notes (copy).txt'},
        ),
        'notes (copy 2).txt',
      );
      expect(
        SftpCopyUtils.uniqueCopyName(
          'notes.txt',
          const <String>{
            'notes.txt',
            'notes (copy).txt',
            'notes (copy 2).txt',
          },
        ),
        'notes (copy 3).txt',
      );
    });

    test('handles names without extension and dotfiles', () {
      expect(
        SftpCopyUtils.uniqueCopyName('README', const <String>{'README'}),
        'README (copy)',
      );
      expect(
        SftpCopyUtils.uniqueCopyName('.env', const <String>{'.env'}),
        '.env (copy)',
      );
    });

    test('keeps multi-part extensions anchored at the last dot', () {
      expect(
        SftpCopyUtils.uniqueCopyName(
          'archive.tar.gz',
          const <String>{'archive.tar.gz'},
        ),
        'archive.tar (copy).gz',
      );
    });
  });

  group('SftpCopyUtils.resolveCopyDestination', () {
    test('same folder copy never resolves back onto the source', () {
      final dest = SftpCopyUtils.resolveCopyDestination(
        sourcePath: '/docs/notes.txt',
        destinationDir: '/docs',
        existingNamesInDestination: const <String>{'notes.txt'},
      );
      expect(dest, '/docs/notes (copy).txt');
      expect(
        SftpCopyUtils.isSameRemotePath(dest, '/docs/notes.txt'),
        isFalse,
      );
    });

    test('same folder with existing copy picks the next unique name', () {
      final dest = SftpCopyUtils.resolveCopyDestination(
        sourcePath: '/docs/notes.txt',
        destinationDir: '/docs',
        existingNamesInDestination: const <String>{
          'notes.txt',
          'notes (copy).txt',
        },
      );
      expect(dest, '/docs/notes (copy 2).txt');
    });

    test('copy to another folder keeps the original name when free', () {
      final dest = SftpCopyUtils.resolveCopyDestination(
        sourcePath: '/docs/notes.txt',
        destinationDir: '/backup',
        existingNamesInDestination: const <String>{'other.txt'},
      );
      expect(dest, '/backup/notes.txt');
    });

    test('name taken in destination folder picks a copy name', () {
      final dest = SftpCopyUtils.resolveCopyDestination(
        sourcePath: '/docs/notes.txt',
        destinationDir: '/backup',
        existingNamesInDestination: const <String>{'notes.txt'},
      );
      expect(dest, '/backup/notes (copy).txt');
    });

    test('source path equals destination path is detected', () {
      // The exact F-Droid scenario: Copy-to… dialog defaulting to the
      // current directory produces from == to without unique naming.
      final dest = SftpCopyUtils.resolveCopyDestination(
        sourcePath: r'C:\docs\notes.txt',
        destinationDir: 'C:/docs',
        existingNamesInDestination: const <String>{'notes.txt'},
      );
      expect(dest, 'C:/docs/notes (copy).txt');
    });
  });
}
