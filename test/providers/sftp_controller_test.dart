import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssh_app/models/remote_fs_entry.dart';
import 'package:ssh_app/providers/sftp_controller.dart';
import 'package:ssh_app/services/config_service.dart';
import 'package:ssh_app/services/saf_file_service.dart';
import 'package:ssh_app/services/sftp_archive_service.dart';
import 'package:ssh_app/services/sftp_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> loadPrefs(
      [Map<String, Object> values = const <String, Object>{}]) async {
    SharedPreferences.setMockInitialValues(values);
    await ConfigService.init();
  }

  group('SftpController', () {
    test('falls back to the first drive root on invalid saved path', () async {
      await loadPrefs(<String, Object>{'sftp_last_path': '/missing'});
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          drives: const <String>['C', 'D'],
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[],
          },
        ),
      );

      await controller.init();

      expect(controller.currentPath, 'C:/');
      expect(controller.error, isNull);
      expect(await ConfigService.getSftpLastPath(), 'C:/');
    });

    test('clears the saved path when all fallback locations fail', () async {
      await loadPrefs(<String, Object>{'sftp_last_path': '/missing'});
      final controller = SftpController(
        helper: FakeSftpFileSystem(),
      );

      await controller.init();

      expect(controller.currentPath, '/');
      expect(controller.error, isNotNull);
      expect(await ConfigService.getSftpLastPath(), isNull);
    });

    test('checks remote file existence in the current folder', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          existingPaths: const <String>{'C:/docs/readme.txt'},
        ),
      );
      await controller.navigateTo('C:/docs');

      final exists = await controller.remoteFileExists('readme.txt');

      expect(exists, isTrue);
    });

    test('recursively downloads a remote directory tree', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'proj', isDirectory: true),
          ],
          'C:/proj': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 3),
            RemoteFsEntry(name: 'sub', isDirectory: true),
          ],
          'C:/proj/sub': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'b.txt', isDirectory: false, size: 3),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/proj/a.txt': <int>[1, 2, 3],
          'C:/proj/sub/b.txt': <int>[4, 5, 6],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final Directory temp = await Directory.systemTemp.createTemp(
        'sftp_dl_',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final int completed = await controller.downloadDirectory(
        const RemoteFsEntry(name: 'proj', isDirectory: true),
        temp,
      );

      expect(completed, 2);
      expect(
        await File('${temp.path}${Platform.pathSeparator}proj'
                '${Platform.pathSeparator}a.txt')
            .readAsBytes(),
        <int>[1, 2, 3],
      );
      expect(
        await File('${temp.path}${Platform.pathSeparator}proj'
                '${Platform.pathSeparator}sub'
                '${Platform.pathSeparator}b.txt')
            .readAsBytes(),
        <int>[4, 5, 6],
      );
    });

    test('recursively uploads a local directory tree', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final Directory temp = await Directory.systemTemp.createTemp(
        'sftp_ul_',
      );
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });
      final Directory src = Directory(
        '${temp.path}${Platform.pathSeparator}bundle',
      );
      await src.create();
      await File('${src.path}${Platform.pathSeparator}root.txt')
          .writeAsBytes(<int>[9]);
      final Directory nested = Directory(
        '${src.path}${Platform.pathSeparator}nested',
      );
      await nested.create();
      await File('${nested.path}${Platform.pathSeparator}child.txt')
          .writeAsBytes(<int>[8, 7]);

      final int completed = await controller.uploadDirectory(src);

      expect(completed, 2);
      expect(
          fake.uploadedPaths,
          containsAll(<String>[
            'C:/bundle/root.txt',
            'C:/bundle/nested/child.txt',
          ]));
      expect(
          fake.createdDirs,
          containsAll(<String>[
            'C:/bundle',
            'C:/bundle/nested',
          ]));
    });
    test('processes upload jobs in FIFO order', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final Directory temp = await Directory.systemTemp.createTemp('sftp_q_');
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });
      final File a = File('${temp.path}${Platform.pathSeparator}a.txt');
      final File b = File('${temp.path}${Platform.pathSeparator}b.txt');
      await a.writeAsBytes(<int>[1]);
      await b.writeAsBytes(<int>[2]);

      final int completed = await controller.uploadMany(<File>[a, b]);

      expect(completed, 2);
      expect(fake.uploadedPaths, <String>['C:/a.txt', 'C:/b.txt']);
    });

    test('uploadNamedFiles uses display names for shared cache paths',
        () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final Directory temp =
          await Directory.systemTemp.createTemp('sftp_share_');
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });
      final File cached =
          File('${temp.path}${Platform.pathSeparator}1730000_cache.bin');
      await cached.writeAsBytes(<int>[9, 9]);

      final int completed = await controller.uploadNamedFiles(
        <({File file, String? remoteName})>[
          (file: cached, remoteName: 'photo.jpg'),
        ],
      );

      expect(completed, 1);
      expect(fake.uploadedPaths, <String>['C:/photo.jpg']);
    });

    test('cancel active transfer leaves queued jobs', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[],
        },
        downloadDelay: const Duration(milliseconds: 200),
        fileContents: <String, List<int>>{
          'C:/slow.bin': List<int>.generate(4096, (int i) => i % 256),
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final Directory temp = await Directory.systemTemp.createTemp('sftp_c_');
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final List<Future<bool>> waits = <Future<bool>>[
        controller.download(
          const RemoteFsEntry(
            name: 'slow.bin',
            isDirectory: false,
            size: 4096,
          ),
          temp,
        ),
        controller.download(
          const RemoteFsEntry(
            name: 'slow.bin',
            isDirectory: false,
            size: 4096,
          ),
          temp,
          localName: 'second.bin',
        ),
      ];

      await Future<void>.delayed(const Duration(milliseconds: 30));
      controller.cancelTransfer();

      final List<bool> results = await Future.wait(waits);
      expect(results.first, isFalse);
      expect(results.last, isTrue);
    });

    test('clearQueue removes queued jobs without cancelling active', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[],
        },
        downloadDelay: const Duration(milliseconds: 150),
        fileContents: <String, List<int>>{
          'C:/x.bin': <int>[1, 2, 3],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');
      final Directory temp = await Directory.systemTemp.createTemp('sftp_clr_');
      addTearDown(() async {
        if (await temp.exists()) {
          await temp.delete(recursive: true);
        }
      });

      final Future<bool> first = controller.download(
        const RemoteFsEntry(name: 'x.bin', isDirectory: false, size: 3),
        temp,
      );
      final Future<bool> queued = controller.download(
        const RemoteFsEntry(name: 'x.bin', isDirectory: false, size: 3),
        temp,
        localName: 'queued.bin',
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.clearQueue();
      expect(controller.queuedCount, 0);
      expect(await queued, isFalse);

      await first;
    });

    test('hides dotfiles when showHiddenFiles is false', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: '.env', isDirectory: false, size: 1),
              RemoteFsEntry(name: 'readme.txt', isDirectory: false, size: 2),
            ],
          },
        ),
      );
      await controller.navigateTo('C:/');

      expect(
        controller.visibleEntries.map((RemoteFsEntry e) => e.name),
        containsAll(<String>['.env', 'readme.txt']),
      );

      controller.setShowHiddenFiles(false);

      expect(
        controller.visibleEntries.map((RemoteFsEntry e) => e.name).toList(),
        <String>['readme.txt'],
      );
    });

    test('does not navigate into symbolic links on open', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(
                name: 'docs',
                isDirectory: true,
                isSymbolicLink: true,
                linkTarget: 'C:/real-docs',
              ),
            ],
            'C:/real-docs': const <RemoteFsEntry>[],
          },
        ),
      );
      await controller.navigateTo('C:/');

      await controller.openEntry(
        const RemoteFsEntry(
          name: 'docs',
          isDirectory: true,
          isSymbolicLink: true,
          linkTarget: 'C:/real-docs',
        ),
      );

      expect(controller.currentPath, 'C:/');
    });

    test('applies numeric ownership with mode bits', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(
              name: 'a.txt',
              isDirectory: false,
              size: 1,
              userID: 1000,
              groupID: 1000,
            ),
          ],
        },
        fileModes: <String, int>{'C:/a.txt': 33188},
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final bool ok = await controller.setPermissions(
        const RemoteFsEntry(
          name: 'a.txt',
          isDirectory: false,
          userID: 1000,
          groupID: 1000,
        ),
        420,
        userID: 1001,
        groupID: 1002,
      );

      expect(ok, isTrue);
      expect(fake.lastOwnership['C:/a.txt'], (1001, 1002));
      expect(fake.fileModes['C:/a.txt'], 420);
    });

    test('creates an archive on the host via the archive service', () async {
      await loadPrefs();
      final List<String> commands = <String>[];
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: 'proj', isDirectory: true),
            ],
          },
        ),
        archive: SftpArchiveService(
          exec: (String command) async {
            commands.add(command);
            return const SftpArchiveExecResult(exitCode: 0);
          },
        ),
      );
      await controller.navigateTo('C:/');

      final String? created = await controller.createArchiveForEntries(
        const <RemoteFsEntry>[
          RemoteFsEntry(name: 'proj', isDirectory: true),
        ],
        SftpArchiveFormat.zip,
      );

      expect(created, 'proj.zip');
      expect(commands, hasLength(1));
      expect(commands.single, contains("zip -r -q -- 'proj.zip' -- 'proj'"));
      expect(controller.error, isNull);
    });

    test('appends the format extension to a custom archive name', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
              RemoteFsEntry(name: 'b.txt', isDirectory: false, size: 1),
            ],
          },
        ),
        archive: SftpArchiveService(
          exec: (String command) async =>
              const SftpArchiveExecResult(exitCode: 0),
        ),
      );
      await controller.navigateTo('C:/');

      final String? created = await controller.createArchiveForEntries(
        const <RemoteFsEntry>[
          RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
          RemoteFsEntry(name: 'b.txt', isDirectory: false, size: 1),
        ],
        SftpArchiveFormat.tarGz,
        archiveName: 'backup',
      );

      expect(created, 'backup.tar.gz');
    });

    test('extracts an archive into a folder named after it', () async {
      await loadPrefs();
      final List<String> commands = <String>[];
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: 'bundle.tar.gz', isDirectory: false),
            ],
          },
        ),
        archive: SftpArchiveService(
          exec: (String command) async {
            commands.add(command);
            return const SftpArchiveExecResult(exitCode: 0);
          },
        ),
      );
      await controller.navigateTo('C:/');

      final bool ok = await controller.extractArchiveEntry(
        const RemoteFsEntry(name: 'bundle.tar.gz', isDirectory: false),
      );

      expect(ok, isTrue);
      expect(commands.single, contains("tar -xf 'C:/bundle.tar.gz'"));
      expect(commands.single, contains("-C 'C:/bundle'"));
    });

    test('archive ops without a service fail with a clear error', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
            ],
          },
        ),
      );
      await controller.navigateTo('C:/');

      final String? created = await controller.createArchiveForEntries(
        const <RemoteFsEntry>[
          RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
        ],
        SftpArchiveFormat.zip,
      );

      expect(created, isNull);
      expect(
        controller.error,
        'Archive operations need an active SSH connection.',
      );
    });

    test('rejects extracting a non-archive file', () async {
      await loadPrefs();
      final controller = SftpController(
        helper: FakeSftpFileSystem(
          directories: <String, List<RemoteFsEntry>>{
            'C:/': const <RemoteFsEntry>[
              RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 1),
            ],
          },
        ),
        archive: SftpArchiveService(
          exec: (String command) async =>
              const SftpArchiveExecResult(exitCode: 0),
        ),
      );
      await controller.navigateTo('C:/');

      final bool ok = await controller.extractArchiveEntry(
        const RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 1),
      );

      expect(ok, isFalse);
      expect(controller.error, contains('not a supported archive'));
    });

    test('copy within the same folder creates a copy and keeps original',
        () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/docs': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 5),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/docs/notes.txt': <int>[104, 101, 108, 108, 111],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/docs');

      final bool ok = await controller.copyEntry(
        const RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 5),
        'C:/docs',
      );

      expect(ok, isTrue);
      // The helper must never be asked to copy a file onto itself.
      expect(fake.recordedCopies, hasLength(1));
      expect(fake.recordedCopies.single.$1, 'C:/docs/notes.txt');
      expect(fake.recordedCopies.single.$2, 'C:/docs/notes (copy).txt');
      // Original intact (regression: was truncated to 0 bytes), copy equal.
      expect(fake.fileContents['C:/docs/notes.txt'],
          <int>[104, 101, 108, 108, 111]);
      expect(fake.fileContents['C:/docs/notes (copy).txt'],
          <int>[104, 101, 108, 108, 111]);
    });

    test('repeated same-folder copies pick increasing unique names', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
            RemoteFsEntry(name: 'a (copy).txt', isDirectory: false, size: 1),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/a.txt': <int>[65],
          'C:/a (copy).txt': <int>[65],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/');

      final bool ok = await controller.copyEntry(
        const RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
        'C:/',
      );

      expect(ok, isTrue);
      expect(fake.recordedCopies.single.$2, 'C:/a (copy 2).txt');
      expect(fake.fileContents['C:/a.txt'], <int>[65]);
    });

    test('copy to another folder keeps the name and content', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/docs': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 3),
          ],
          'C:/backup': const <RemoteFsEntry>[],
        },
        fileContents: <String, List<int>>{
          'C:/docs/notes.txt': <int>[1, 2, 3],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/docs');

      final bool ok = await controller.copyEntry(
        const RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 3),
        'C:/backup',
      );

      expect(ok, isTrue);
      expect(fake.recordedCopies.single.$2, 'C:/backup/notes.txt');
      expect(fake.fileContents['C:/backup/notes.txt'], <int>[1, 2, 3]);
      expect(fake.fileContents['C:/docs/notes.txt'], <int>[1, 2, 3]);
    });

    test('move within the same folder is rejected without a rename', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/docs': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 3),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/docs/notes.txt': <int>[1, 2, 3],
        },
      );
      final controller = SftpController(helper: fake);
      await controller.navigateTo('C:/docs');

      final bool ok = await controller.moveEntry(
        const RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 3),
        'C:/docs',
      );

      expect(ok, isFalse);
      expect(fake.renamedPaths, isEmpty);
      expect(controller.error, contains('already in this folder'));
      expect(fake.fileContents['C:/docs/notes.txt'], <int>[1, 2, 3]);
    });

    test('downloadToSaf writes a file into the picked SAF folder', () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 3),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/a.txt': <int>[7, 8, 9],
        },
      );
      final saf = _FakeSafGateway();
      final controller = SftpController(helper: fake, safGateway: saf);
      await controller.navigateTo('C:/');

      final bool ok = await controller.downloadToSaf(
        const RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 3),
        'content://tree/primary%3ADownload',
      );

      expect(ok, isTrue);
      expect(controller.error, isNull);
      expect(saf.files['a.txt'], Uint8List.fromList(<int>[7, 8, 9]));
      expect(saf.openedPaths, <String>['a.txt']);
    });

    test('downloadToSaf writes a directory tree with nested SAF paths',
        () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'proj', isDirectory: true),
          ],
          'C:/proj': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 1),
            RemoteFsEntry(name: 'sub', isDirectory: true),
          ],
          'C:/proj/sub': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'b.txt', isDirectory: false, size: 1),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/proj/a.txt': <int>[1],
          'C:/proj/sub/b.txt': <int>[2],
        },
      );
      final saf = _FakeSafGateway();
      final controller = SftpController(helper: fake, safGateway: saf);
      await controller.navigateTo('C:/');

      final bool ok = await controller.downloadToSaf(
        const RemoteFsEntry(name: 'proj', isDirectory: true),
        'content://tree/primary%3ADownload',
      );

      expect(ok, isTrue);
      expect(
        saf.files.keys,
        containsAll(<String>['proj/a.txt', 'proj/sub/b.txt']),
      );
    });

    test('downloadToSaf surfaces gateway failures and aborts partials',
        () async {
      await loadPrefs();
      final fake = FakeSftpFileSystem(
        directories: <String, List<RemoteFsEntry>>{
          'C:/': const <RemoteFsEntry>[
            RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 3),
          ],
        },
        fileContents: <String, List<int>>{
          'C:/a.txt': <int>[7, 8, 9],
        },
      );
      final saf = _FakeSafGateway()
        ..openError = SafFileException(
          'Android denied access to the selected folder.',
          code: 'PERMISSION',
        );
      final controller = SftpController(helper: fake, safGateway: saf);
      await controller.navigateTo('C:/');

      final bool ok = await controller.downloadToSaf(
        const RemoteFsEntry(name: 'a.txt', isDirectory: false, size: 3),
        'content://tree/primary%3ADownload',
      );

      expect(ok, isFalse);
      expect(controller.error, contains('denied access'));
      expect(saf.files, isEmpty);
    });

    test('safFileExists delegates to the gateway', () async {
      await loadPrefs();
      final saf = _FakeSafGateway()..files['a.txt'] = Uint8List(0);
      final controller = SftpController(
        helper: FakeSftpFileSystem(),
        safGateway: saf,
      );
      expect(
        await controller.safFileExists('content://tree/x', 'a.txt'),
        isTrue,
      );
      expect(
        await controller.safFileExists('content://tree/x', 'missing.txt'),
        isFalse,
      );
    });
  });
}

class _FakeSafGateway implements SafFileGateway {
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final List<String> openedPaths = <String>[];
  SafFileException? openError;

  @override
  Future<bool> exists(String treeUri, String relativePath) async =>
      files.containsKey(relativePath);

  @override
  Future<void> delete(String treeUri, String relativePath) async {
    files.remove(relativePath);
  }

  @override
  Future<SafOutputSession> openOutput({
    required String treeUri,
    required String relativePath,
    required bool overwrite,
  }) async {
    final error = openError;
    if (error != null) {
      throw error;
    }
    openedPaths.add(relativePath);
    return _FakeSafSession(this, relativePath);
  }
}

class _FakeSafSession implements SafOutputSession {
  _FakeSafSession(this._gateway, this._path);

  final _FakeSafGateway _gateway;
  final String _path;
  final BytesBuilder _buffer = BytesBuilder();

  @override
  Future<void> write(Uint8List bytes) async {
    _buffer.add(bytes);
  }

  @override
  Future<void> close() async {
    _gateway.files[_path] = _buffer.takeBytes();
  }

  @override
  Future<void> abort() async {
    _gateway.files.remove(_path);
  }
}

class FakeSftpFileSystem implements SftpFileSystem {
  FakeSftpFileSystem({
    this.drives = const <String>[],
    Map<String, List<RemoteFsEntry>> directories =
        const <String, List<RemoteFsEntry>>{},
    Set<String> existingPaths = const <String>{},
    Map<String, List<int>> fileContents = const <String, List<int>>{},
    Map<String, int> fileModes = const <String, int>{},
    this.downloadDelay = Duration.zero,
  })  : _directories = Map<String, List<RemoteFsEntry>>.from(directories),
        _existingPaths = Set<String>.from(existingPaths),
        _fileContents = Map<String, List<int>>.from(fileContents),
        _fileModes = Map<String, int>.from(fileModes);

  final Map<String, List<RemoteFsEntry>> _directories;
  final Set<String> _existingPaths;
  final Map<String, List<int>> _fileContents;
  final Map<String, int> _fileModes;
  final Duration downloadDelay;
  final List<String> drives;
  final List<String> uploadedPaths = <String>[];
  final List<String> createdDirs = <String>[];
  final Map<String, (int?, int?)> lastOwnership = <String, (int?, int?)>{};

  Map<String, int> get fileModes => Map<String, int>.unmodifiable(_fileModes);

  @override
  Future<void> close() async {}

  @override
  Future<void> downloadStream(
    String remotePath,
    File localFile, {
    SftpProgress? onProgress,
    SftpCancelToken? cancelToken,
    int? knownSize,
    bool resumeFromLocal = false,
  }) async {
    final bytes = _fileContents[remotePath];
    if (bytes == null) {
      throw StateError('Missing remote file: $remotePath');
    }
    await localFile.parent.create(recursive: true);
    var start = 0;
    if (resumeFromLocal && await localFile.exists()) {
      start = await localFile.length();
    }
    if (downloadDelay > Duration.zero) {
      await Future<void>.delayed(downloadDelay);
      if (cancelToken?.isCancelled == true) {
        throw StateError('Transfer cancelled');
      }
    }
    if (start > 0) {
      await localFile.writeAsBytes(
        bytes.sublist(start),
        mode: FileMode.append,
        flush: true,
      );
    } else {
      await localFile.writeAsBytes(bytes, flush: true);
    }
    onProgress?.call(bytes.length, knownSize ?? bytes.length);
  }

  @override
  Future<void> downloadToSink(
    String remotePath,
    StreamSink<List<int>> sink, {
    SftpProgress? onProgress,
    SftpCancelToken? cancelToken,
    int? knownSize,
  }) async {
    final bytes = _fileContents[remotePath];
    if (bytes == null) {
      throw StateError('Missing remote file: $remotePath');
    }
    if (cancelToken?.isCancelled == true) {
      throw StateError('Transfer cancelled');
    }
    sink.add(Uint8List.fromList(bytes));
    onProgress?.call(bytes.length, knownSize ?? bytes.length);
  }

  @override
  Future<int?> statMode(String path) async => _fileModes[path];

  @override
  Future<void> setPermissions(
    String path,
    int mode, {
    int? userID,
    int? groupID,
  }) async {
    _fileModes[path] = mode;
    lastOwnership[path] = (userID, groupID);
  }

  @override
  Future<bool> exists(String path) async => _existingPaths.contains(path);

  @override
  Future<List<RemoteFsEntry>> listDir(String path) async {
    final entries = _directories[path];
    if (entries == null) {
      throw StateError('Missing directory: $path');
    }
    return List<RemoteFsEntry>.from(entries);
  }

  @override
  Future<List<String>> listDrives({bool forceRefresh = false}) async => drives;

  @override
  Future<void> mkdir(String path) async {
    createdDirs.add(path);
    _directories.putIfAbsent(path, () => <RemoteFsEntry>[]);
  }

  @override
  Future<String?> readRemoteText(String remotePath) {
    throw UnimplementedError();
  }

  @override
  Future<Uint8List> readRemoteBytes(
    String remotePath, {
    int maxBytes = kSftpPreviewMaxBytes,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> removeDir(String path) {
    throw UnimplementedError();
  }

  @override
  Future<void> removeFile(String path) {
    throw UnimplementedError();
  }

  final List<(String, String)> renamedPaths = <(String, String)>[];
  final List<(String, String)> recordedCopies = <(String, String)>[];

  /// File contents by path (mutable copy of the constructor seed).
  Map<String, List<int>> get fileContents =>
      Map<String, List<int>>.unmodifiable(_fileContents);

  @override
  Future<void> rename(String from, String to) async {
    renamedPaths.add((from, to));
    if (from == to) {
      throw StateError('Source and destination are the same file: $from');
    }
    final bytes = _fileContents.remove(from);
    if (bytes != null) {
      _fileContents[to] = bytes;
    }
    if (_existingPaths.remove(from)) {
      _existingPaths.add(to);
    }
  }

  @override
  Future<void> upload(
    File localFile,
    String remotePath, {
    SftpProgress? onProgress,
    SftpCancelToken? cancelToken,
  }) async {
    final bytes = await localFile.readAsBytes();
    uploadedPaths.add(remotePath);
    _fileContents[remotePath] = bytes;
    onProgress?.call(bytes.length, bytes.length);
  }

  @override
  Future<void> writeRemoteBytes(
    String remotePath,
    Uint8List data, {
    bool backup = true,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<void> copyRemoteFile(String fromPath, String toPath) async {
    recordedCopies.add((fromPath, toPath));
    // Mirror the fixed helper contract: a self-copy is refused outright so
    // a truncate-before-read implementation can never silently empty the
    // source. Contents are copied to a fresh list (no aliasing).
    if (fromPath == toPath) {
      throw StateError('Cannot copy a file onto itself: $fromPath');
    }
    final bytes = _fileContents[fromPath];
    if (bytes == null) {
      throw StateError('Missing remote file: $fromPath');
    }
    _fileContents[toPath] = List<int>.from(bytes);
    _existingPaths.add(toPath);
  }
}
