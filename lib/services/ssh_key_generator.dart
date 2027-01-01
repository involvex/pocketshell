import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' hide SecureRandom;
import 'package:pointycastle/asn1.dart';
import 'package:pointycastle/export.dart';

import '../models/ssh_key.dart';

class SSHKeyGenerator {
  /// Generates a real cryptographic SSH key pair.
  static Future<SSHKey> generateKey(SSHKeyType keyType, String name) async {
    final secureRandom = _createSecureRandom();

    switch (keyType) {
      case SSHKeyType.rsa2048:
        return _generateRSAKey(name, 2048, secureRandom);
      case SSHKeyType.rsa4096:
        return _generateRSAKey(name, 4096, secureRandom);
      case SSHKeyType.ed25519:
        return _generateEd25519Key(name);
      case SSHKeyType.ecdsa256:
        return _generateECKey(name, 'secp256r1', secureRandom);
      case SSHKeyType.ecdsa384:
        return _generateECKey(name, 'secp384r1', secureRandom);
      case SSHKeyType.ecdsa521:
        return _generateECKey(name, 'secp521r1', secureRandom);
    }
  }

  static SecureRandom _createSecureRandom() {
    final secureRandom = FortunaRandom();
    final random = Random.secure();
    final seed = Uint8List(32);
    for (var i = 0; i < 32; i++) {
      seed[i] = random.nextInt(256);
    }
    secureRandom.seed(KeyParameter(seed));
    return secureRandom;
  }

  // ---------------------------------------------------------------------------
  // RSA
  // ---------------------------------------------------------------------------

  static Future<SSHKey> _generateRSAKey(
    String name,
    int bitSize,
    SecureRandom secureRandom,
  ) async {
    final keyParams =
        RSAKeyGeneratorParameters(BigInt.from(65537), bitSize, 64);
    final generator = RSAKeyGenerator();
    generator.init(ParametersWithRandom(keyParams, secureRandom));
    final keyPair = generator.generateKeyPair();

    final publicKey = keyPair.publicKey;
    final privateKey = keyPair.privateKey;

    return SSHKey(
      name: name,
      keyType: bitSize == 2048 ? SSHKeyType.rsa2048 : SSHKeyType.rsa4096,
      publicKey: _encodeRSASshPublicKey(publicKey),
      privateKey: _encodeRSAPrivateKeyPem(privateKey),
    );
  }

  static String _encodeRSASshPublicKey(RSAPublicKey publicKey) {
    // OpenSSH public-key blob: string(algo) || mpint(e) || mpint(n).
    // Omitting the algorithm string or the mpint sign byte produces a blob
    // that SSH servers reject.
    final buffer = BytesBuilder();
    _writeSshString(buffer, Uint8List.fromList('ssh-rsa'.codeUnits));
    _writeSshString(
      buffer,
      _mpintToBytes(publicKey.publicExponent!),
    );
    _writeSshString(buffer, _mpintToBytes(publicKey.modulus!));
    return 'ssh-rsa ${base64Encode(buffer.toBytes())}';
  }

  static String _encodeRSAPrivateKeyPem(RSAPrivateKey privateKey) {
    final n = privateKey.n!;
    final e = privateKey.publicExponent!;
    final d = privateKey.privateExponent!;
    // pointycastle's RSAKeyGenerator does not populate the CRT primes on
    // the returned key, so recover them from (n, e, d) when missing.
    final (p, q) = _rsaPrimes(privateKey);
    final dP = d.remainder(p - BigInt.from(1));
    final dQ = d.remainder(q - BigInt.from(1));
    final qInv = q.modInverse(p);

    final asn1 = ASN1Sequence(elements: [
      ASN1Integer(BigInt.from(0)), // version
      ASN1Integer(n),
      ASN1Integer(e),
      ASN1Integer(d),
      ASN1Integer(p),
      ASN1Integer(q),
      ASN1Integer(dP),
      ASN1Integer(dQ),
      ASN1Integer(qInv),
    ]);
    // pointycastle 4 only populates encodedBytes after encode() is called.
    return _wrapPem('RSA PRIVATE KEY', asn1.encode());
  }

  // ---------------------------------------------------------------------------
  // Ed25519
  // ---------------------------------------------------------------------------

  static Future<SSHKey> _generateEd25519Key(String name) async {
    final algorithm = Ed25519();
    final keyPair = await algorithm.newKeyPair();
    final extracted = await keyPair.extract();

    final seedBytes = Uint8List.fromList(extracted.bytes);
    final publicKeyBytes = Uint8List.fromList(extracted.publicKey.bytes);
    if (seedBytes.length < 32 || publicKeyBytes.length != 32) {
      throw StateError('Unexpected ed25519 key lengths from cryptography');
    }
    // OpenSSH stores the 64-byte expanded private key: seed || public key.
    // A bare 32-byte seed is rejected by dartssh2's signing path.
    final privateKeyBytes = Uint8List(64)
      ..setRange(0, 32, seedBytes.sublist(0, 32))
      ..setRange(32, 64, publicKeyBytes);

    // Public-key blob: string(algo) || string(public key). Encoding the raw
    // 32 bytes directly is not a valid authorized_keys entry.
    final pubKeySsh = BytesBuilder();
    _writeSshString(pubKeySsh, Uint8List.fromList('ssh-ed25519'.codeUnits));
    _writeSshString(pubKeySsh, publicKeyBytes);

    return SSHKey(
      name: name,
      keyType: SSHKeyType.ed25519,
      publicKey: 'ssh-ed25519 ${base64Encode(pubKeySsh.toBytes())}',
      privateKey: _encodeOpenSshPrivateKeyPem(
        publicBlob: pubKeySsh.toBytes(),
        buildPrivateSection: (section) {
          _writeSshString(section, Uint8List.fromList('ssh-ed25519'.codeUnits));
          _writeSshString(section, publicKeyBytes);
          _writeSshString(section, privateKeyBytes);
          _writeSshString(section, Uint8List(0)); // comment
        },
      ),
    );
  }

  /// Encodes an unencrypted single-key OpenSSH private-key PEM.
  ///
  /// The private section is written as one length-prefixed string padded to
  /// a multiple of the 8-byte block size (checkints first, then the
  /// algorithm-specific fields written by [buildPrivateSection]). Writing
  /// the fields directly into the outer buffer — without the length prefix
  /// and with padding computed over the whole file — yields a blob that
  /// `SSHKeyPair.fromPem` cannot parse.
  static String _encodeOpenSshPrivateKeyPem({
    required Uint8List publicBlob,
    required void Function(BytesBuilder section) buildPrivateSection,
  }) {
    final section = BytesBuilder();
    final checkint = _randomUint32();
    section.add(_uint32ToBytes(checkint));
    section.add(_uint32ToBytes(checkint));
    buildPrivateSection(section);
    final sectionBytes = section.toBytes();
    final paddingNeeded = 8 - (sectionBytes.length % 8);
    final padded = Uint8List(sectionBytes.length + paddingNeeded)
      ..setRange(0, sectionBytes.length, sectionBytes);
    for (var i = 0; i < paddingNeeded; i++) {
      padded[sectionBytes.length + i] = i + 1;
    }

    final buffer = BytesBuilder();
    buffer.add(Uint8List.fromList('openssh-key-v1\u0000'.codeUnits));
    _writeSshString(buffer, Uint8List.fromList('none'.codeUnits)); // cipher
    _writeSshString(buffer, Uint8List.fromList('none'.codeUnits)); // kdf
    _writeSshString(buffer, Uint8List(0)); // kdf options
    buffer.add(_uint32ToBytes(1)); // number of keys
    _writeSshString(buffer, publicBlob);
    _writeSshString(buffer, padded);
    return _wrapPem('OPENSSH PRIVATE KEY', buffer.toBytes());
  }

  // ---------------------------------------------------------------------------
  // ECDSA
  // ---------------------------------------------------------------------------

  static Future<SSHKey> _generateECKey(
    String name,
    String curveName,
    SecureRandom secureRandom,
  ) async {
    final domainParams = ECDomainParameters(curveName);
    final keyParams = ECKeyGeneratorParameters(domainParams);
    final generator = ECKeyGenerator();
    generator.init(ParametersWithRandom(keyParams, secureRandom));
    final keyPair = generator.generateKeyPair();

    final ecPublicKey = keyPair.publicKey;
    final ecPrivateKey = keyPair.privateKey;

    final publicKeyBytes = _ecPointToUncompressed(
      ecPublicKey.Q!,
      domainParams,
    );

    return SSHKey(
      name: name,
      keyType: _curveNameToKeyType(curveName),
      publicKey: _encodeECDSASshPublicKey(curveName, publicKeyBytes),
      privateKey: _encodeECDSAPrivateKeyPem(
        curveName: curveName,
        privateKey: ecPrivateKey.d!,
        publicKeyUncompressed: publicKeyBytes,
      ),
    );
  }

  static Uint8List _ecPointToUncompressed(
    ECPoint point,
    ECDomainParameters params,
  ) {
    final x = point.x!.toBigInteger()!;
    final y = point.y!.toBigInteger()!;
    final byteLen = (params.curve.fieldSize + 7) ~/ 8;
    final buffer = Uint8List(1 + byteLen * 2);
    buffer[0] = 0x04;
    _bigIntToBytesInto(x, buffer, 1, byteLen);
    _bigIntToBytesInto(y, buffer, 1 + byteLen, byteLen);
    return buffer;
  }

  static String _encodeECDSASshPublicKey(
    String curveName,
    Uint8List publicKeyBytes,
  ) {
    final sshCurveName = _curveNameToSshCurveName(curveName);
    final buffer = BytesBuilder();
    _writeSshString(
      buffer,
      Uint8List.fromList('ecdsa-sha2-$sshCurveName'.codeUnits),
    );
    _writeSshString(buffer, Uint8List.fromList(sshCurveName.codeUnits));
    _writeSshString(buffer, publicKeyBytes);
    return 'ecdsa-sha2-$sshCurveName ${base64Encode(buffer.toBytes())}';
  }

  static String _encodeECDSAPrivateKeyPem({
    required String curveName,
    required BigInt privateKey,
    required Uint8List publicKeyUncompressed,
  }) {
    // OpenSSH private format: string(algo) || string(curve) || string(Q)
    // || mpint(d) || string(comment). The previous hand-rolled SEC1 encoding
    // stored d as an ASN.1 INTEGER (parsers expect an OCTET STRING) and put
    // the public point in [0] where the curve OID belongs, so dartssh2
    // rejected every generated ECDSA key.
    final sshCurveName = _curveNameToSshCurveName(curveName);
    final algo = 'ecdsa-sha2-$sshCurveName';
    final pubBlob = BytesBuilder();
    _writeSshString(pubBlob, Uint8List.fromList(algo.codeUnits));
    _writeSshString(pubBlob, Uint8List.fromList(sshCurveName.codeUnits));
    _writeSshString(pubBlob, publicKeyUncompressed);

    return _encodeOpenSshPrivateKeyPem(
      publicBlob: pubBlob.toBytes(),
      buildPrivateSection: (section) {
        _writeSshString(section, Uint8List.fromList(algo.codeUnits));
        _writeSshString(section, Uint8List.fromList(sshCurveName.codeUnits));
        _writeSshString(section, publicKeyUncompressed);
        _writeSshString(section, _mpintToBytes(privateKey));
        _writeSshString(section, Uint8List(0)); // comment
      },
    );
  }

  // ---------------------------------------------------------------------------
  // General helpers
  // ---------------------------------------------------------------------------

  /// SSH mpint encoding: minimal big-endian two's-complement bytes. A
  /// leading zero byte is required when the top bit is set, otherwise the
  /// value decodes as negative (e.g. most RSA moduli). Zero encodes empty.
  static Uint8List _mpintToBytes(BigInt number) {
    if (number == BigInt.zero) {
      return Uint8List(0);
    }
    final bytes = _bigIntToBytes(number);
    if (bytes.isNotEmpty && (bytes.first & 0x80) != 0) {
      return Uint8List.fromList(<int>[0, ...bytes]);
    }
    return bytes;
  }

  /// Returns the CRT primes (p, q) for [privateKey], factoring the modulus
  /// from (n, e, d) when the generator left them unset.
  static (BigInt, BigInt) _rsaPrimes(RSAPrivateKey privateKey) {
    final n = privateKey.n!;
    final p = privateKey.p;
    final q = privateKey.q;
    if (p != null && q != null && p * q == n) {
      return (p, q);
    }
    return _factorRsaModulus(
      n,
      privateKey.publicExponent!,
      privateKey.privateExponent!,
    );
  }

  /// Standard randomized factorization of an RSA modulus given e and d:
  /// write e*d - 1 = 2^s * r with r odd, then search for a nontrivial
  /// square root of 1 mod n via repeated squaring of g^r.
  static (BigInt, BigInt) _factorRsaModulus(BigInt n, BigInt e, BigInt d) {
    var r = e * d - BigInt.one;
    var s = 0;
    while (r.isEven) {
      r = r >> 1;
      s++;
    }
    final random = Random.secure();
    final byteLength = (n.bitLength + 7) ~/ 8;
    for (var attempt = 0; attempt < 500; attempt++) {
      var g = BigInt.zero;
      for (var i = 0; i < byteLength; i++) {
        g = (g << 8) | BigInt.from(random.nextInt(256));
      }
      g = g % (n - BigInt.two) + BigInt.two;
      var y = g.modPow(r, n);
      if (y == BigInt.one || y == n - BigInt.one) {
        continue;
      }
      for (var j = 0; j < s; j++) {
        final x = y.modPow(BigInt.two, n);
        if (x == BigInt.one) {
          final p = _gcd(y - BigInt.one, n);
          if (p > BigInt.one && p < n) {
            return (p, n ~/ p);
          }
          break;
        }
        if (x == n - BigInt.one) {
          break;
        }
        y = x;
      }
    }
    throw StateError('Failed to recover RSA CRT primes from (n, e, d)');
  }

  static BigInt _gcd(BigInt a, BigInt b) {
    var x = a.abs();
    var y = b.abs();
    while (y != BigInt.zero) {
      final remainder = x % y;
      x = y;
      y = remainder;
    }
    return x;
  }

  static Uint8List _bigIntToBytes(BigInt number) {
    final hex = number.toRadixString(16);
    final padded = hex.length.isOdd ? '0$hex' : hex;
    final bytes = <int>[];
    for (var i = 0; i < padded.length; i += 2) {
      bytes.add(int.parse(padded.substring(i, i + 2), radix: 16));
    }
    var start = 0;
    while (start < bytes.length - 1 && bytes[start] == 0) {
      start++;
    }
    return Uint8List.fromList(bytes.sublist(start));
  }

  static void _bigIntToBytesInto(
    BigInt number,
    Uint8List buffer,
    int offset,
    int byteLength,
  ) {
    final bytes = _bigIntToBytes(number);
    final start = offset + byteLength - bytes.length;
    buffer.setRange(start, start + bytes.length, bytes);
  }

  static void _writeSshString(BytesBuilder buffer, Uint8List data) {
    buffer.add(_uint32ToBytes(data.length));
    buffer.add(data);
  }

  static Uint8List _uint32ToBytes(int value) {
    return Uint8List(4)..buffer.asByteData().setInt32(0, value, Endian.big);
  }

  static int _randomUint32() {
    final random = Random.secure();
    return random.nextInt(0x100000000);
  }

  static String _wrapPem(String label, Uint8List derBytes) {
    final b64 = base64Encode(derBytes);
    final buffer = StringBuffer('-----BEGIN $label-----\n');
    for (var i = 0; i < b64.length; i += 64) {
      final end = min(i + 64, b64.length);
      buffer.writeln(b64.substring(i, end));
    }
    buffer.write('-----END $label-----\n');
    return buffer.toString();
  }

  static SSHKeyType _curveNameToKeyType(String curveName) {
    return switch (curveName) {
      'secp256r1' => SSHKeyType.ecdsa256,
      'secp384r1' => SSHKeyType.ecdsa384,
      'secp521r1' => SSHKeyType.ecdsa521,
      _ => throw ArgumentError('Unknown curve: $curveName'),
    };
  }

  static String _curveNameToSshCurveName(String curveName) {
    return switch (curveName) {
      'secp256r1' => 'nistp256',
      'secp384r1' => 'nistp384',
      'secp521r1' => 'nistp521',
      _ => throw ArgumentError('Unknown curve: $curveName'),
    };
  }
}
