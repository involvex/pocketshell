import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/ssh_key.dart';

void main() {
  test('toJson omits private key and passphrase by default', () {
    final key = SSHKey(
      name: 'test',
      keyType: SSHKeyType.ed25519,
      publicKey: 'ssh-ed25519 AAAA',
      privateKey: '-----BEGIN OPENSSH PRIVATE KEY-----\nsecret\n-----END OPENSSH PRIVATE KEY-----',
      passphrase: 'hunter2',
      certificatePublicKey: 'ssh-ed25519-cert-v01@openssh.com AAAA comment',
    );

    final json = key.toJson();
    expect(json.containsKey('privateKey'), isFalse);
    expect(json.containsKey('passphrase'), isFalse);
    expect(json['publicKey'], 'ssh-ed25519 AAAA');
    expect(
      json['certificatePublicKey'],
      'ssh-ed25519-cert-v01@openssh.com AAAA comment',
    );
  });

  test('toJson can include secrets only when explicitly requested', () {
    final key = SSHKey(
      name: 'test',
      keyType: SSHKeyType.ed25519,
      publicKey: 'ssh-ed25519 AAAA',
      privateKey: 'PRIVATE',
      passphrase: 'secret',
    );

    final json = key.toJson(
      includePrivateKey: true,
      includePassphrase: true,
    );
    expect(json['privateKey'], 'PRIVATE');
    expect(json['passphrase'], 'secret');
  });

  test('fromJson round-trips certificatePublicKey and copyWith clear', () {
    final key = SSHKey(
      id: 'id-1',
      name: 'test',
      keyType: SSHKeyType.ed25519,
      publicKey: 'ssh-ed25519 AAAA',
      privateKey: 'PRIVATE',
      certificatePublicKey: 'ssh-ed25519-cert-v01@openssh.com AAAA',
      createdAt: DateTime.utc(2026, 1, 2),
    );
    final restored = SSHKey.fromJson(key.toJson(includePrivateKey: true));
    expect(restored.certificatePublicKey, key.certificatePublicKey);
    expect(restored.hasCertificate, isTrue);
    expect(restored.copyWith(clearCertificate: true).hasCertificate, isFalse);
  });
}
