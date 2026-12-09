import 'dart:convert';
import 'dart:typed_data';

import 'package:ssh_app/utils/ssh_certificate.dart';

/// Builds a minimal OpenSSH ed25519 *user* certificate blob for tests.
///
/// The CA signature fields are placeholders — PocketShell only parses metadata
/// and presents the wire blob; it does not verify the CA signature locally.
OpenSshCertificate syntheticEd25519UserCertificate({
  required Uint8List publicKey32,
  required String keyId,
  required List<String> principals,
  required int serial,
  required int validAfterUnix,
  required int validBeforeUnix,
  String comment = 'test',
}) {
  if (publicKey32.length != 32) {
    throw ArgumentError.value(publicKey32.length, 'publicKey32', 'need 32 bytes');
  }

  final writer = _SshBufferWriter()
    ..writeUtf8('ssh-ed25519-cert-v01@openssh.com')
    ..writeString(Uint8List(16)) // nonce
    ..writeString(publicKey32)
    ..writeUint64(serial)
    ..writeUint32(1) // user cert
    ..writeUtf8(keyId)
    ..writeString(_packPrincipals(principals))
    ..writeUint64(validAfterUnix)
    ..writeUint64(validBeforeUnix)
    ..writeString(Uint8List(0)) // critical options
    ..writeString(Uint8List(0)) // extensions
    ..writeString(Uint8List(0)) // reserved
    ..writeString(Uint8List(0)) // signature key
    ..writeString(Uint8List(0)); // signature

  final blob = writer.takeBytes();
  final line =
      'ssh-ed25519-cert-v01@openssh.com ${base64Encode(blob)} $comment';
  final parsed = tryParseOpenSshCertificateLine(line);
  if (!parsed.isOk || parsed.certificate == null) {
    throw StateError('synthetic cert failed to parse: ${parsed.error}');
  }
  return parsed.certificate!;
}

Uint8List _packPrincipals(List<String> principals) {
  final writer = _SshBufferWriter();
  for (final principal in principals) {
    writer.writeUtf8(principal);
  }
  return writer.takeBytes();
}

class _SshBufferWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void writeUint32(int value) {
    _builder.add([
      (value >> 24) & 0xff,
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ]);
  }

  void writeUint64(int value) {
    // OpenSSH forever is all 0xff; for tests we pass non-negative unix times
    // or -1 for forever.
    if (value < 0) {
      _builder.add(List<int>.filled(8, 0xff));
      return;
    }
    for (var shift = 56; shift >= 0; shift -= 8) {
      _builder.addByte((value >> shift) & 0xff);
    }
  }

  void writeString(Uint8List bytes) {
    writeUint32(bytes.length);
    _builder.add(bytes);
  }

  void writeUtf8(String value) {
    writeString(Uint8List.fromList(utf8.encode(value)));
  }

  Uint8List takeBytes() => _builder.takeBytes();
}
