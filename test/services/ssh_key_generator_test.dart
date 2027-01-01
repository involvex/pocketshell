import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/ssh_key.dart';
import 'package:ssh_app/services/ssh_key_generator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Every key type PocketShell can generate must round-trip through the
  // exact parser used at connection time (dartssh2 SSHKeyPair.fromPem),
  // must sign, and its stored authorized_keys line must match the public
  // blob derived from the private key. Before the fix every type failed:
  // RSA/ECDSA crashed on null CRT/curve fields and Ed25519 produced an
  // unparseable private blob and a raw-bytes public key.
  for (final type in SSHKeyType.values) {
    test('generated ${type.name} key parses, signs, and matches public key',
        () async {
      final key = await SSHKeyGenerator.generateKey(type, 'test-${type.name}');

      expect(key.keyType, type);
      expect(key.privateKey, startsWith('-----BEGIN '));
      expect(key.privateKey, contains('PRIVATE KEY-----'));

      final pairs = SSHKeyPair.fromPem(key.privateKey);
      expect(pairs, hasLength(1));

      // Stored public line must be `<algo> <base64(blob)>` where the blob
      // is exactly what dartssh2 derives from the private key.
      final parts = key.publicKey.trim().split(RegExp(r'\s+'));
      expect(parts, hasLength(2), reason: 'public key: ${key.publicKey}');
      expect(parts[0], pairs.single.name);
      expect(parts[1], base64Encode(pairs.single.toPublicKey().encode()));

      // Authenticating must work, not just parsing.
      final signature =
          pairs.single.sign(Uint8List.fromList(utf8.encode('probe')));
      expect(signature.encode(), isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  test('generated ed25519 public key is an OpenSSH blob, not raw bytes',
      () async {
    final key = await SSHKeyGenerator.generateKey(SSHKeyType.ed25519, 'e');
    final blob = base64Decode(key.publicKey.split(' ')[1]);
    // string("ssh-ed25519") || string(32-byte key)
    expect(blob.length, 4 + 11 + 4 + 32);
  });

  test('generated rsa public key blob starts with the ssh-rsa algorithm',
      () async {
    final key = await SSHKeyGenerator.generateKey(SSHKeyType.rsa2048, 'r');
    final blob = base64Decode(key.publicKey.split(' ')[1]);
    expect(utf8.decode(blob.sublist(4, 11)), 'ssh-rsa');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
