import 'dart:convert';
import 'dart:typed_data';

import 'package:ssh_app/utils/ssh_buffer_reader.dart';

/// Parsed OpenSSH user/host certificate metadata from a `*-cert.pub` line.
///
/// Metadata (principals, key id, validity) is taken from the certificate wire
/// format only. PocketShell does **not** verify the CA signature locally, so
/// treat displayed claims as untrusted until the SSH server accepts them.
class OpenSshCertificate {
  const OpenSshCertificate({
    required this.algorithm,
    required this.wireBlob,
    required this.subjectPublicKeyWire,
    required this.serial,
    required this.certType,
    required this.keyId,
    required this.principals,
    required this.validAfter,
    required this.validBefore,
    this.comment,
  });

  /// Certificate algorithm (e.g. `ssh-ed25519-cert-v01@openssh.com`).
  final String algorithm;

  /// Full certificate blob (includes leading algorithm string).
  final Uint8List wireBlob;

  /// Subject public key in the same wire encoding as
  /// `SSHKeyPair.toPublicKey().encode()` for the matching private key.
  final Uint8List subjectPublicKeyWire;

  final int serial;

  /// `1` = user, `2` = host (OpenSSH PROTOCOL.certkeys).
  final int certType;

  final String keyId;
  final List<String> principals;

  /// Inclusive start of validity (Unix seconds). `0` means unbounded start.
  final int validAfter;

  /// Exclusive end of validity (Unix seconds).
  ///
  /// OpenSSH "forever" (`uint64` max) is stored as a negative sentinel (`< 0`)
  /// because Dart's 64-bit int representation wraps that wire value.
  final int validBefore;

  final String? comment;

  bool get isUserCertificate => certType == 1;

  bool get isHostCertificate => certType == 2;

  DateTime? get validAfterUtc => unixSecondsToUtcDateTime(validAfter);

  DateTime? get validBeforeUtc {
    // OpenSSH "forever" arrives as a negative sentinel from [SshBufferReader].
    if (validBefore <= 0) {
      return null;
    }
    return unixSecondsToUtcDateTime(validBefore);
  }

  bool get hasExpiry => validBeforeUtc != null;

  bool isExpiredAt(DateTime now) {
    final before = validBeforeUtc;
    if (before == null) {
      return false;
    }
    return !now.toUtc().isBefore(before);
  }

  bool get isExpired => isExpiredAt(DateTime.now());

  bool isNotYetValidAt(DateTime now) {
    final after = validAfterUtc;
    if (after == null) {
      return false;
    }
    return now.toUtc().isBefore(after);
  }

  bool get isNotYetValid => isNotYetValidAt(DateTime.now());

  String get validitySummary {
    final after = validAfterUtc;
    final before = validBeforeUtc;
    if (after == null && before == null) {
      return 'no expiry';
    }
    final afterLabel =
        after == null ? 'always' : after.toLocal().toIso8601String();
    final beforeLabel =
        before == null ? 'forever' : before.toLocal().toIso8601String();
    return '$afterLabel → $beforeLabel';
  }

  /// Original `*-cert.pub` line (algorithm, base64 blob, optional comment).
  String toPublicLine() {
    final body = '$algorithm ${base64Encode(wireBlob)}';
    final c = comment?.trim();
    if (c == null || c.isEmpty) {
      return body;
    }
    return '$body $c';
  }
}

/// Result of [tryParseOpenSshCertificateLine].
class OpenSshCertificateParseResult {
  const OpenSshCertificateParseResult._({this.certificate, this.error});

  const OpenSshCertificateParseResult.ok(OpenSshCertificate certificate)
      : this._(certificate: certificate);

  const OpenSshCertificateParseResult.failed(String error)
      : this._(error: error);

  final OpenSshCertificate? certificate;
  final String? error;

  bool get isOk => certificate != null;
}

const Set<String> kOpenSshCertificateAlgorithms = <String>{
  'ssh-ed25519-cert-v01@openssh.com',
  'ssh-rsa-cert-v01@openssh.com',
  'rsa-sha2-256-cert-v01@openssh.com',
  'rsa-sha2-512-cert-v01@openssh.com',
  'ecdsa-sha2-nistp256-cert-v01@openssh.com',
  'ecdsa-sha2-nistp384-cert-v01@openssh.com',
  'ecdsa-sha2-nistp521-cert-v01@openssh.com',
};

/// Returns true when [line] looks like an OpenSSH certificate public key.
bool looksLikeOpenSshCertificateLine(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  final parts = trimmed.split(RegExp(r'\s+'));
  if (parts.length < 2) {
    return false;
  }
  return kOpenSshCertificateAlgorithms.contains(parts.first);
}

/// Maps a certificate algorithm to the expected private-key algorithm name.
String? baseKeyAlgorithmForCertificate(String certAlgorithm) {
  switch (certAlgorithm) {
    case 'ssh-ed25519-cert-v01@openssh.com':
      return 'ssh-ed25519';
    case 'ssh-rsa-cert-v01@openssh.com':
    case 'rsa-sha2-256-cert-v01@openssh.com':
    case 'rsa-sha2-512-cert-v01@openssh.com':
      return 'ssh-rsa';
    case 'ecdsa-sha2-nistp256-cert-v01@openssh.com':
      return 'ecdsa-sha2-nistp256';
    case 'ecdsa-sha2-nistp384-cert-v01@openssh.com':
      return 'ecdsa-sha2-nistp384';
    case 'ecdsa-sha2-nistp521-cert-v01@openssh.com':
      return 'ecdsa-sha2-nistp521';
    default:
      return null;
  }
}

/// Parses a single-line OpenSSH `*-cert.pub` file.
OpenSshCertificateParseResult tryParseOpenSshCertificateLine(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) {
    return const OpenSshCertificateParseResult.failed('empty certificate');
  }
  final parts = trimmed.split(RegExp(r'\s+'));
  if (parts.length < 2) {
    return const OpenSshCertificateParseResult.failed(
      'expected: <type> <base64> [comment]',
    );
  }
  final algorithm = parts[0];
  if (!kOpenSshCertificateAlgorithms.contains(algorithm)) {
    return OpenSshCertificateParseResult.failed(
      'unsupported certificate type: $algorithm',
    );
  }

  late final Uint8List blob;
  try {
    blob = Uint8List.fromList(base64Decode(parts[1]));
  } catch (_) {
    return const OpenSshCertificateParseResult.failed(
      'certificate blob is not valid base64',
    );
  }

  final comment = parts.length > 2 ? parts.sublist(2).join(' ') : null;

  try {
    final cert = _parseCertificateBlob(
      blob,
      expectedAlgorithm: algorithm,
      comment: comment,
    );
    return OpenSshCertificateParseResult.ok(cert);
  } on FormatException catch (e) {
    return OpenSshCertificateParseResult.failed(e.message);
  } catch (_) {
    return const OpenSshCertificateParseResult.failed(
      'could not parse certificate',
    );
  }
}

OpenSshCertificate _parseCertificateBlob(
  Uint8List blob, {
  required String expectedAlgorithm,
  String? comment,
}) {
  final reader = SshBufferReader(blob);
  final algorithm = reader.readUtf8();
  if (algorithm != expectedAlgorithm) {
    throw FormatException(
      'certificate type mismatch: $algorithm vs $expectedAlgorithm',
    );
  }

  // nonce
  reader.readString();
  final subjectPublicKeyWire = _readSubjectPublicKeyWire(reader, algorithm);

  final serial = reader.readUint64();
  final certType = reader.readUint32();
  final keyId = reader.readUtf8();
  final principals = _readPrincipals(reader.readString());
  final validAfter = reader.readUint64();
  final validBeforeRaw = reader.readUint64();

  // critical options, extensions, reserved, signature key, signature
  reader.readString();
  reader.readString();
  reader.readString();
  reader.readString();
  reader.readString();

  return OpenSshCertificate(
    algorithm: algorithm,
    wireBlob: Uint8List.fromList(blob),
    subjectPublicKeyWire: subjectPublicKeyWire,
    serial: serial,
    certType: certType,
    keyId: keyId,
    principals: principals,
    // Negative => OpenSSH forever / high-bit uint64.
    validAfter: validAfter < 0 ? 0 : validAfter,
    validBefore: validBeforeRaw,
    comment: comment,
  );
}

/// Reconstructs the subject key wire blob for private-key matching.
Uint8List _readSubjectPublicKeyWire(
  SshBufferReader reader,
  String algorithm,
) {
  final writer = SshBufferWriter();
  switch (algorithm) {
    case 'ssh-ed25519-cert-v01@openssh.com':
      final pk = reader.readString();
      writer
        ..writeUtf8('ssh-ed25519')
        ..writeString(pk);
      return writer.takeBytes();
    case 'ssh-rsa-cert-v01@openssh.com':
    case 'rsa-sha2-256-cert-v01@openssh.com':
    case 'rsa-sha2-512-cert-v01@openssh.com':
      final e = reader.readString();
      final n = reader.readString();
      writer
        ..writeUtf8('ssh-rsa')
        ..writeString(e)
        ..writeString(n);
      return writer.takeBytes();
    case 'ecdsa-sha2-nistp256-cert-v01@openssh.com':
    case 'ecdsa-sha2-nistp384-cert-v01@openssh.com':
    case 'ecdsa-sha2-nistp521-cert-v01@openssh.com':
      final curve = reader.readString();
      final q = reader.readString();
      final base = baseKeyAlgorithmForCertificate(algorithm)!;
      writer
        ..writeUtf8(base)
        ..writeString(curve)
        ..writeString(q);
      return writer.takeBytes();
    default:
      throw FormatException('unsupported certificate type: $algorithm');
  }
}

/// Converts OpenSSH unix seconds to UTC [DateTime], or null when out of range.
DateTime? unixSecondsToUtcDateTime(int seconds) {
  if (seconds <= 0) {
    return null;
  }
  // DateTime supports roughly ±100_000_000 days from epoch.
  const int maxSafeUnixSeconds = 8640000000000; // ms max / 1000
  if (seconds > maxSafeUnixSeconds) {
    return null;
  }
  try {
    return DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    );
  } on ArgumentError {
    return null;
  }
}

List<String> _readPrincipals(Uint8List packed) {
  if (packed.isEmpty) {
    return const <String>[];
  }
  final reader = SshBufferReader(packed);
  final principals = <String>[];
  while (reader.remaining > 0) {
    principals.add(reader.readUtf8());
  }
  return List<String>.unmodifiable(principals);
}

/// Formats a certificate expiry for UI (local time, or "never").
String formatCertificateExpiry(OpenSshCertificate cert) {
  final before = cert.validBeforeUtc;
  if (before == null) {
    return 'never';
  }
  return before.toLocal().toIso8601String();
}
