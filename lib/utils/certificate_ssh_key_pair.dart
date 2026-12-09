import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
// SSHHostKey backs SSHKeyPair.toPublicKey but is not re-exported by dartssh2
// 2.x; a raw blob host key is required for certificate public-key auth.
// ignore: implementation_imports
import 'package:dartssh2/src/ssh_hostkey.dart';

import 'package:ssh_app/utils/ssh_certificate.dart';

/// [SSHKeyPair] that authenticates with an OpenSSH certificate + private key.
///
/// dartssh2 2.x sends `type` + `toPublicKey().encode()` during public-key auth.
/// We present the certificate algorithm/blob while signing with [inner].
class CertificateSshKeyPair implements SSHKeyPair {
  CertificateSshKeyPair({
    required this.inner,
    required this.certificate,
  });

  final SSHKeyPair inner;
  final OpenSshCertificate certificate;

  @override
  String get name => certificate.algorithm;

  @override
  String get type => certificate.algorithm;

  @override
  SSHHostKey toPublicKey() => _RawSshHostKey(certificate.wireBlob);

  @override
  SSHSignature sign(Uint8List data) => inner.sign(data);

  @override
  String toPem() => inner.toPem();
}

class _RawSshHostKey implements SSHHostKey {
  _RawSshHostKey(this._bytes);

  final Uint8List _bytes;

  @override
  Uint8List encode() => _bytes;
}

/// Wraps [pairs] with [certificate] when the private-key algorithm matches.
///
/// Returns the original list when no certificate is provided. Throws
/// [StateError] when the certificate does not match any identity.
List<SSHKeyPair> applyCertificateToIdentities(
  List<SSHKeyPair> pairs,
  OpenSshCertificate? certificate,
) {
  if (certificate == null) {
    return pairs;
  }
  final expected = baseKeyAlgorithmForCertificate(certificate.algorithm);
  if (expected == null) {
    throw StateError(
      'Unsupported SSH certificate type: ${certificate.algorithm}',
    );
  }
  if (!certificate.isUserCertificate) {
    throw StateError('Only OpenSSH user certificates can be used for login');
  }
  if (certificate.isNotYetValid) {
    throw StateError('SSH certificate is not yet valid');
  }
  if (certificate.isExpired) {
    throw StateError('SSH certificate has expired');
  }

  SSHKeyPair? match;
  for (final pair in pairs) {
    if (_keyMatchesCertificateBase(pair, expected) &&
        _subjectKeyMatches(pair, certificate)) {
      match = pair;
      break;
    }
  }
  if (match == null) {
    throw StateError(
      'SSH certificate does not match the selected private key '
      '(expected $expected)',
    );
  }
  return <SSHKeyPair>[
    CertificateSshKeyPair(inner: match, certificate: certificate),
  ];
}

bool _keyMatchesCertificateBase(SSHKeyPair pair, String expectedBase) {
  // RSA keys may report type rsa-sha2-* while name stays ssh-rsa.
  if (expectedBase == 'ssh-rsa') {
    return pair.name == 'ssh-rsa' ||
        pair.type.startsWith('rsa-sha2-') ||
        pair.type == 'ssh-rsa';
  }
  return pair.name == expectedBase || pair.type == expectedBase;
}

bool _subjectKeyMatches(SSHKeyPair pair, OpenSshCertificate certificate) {
  final encoded = pair.toPublicKey().encode();
  final subject = certificate.subjectPublicKeyWire;
  if (encoded.length != subject.length) {
    return false;
  }
  for (var i = 0; i < encoded.length; i++) {
    if (encoded[i] != subject[i]) {
      return false;
    }
  }
  return true;
}
