import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/utils/certificate_ssh_key_pair.dart';
import 'package:ssh_app/utils/ssh_certificate.dart';

import 'synthetic_ssh_certificate.dart';

void main() {
  final fixtures = Directory('test/fixtures/ssh_certs');

  String readFixture(String name) =>
      File('${fixtures.path}/$name').readAsStringSync().trim();

  group('tryParseOpenSshCertificateLine', () {
    test('parses ed25519 user certificate metadata', () {
      final line = readFixture('valid-cert.pub');
      final result = tryParseOpenSshCertificateLine(line);
      expect(result.isOk, isTrue);
      final cert = result.certificate!;
      expect(cert.algorithm, 'ssh-ed25519-cert-v01@openssh.com');
      expect(cert.isUserCertificate, isTrue);
      expect(cert.keyId, 'pocket-user');
      expect(cert.principals, <String>['ubuntu', 'alice']);
      expect(cert.serial, 42);
      expect(cert.hasExpiry, isTrue);
      expect(cert.isExpired, isFalse);
      expect(cert.comment, 'pocket-test');
      expect(baseKeyAlgorithmForCertificate(cert.algorithm), 'ssh-ed25519');
    });

    test('detects expired certificates', () {
      final line = readFixture('expired-cert.pub');
      final result = tryParseOpenSshCertificateLine(line);
      expect(result.isOk, isTrue);
      final cert = result.certificate!;
      expect(cert.keyId, 'expired-user');
      expect(cert.isExpired, isTrue);
      expect(formatCertificateExpiry(cert), isNot('never'));
    });

    test('rejects plain public keys', () {
      final line = readFixture('user.pub');
      final result = tryParseOpenSshCertificateLine(line);
      expect(result.isOk, isFalse);
      expect(looksLikeOpenSshCertificateLine(line), isFalse);
    });

    test('rejects empty input', () {
      final result = tryParseOpenSshCertificateLine('  ');
      expect(result.isOk, isFalse);
    });
  });

  group('applyCertificateToIdentities', () {
    test('wraps matching ed25519 key pair', () async {
      final ed = await _generateEd25519KeyPair();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final cert = syntheticEd25519UserCertificate(
        publicKey32: Uint8List.fromList(ed.publicKey),
        keyId: 'wrap-user',
        principals: const <String>['ubuntu'],
        serial: 7,
        validAfterUnix: now - 60,
        validBeforeUnix: now + 3600,
      );
      final wrapped = applyCertificateToIdentities(<SSHKeyPair>[ed], cert);
      expect(wrapped, hasLength(1));
      expect(wrapped.first, isA<CertificateSshKeyPair>());
      expect(wrapped.first.type, cert.algorithm);
      expect(wrapped.first.toPublicKey().encode(), cert.wireBlob);
    });

    test('throws when certificate is expired', () async {
      final ed = await _generateEd25519KeyPair();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final cert = syntheticEd25519UserCertificate(
        publicKey32: Uint8List.fromList(ed.publicKey),
        keyId: 'expired-user',
        principals: const <String>['ubuntu'],
        serial: 8,
        validAfterUnix: now - 7200,
        validBeforeUnix: now - 3600,
      );
      expect(
        () => applyCertificateToIdentities(<SSHKeyPair>[ed], cert),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('expired'),
          ),
        ),
      );
    });

    test('throws when certificate is not yet valid', () async {
      final ed = await _generateEd25519KeyPair();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final cert = syntheticEd25519UserCertificate(
        publicKey32: Uint8List.fromList(ed.publicKey),
        keyId: 'future-user',
        principals: const <String>['ubuntu'],
        serial: 9,
        validAfterUnix: now + 3600,
        validBeforeUnix: now + 7200,
      );
      expect(cert.isNotYetValid, isTrue);
      expect(
        () => applyCertificateToIdentities(<SSHKeyPair>[ed], cert),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('not yet valid'),
          ),
        ),
      );
    });

    test('throws when certificate subject key mismatches private key', () async {
      final ed = await _generateEd25519KeyPair();
      final other = await _generateEd25519KeyPair();
      final now = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final cert = syntheticEd25519UserCertificate(
        publicKey32: Uint8List.fromList(other.publicKey),
        keyId: 'mismatch-user',
        principals: const <String>['ubuntu'],
        serial: 10,
        validAfterUnix: now - 60,
        validBeforeUnix: now + 3600,
      );
      expect(
        () => applyCertificateToIdentities(<SSHKeyPair>[ed], cert),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('does not match'),
          ),
        ),
      );
    });
  });

  group('unixSecondsToUtcDateTime', () {
    test('returns null for non-positive and extreme values', () {
      expect(unixSecondsToUtcDateTime(0), isNull);
      expect(unixSecondsToUtcDateTime(-1), isNull);
      expect(unixSecondsToUtcDateTime(8640000000001), isNull);
      expect(
        unixSecondsToUtcDateTime(1700000000)?.year,
        greaterThanOrEqualTo(2023),
      );
    });
  });
}

Future<OpenSSHEd25519KeyPair> _generateEd25519KeyPair() async {
  // Disposable in-memory key — never committed to the repo.
  final keyPair = await Ed25519().newKeyPair();
  final extracted = await keyPair.extract();
  final seed = extracted.bytes;
  final publicKey = extracted.publicKey.bytes;
  final privateKey = Uint8List.fromList(<int>[...seed, ...publicKey]);
  return OpenSSHEd25519KeyPair(
    Uint8List.fromList(publicKey),
    privateKey,
    'test-cert-key',
  );
}
