import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/services/saf_file_service.dart';

/// Records MethodChannel calls and replays scripted results/errors.
class _FakeSafChannel {
  final List<(String, Object?)> calls = <(String, Object?)>[];
  Object? Function(String method, Object? arguments)? responder;

  Future<dynamic> handle(MethodCall call) async {
    calls.add((call.method, call.arguments));
    final result = responder?.call(call.method, call.arguments);
    if (result is PlatformException) {
      throw result;
    }
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LocalDownloadTarget.classify', () {
    test('file URIs are filesystem targets', () {
      final target = LocalDownloadTarget.classify(
        Uri.parse('file:///storage/emulated/0/Download'),
      );
      expect(target.kind, LocalTargetKind.fileSystem);
      expect(target.isSafTree, isFalse);
      // toFilePath() uses host separators (\) on Windows; normalise so the
      // expectation holds on every platform the suite runs on.
      expect(
        target.directory.path.replaceAll(r'\', '/'),
        '/storage/emulated/0/Download',
      );
    });

    test('content tree URIs are SAF targets, not filesystem paths', () {
      const tree =
          'content://com.android.externalstorage.documents/tree/primary%3ADownload';
      final target = LocalDownloadTarget.classify(Uri.parse(tree));
      expect(target.kind, LocalTargetKind.safTree);
      expect(target.isSafTree, isTrue);
      expect(target.treeUri, tree);
    });

    test('other schemes are unsupported with an explanation', () {
      final target = LocalDownloadTarget.classify(Uri.parse('https://x/y'));
      expect(target.kind, LocalTargetKind.unsupported);
      expect(target.unsupportedMessage, contains('cannot be used'));
    });
  });

  group('normalizeSafRelativePath', () {
    test('keeps nested relative paths and unifies separators', () {
      expect(normalizeSafRelativePath('proj/sub/a.txt'), 'proj/sub/a.txt');
      expect(normalizeSafRelativePath(r'proj\sub\a.txt'), 'proj/sub/a.txt');
      expect(normalizeSafRelativePath('/a.txt'), 'a.txt');
      expect(normalizeSafRelativePath('./a//b.txt'), 'a/b.txt');
    });

    test('rejects empty and traversal paths', () {
      expect(() => normalizeSafRelativePath(''), throwsArgumentError);
      expect(
          () => normalizeSafRelativePath('../evil.txt'), throwsArgumentError);
      expect(
        () => normalizeSafRelativePath('ok/../../evil.txt'),
        throwsArgumentError,
      );
    });
  });

  group('MethodChannelSafFileGateway', () {
    late _FakeSafChannel fake;
    late MethodChannelSafFileGateway gateway;

    setUp(() {
      fake = _FakeSafChannel();
      final channel = MethodChannel(
        'com.involvex.ssh_app/saf_file',
        const StandardMethodCodec(),
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(channel.name, (ByteData? message) async {
        final call = channel.codec.decodeMethodCall(message);
        try {
          final result = await fake.handle(call);
          return channel.codec.encodeSuccessEnvelope(result);
        } on PlatformException catch (error) {
          return channel.codec.encodeErrorEnvelope(
            code: error.code,
            message: error.message,
            details: error.details,
          );
        }
      });
      gateway = MethodChannelSafFileGateway(channel: channel);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMessageHandler(channel.name, null);
      });
    });

    test('openOutput/write/close round-trips through the channel', () async {
      fake.responder = (method, arguments) {
        if (method == 'openOutput') {
          return 'session-1';
        }
        return null;
      };
      final session = await gateway.openOutput(
        treeUri: 'content://tree/primary%3ADownload',
        relativePath: 'dir/a.txt',
        overwrite: true,
      );
      await session.write(Uint8List.fromList(<int>[1, 2, 3]));
      await session.close();

      expect(fake.calls.map((c) => c.$1),
          <String>['openOutput', 'writeBytes', 'closeOutput']);
      final openArgs = fake.calls.first.$2 as Map<Object?, Object?>;
      expect(openArgs['relativePath'], 'dir/a.txt');
      expect(openArgs['overwrite'], isTrue);
      final writeArgs = fake.calls[1].$2 as Map<Object?, Object?>;
      expect(writeArgs['id'], 'session-1');
      expect(writeArgs['bytes'], Uint8List.fromList(<int>[1, 2, 3]));
    });

    test('exists forwards the tree uri and normalized path', () async {
      fake.responder = (method, arguments) => true;
      final result = await gateway.exists('content://tree/x', 'a/b.txt');
      expect(result, isTrue);
      final args = fake.calls.single.$2 as Map<Object?, Object?>;
      expect(args['treeUri'], 'content://tree/x');
      expect(args['relativePath'], 'a/b.txt');
    });

    test('platform permission errors become clear SafFileExceptions', () async {
      fake.responder = (method, arguments) => throw PlatformException(
            code: 'PERMISSION',
            message: 'Permission Denial: ...',
          );
      await expectLater(
        gateway.openOutput(
          treeUri: 'content://tree/x',
          relativePath: 'a.txt',
          overwrite: true,
        ),
        throwsA(
          isA<SafFileException>()
              .having((e) => e.code, 'code', 'PERMISSION')
              .having(
                (e) => e.message,
                'message',
                contains('denied access to the selected folder'),
              ),
        ),
      );
    });
  });

  group('SafOutputSink', () {
    test('streams queued chunks to the session in order', () async {
      final session = _RecordingSession();
      final sink = SafOutputSink(session);
      sink.add(<int>[1, 2]);
      sink.add(<int>[]);
      sink.add(<int>[3]);
      await sink.close();
      await sink.done;
      expect(session.chunks, <Uint8List>[
        Uint8List.fromList(<int>[1, 2]),
        Uint8List.fromList(<int>[3]),
      ]);
      expect(session.closed, isTrue);
    });

    test('flush surfaces session write failures', () async {
      final session = _RecordingSession()..failWrites = true;
      final sink = SafOutputSink(session);
      sink.add(<int>[1]);
      await expectLater(sink.flush(), throwsA(isA<SafFileException>()));
      await sink.abort();
      await sink.close();
      expect(session.aborted, isTrue);
    });

    test('abort drains pending writes without reporting them again', () async {
      final session = _RecordingSession()..failWrites = true;
      final sink = SafOutputSink(session);
      sink.add(<int>[1]);
      await sink.abort();
      await sink.close();
      await sink.done;
      expect(session.aborted, isTrue);
    });

    test('flush waits for gated writes before completing', () async {
      final session = _GatedSession();
      final sink = SafOutputSink(session);
      sink.add(<int>[1]);
      sink.add(<int>[2]);
      var flushCompleted = false;
      final flushFuture = sink.flush();
      final tracked = flushFuture.then((_) {
        flushCompleted = true;
      });
      // Let queued microtasks run; a non-blocking flush would finish here.
      for (var attempt = 0; attempt < 3; attempt++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(flushCompleted, isFalse);
      expect(session.chunks, isEmpty);

      session.release();
      await tracked;
      expect(flushCompleted, isTrue);
      expect(session.chunks, <Uint8List>[
        Uint8List.fromList(<int>[1]),
        Uint8List.fromList(<int>[2]),
      ]);
      await sink.close();
    });

    test('addStream waits for each write before consuming the next chunk',
        () async {
      final session = _GatedSession();
      final sink = SafOutputSink(session);
      var streamCompleted = false;
      final streamed = sink.addStream(
        Stream<List<int>>.fromIterable(<List<int>>[
          <int>[1],
          <int>[2],
        ]),
      );
      final tracked = streamed.then((_) {
        streamCompleted = true;
      });
      for (var attempt = 0; attempt < 3; attempt++) {
        await Future<void>.delayed(Duration.zero);
      }
      // Backpressure: with the first write gated, addStream must stay
      // suspended instead of queueing the whole stream in memory.
      expect(streamCompleted, isFalse);
      expect(session.chunks, isEmpty);

      session.release();
      await tracked;
      expect(streamCompleted, isTrue);
      expect(session.chunks, <Uint8List>[
        Uint8List.fromList(<int>[1]),
        Uint8List.fromList(<int>[2]),
      ]);
      await sink.close();
    });
  });
}

class _RecordingSession implements SafOutputSession {
  final List<Uint8List> chunks = <Uint8List>[];
  bool closed = false;
  bool aborted = false;
  bool failWrites = false;

  @override
  Future<void> write(Uint8List bytes) async {
    if (failWrites) {
      throw SafFileException('disk full (test)', code: 'SAF_ERROR');
    }
    chunks.add(bytes);
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
  }
}

/// Session whose writes block until [release] is called, so tests can
/// observe whether the sink applies backpressure while a write is in flight.
class _GatedSession implements SafOutputSession {
  final List<Uint8List> chunks = <Uint8List>[];
  final Completer<void> _gate = Completer<void>();
  bool closed = false;
  bool aborted = false;

  void release() {
    if (!_gate.isCompleted) {
      _gate.complete();
    }
  }

  @override
  Future<void> write(Uint8List bytes) async {
    await _gate.future;
    chunks.add(bytes);
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
  }
}
