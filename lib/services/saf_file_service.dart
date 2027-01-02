import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter/services.dart';

/// Error surfaced when writing into a user-picked Android SAF folder fails.
/// Carries a user-presentable message (never a raw platform exception).
class SafFileException implements Exception {
  SafFileException(this.message, {this.code});

  final String message;
  final String? code;

  @override
  String toString() => message;
}

/// User-presentable message for a failed SAF download of [relativePath].
String safDownloadFailureMessage(Object error, String relativePath) {
  if (error is SafFileException) {
    return error.message;
  }
  return 'Downloading "$relativePath" into the selected folder failed: $error';
}

/// Normalizes a SAF-relative path (`/` separated, no leading slash).
/// Throws [ArgumentError] for empty paths or `..` segments so a remote file
/// name can never escape the picked folder tree.
String normalizeSafRelativePath(String relativePath) {
  final unified = relativePath.replaceAll(r'\', '/');
  final segments = unified
      .split('/')
      .where((segment) => segment.isNotEmpty && segment != '.')
      .toList();
  if (segments.isEmpty) {
    throw ArgumentError.value(
      relativePath,
      'relativePath',
      'Path must name a file inside the selected folder',
    );
  }
  if (segments.contains('..')) {
    throw ArgumentError.value(
      relativePath,
      'relativePath',
      'Parent-directory segments are not allowed',
    );
  }
  return segments.join('/');
}

enum LocalTargetKind { fileSystem, safTree, unsupported }

/// Classification of a directory picked with `FilePicker.pickDirectory()`.
///
/// On Android the picker returns a `content://` Storage Access Framework
/// tree URI, which is *not* a filesystem path: handing it to `dart:io`
/// `Directory`/`File` always fails. Downloads must therefore go through the
/// SAF gateway on Android, while desktop picks are plain `file://` paths.
class LocalDownloadTarget {
  const LocalDownloadTarget._(this.uri, this.kind);

  factory LocalDownloadTarget.classify(Uri uri) {
    switch (uri.scheme) {
      case 'file':
        return LocalDownloadTarget._(uri, LocalTargetKind.fileSystem);
      case 'content':
        return LocalDownloadTarget._(uri, LocalTargetKind.safTree);
      default:
        return LocalDownloadTarget._(uri, LocalTargetKind.unsupported);
    }
  }

  final Uri uri;
  final LocalTargetKind kind;

  bool get isSafTree => kind == LocalTargetKind.safTree;

  /// The tree URI string to hand to the SAF gateway.
  String get treeUri => uri.toString();

  /// Filesystem directory for [LocalTargetKind.fileSystem] targets.
  Directory get directory => Directory(uri.toFilePath());

  String get unsupportedMessage =>
      'The picked location ("${uri.scheme}://…") cannot be used as a '
      'download folder. Pick a folder on this device instead.';
}

/// One open SAF output document. Writes are sequential.
abstract interface class SafOutputSession {
  Future<void> write(Uint8List bytes);

  /// Flushes and closes; the document stays in place.
  Future<void> close();

  /// Closes and deletes the partially written document.
  Future<void> abort();
}

/// Gateway for reading/writing inside a SAF tree picked by the user.
abstract interface class SafFileGateway {
  Future<bool> exists(String treeUri, String relativePath);

  Future<void> delete(String treeUri, String relativePath);

  Future<SafOutputSession> openOutput({
    required String treeUri,
    required String relativePath,
    required bool overwrite,
  });
}

/// [SafFileGateway] backed by the Android MethodChannel implemented in
/// `MainActivity`/`SafFileHandler.kt` (framework DocumentsContract APIs,
/// no extra dependencies).
class MethodChannelSafFileGateway implements SafFileGateway {
  MethodChannelSafFileGateway({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.involvex.ssh_app/saf_file';

  final MethodChannel _channel;

  SafFileException _wrapPlatformError(PlatformException error) {
    final detail = error.message?.trim();
    final hint = switch (error.code) {
      'PERMISSION' =>
        'Android denied access to the selected folder. Pick the folder '
            'again and allow access.',
      'ALREADY_EXISTS' => 'A file with that name already exists there.',
      'NOT_FOUND' => 'The selected folder no longer exists.',
      _ => 'Writing to the selected folder failed.',
    };
    return SafFileException(
      detail == null || detail.isEmpty ? hint : '$hint ($detail)',
      code: error.code,
    );
  }

  @override
  Future<bool> exists(String treeUri, String relativePath) async {
    try {
      final result =
          await _channel.invokeMethod<bool>('exists', <String, Object?>{
        'treeUri': treeUri,
        'relativePath': normalizeSafRelativePath(relativePath),
      });
      return result ?? false;
    } on PlatformException catch (error) {
      throw _wrapPlatformError(error);
    } on MissingPluginException {
      throw SafFileException(
        'SAF folders are only supported on Android. '
        'Pick a folder on local disk instead.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }

  @override
  Future<void> delete(String treeUri, String relativePath) async {
    try {
      await _channel.invokeMethod<void>('delete', <String, Object?>{
        'treeUri': treeUri,
        'relativePath': normalizeSafRelativePath(relativePath),
      });
    } on PlatformException catch (error) {
      throw _wrapPlatformError(error);
    } on MissingPluginException {
      throw SafFileException(
        'SAF folders are only supported on Android.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }

  @override
  Future<SafOutputSession> openOutput({
    required String treeUri,
    required String relativePath,
    required bool overwrite,
  }) async {
    try {
      final String? sessionId =
          await _channel.invokeMethod<String>('openOutput', <String, Object?>{
        'treeUri': treeUri,
        'relativePath': normalizeSafRelativePath(relativePath),
        'overwrite': overwrite,
      });
      if (sessionId == null || sessionId.isEmpty) {
        throw SafFileException(
          'Android did not open the destination file in the selected folder.',
          code: 'OPEN_FAILED',
        );
      }
      return _ChannelSafOutputSession(_channel, sessionId, _wrapPlatformError);
    } on PlatformException catch (error) {
      throw _wrapPlatformError(error);
    } on MissingPluginException {
      throw SafFileException(
        'SAF folders are only supported on Android. '
        'Pick a folder on local disk instead.',
        code: 'UNSUPPORTED_PLATFORM',
      );
    }
  }
}

class _ChannelSafOutputSession implements SafOutputSession {
  _ChannelSafOutputSession(this._channel, this._id, this._wrap);

  final MethodChannel _channel;
  final String _id;
  final SafFileException Function(PlatformException error) _wrap;
  bool _finished = false;

  @override
  Future<void> write(Uint8List bytes) async {
    if (_finished) {
      throw StateError('SAF output session already finished');
    }
    try {
      await _channel.invokeMethod<void>('writeBytes', <String, Object?>{
        'id': _id,
        'bytes': bytes,
      });
    } on PlatformException catch (error) {
      throw _wrap(error);
    }
  }

  @override
  Future<void> close() async {
    if (_finished) {
      return;
    }
    _finished = true;
    try {
      await _channel.invokeMethod<void>('closeOutput', <String, Object?>{
        'id': _id,
      });
    } on PlatformException catch (error) {
      throw _wrap(error);
    }
  }

  @override
  Future<void> abort() async {
    if (_finished) {
      return;
    }
    _finished = true;
    try {
      await _channel.invokeMethod<void>('abortOutput', <String, Object?>{
        'id': _id,
      });
    } on PlatformException catch (_) {
      // Abort is best-effort cleanup after a real failure; the original
      // error (already shown to the user) stands.
    } on MissingPluginException {
      // Same: best-effort cleanup only.
    }
  }
}

/// [StreamSink] adapter over a [SafOutputSession] so the SFTP download loop
/// can stream into a SAF document exactly like it streams into a file.
/// Writes are queued sequentially; [flush]/[close] rethrow the first write
/// failure, and [done] completes when the sink is closed or aborted.
class SafOutputSink implements StreamSink<List<int>> {
  SafOutputSink(this._session);

  final SafOutputSession _session;
  Future<void> _pending = Future<void>.value();
  final Completer<void> _done = Completer<void>();
  bool _closed = false;

  @override
  void add(List<int> data) {
    if (_closed) {
      throw StateError('Cannot add data after closing a SAF sink');
    }
    if (data.isEmpty) {
      return;
    }
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    _pending = _pending.then((_) => _session.write(bytes));
    // The failure rides on [_pending] and is rethrown by flush()/close();
    // this handler only prevents an interim unhandled-error report while
    // the caller is still streaming.
    _pending.catchError((Object error, StackTrace stackTrace) {});
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    _pending = _pending.then((_) => throw error);
    _pending.catchError((Object error, StackTrace stackTrace) {});
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
      // Same backpressure contract as the download loop: add() only
      // queues, so await the write before consuming the next chunk or a
      // fast source buffers the whole stream in memory.
      await flush();
    }
  }

  /// Future of all writes queued so far (does not close the session).
  Future<void> flush() => _pending;

  @override
  Future<void> close() async {
    if (_closed) {
      return _done.future;
    }
    _closed = true;
    try {
      await _pending;
      await _session.close();
      if (!_done.isCompleted) {
        _done.complete();
      }
    } catch (_) {
      if (!_done.isCompleted) {
        _done.complete();
      }
      rethrow;
    }
    return _done.future;
  }

  /// Aborts the session (deletes the partial document) after a failure.
  Future<void> abort() async {
    _closed = true;
    // Drain (and swallow) queued writes so their errors, already reported
    // to the caller as the download failure, stay handled.
    await _pending.catchError((Object error, StackTrace stackTrace) {});
    await _session.abort();
    if (!_done.isCompleted) {
      _done.complete();
    }
  }

  @override
  Future<void> get done => _done.future;
}
