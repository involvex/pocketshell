import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/ssh_key.dart';
import '../services/config_service.dart';
import '../services/ppk_import_service.dart';
import '../services/secure_storage_service.dart';
import '../services/ssh_key_generator.dart';
import '../services/window_secure_flag.dart';
import '../utils/certificate_ssh_key_pair.dart';
import '../utils/ssh_certificate.dart';
import '../utils/ssh_key_fingerprint.dart';

class KeyManager extends StatefulWidget {
  const KeyManager({super.key});

  @override
  State<KeyManager> createState() => _KeyManagerState();
}

class _KeyManagerState extends State<KeyManager> {
  List<SSHKey> _keys = <SSHKey>[];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadKeys();
  }

  Future<void> _loadKeys() async {
    final keyData = await ConfigService.getSSHKeys();
    final migratedPass =
        await SecureStorageService.migrateKeyPassphrases(keyData);
    final migratedPriv =
        await SecureStorageService.migratePrivateKeys(migratedPass);
    if (!identical(migratedPriv, keyData)) {
      await ConfigService.saveSSHKeys(migratedPriv);
    }
    final keys = <SSHKey>[];
    for (final raw in migratedPriv) {
      final keyId = raw['id'] as String;
      final privateKey = await SecureStorageService.readPrivateKey(keyId) ??
          (raw['privateKey'] as String? ?? '');
      final passphrase = await SecureStorageService.readKeyPassphrase(keyId) ??
          raw['passphrase'] as String?;

      final key = SSHKey.fromJson(raw, privateKeyOverride: privateKey);
      keys.add(
        passphrase == null || passphrase == key.passphrase
            ? key
            : key.copyWith(passphrase: passphrase),
      );
    }
    setState(() {
      _keys = keys;
    });
  }

  Future<void> _saveKeys() async {
    for (final key in _keys) {
      await SecureStorageService.writeKeyPassphrase(key.id, key.passphrase);
      await SecureStorageService.writePrivateKey(key.id, key.privateKey);
    }
    await ConfigService.saveSSHKeys(
      _keys.map((e) => e.toJson(includePrivateKey: false)).toList(),
    );
  }

  Future<void> _generateKey(SSHKeyType keyType, String name) async {
    setState(() => _isLoading = true);

    try {
      final key = await SSHKeyGenerator.generateKey(keyType, name);
      setState(() {
        _keys.add(key);
      });
      await _saveKeys();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Generated ${key.name} without a passphrase. '
            'Set one from the key list for protection.',
          ),
          action: SnackBarAction(
            label: 'Set now',
            onPressed: () {
              // ignore: discarded_futures
              _showSetPassphraseDialog(key);
            },
          ),
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _importPpk() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['ppk'],
    );
    if (result.isEmpty) {
      return;
    }
    final file = result.first;
    final path = file.path;
    if (path == null) {
      return;
    }
    final contents = await File(path).readAsString();
    if (!PpkImportService.looksLikePpk(contents)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Not a PuTTY PPK v2/v3 file')),
      );
      return;
    }

    String? passphrase;
    if (contents.contains('Encryption: aes256-cbc')) {
      passphrase = await _promptPassphrase('PPK passphrase');
      if (passphrase == null) {
        return;
      }
    }

    setState(() => _isLoading = true);
    try {
      final imported = await const PpkImportService().importPpk(
        contents,
        passphrase: passphrase,
        name: file.name.replaceAll(RegExp(r'\.ppk$', caseSensitive: false), ''),
      );
      setState(() {
        _keys.add(imported.key);
      });
      await _saveKeys();
      if (!mounted) return;
      final missingPassphrase = !_hasPassphrase(imported.key);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            missingPassphrase
                ? 'Imported ${imported.key.name} · ${imported.fingerprint}. '
                    'No passphrase — set one for protection.'
                : 'Imported ${imported.key.name} '
                    '(${imported.key.keyType.displayName}) '
                    '· ${imported.fingerprint}',
          ),
          action: missingPassphrase
              ? SnackBarAction(
                  label: 'Set now',
                  onPressed: () {
                    // ignore: discarded_futures
                    _showSetPassphraseDialog(imported.key);
                  },
                )
              : null,
          duration: Duration(seconds: missingPassphrase ? 6 : 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('PPK import failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<String?> _promptPassphrase(String title) async {
    final controller = TextEditingController();
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF16213E),
          title: Text(title),
          content: TextField(
            controller: controller,
            obscureText: true,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Passphrase'),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('Continue'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    return saved;
  }

  void _showGenerateKeyDialog() {
    var selectedType = SSHKeyType.ed25519;
    final nameController = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF16213E),
              title: const Text('Generate SSH Key'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Key Name'),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<SSHKeyType>(
                    initialValue: selectedType,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Key Type'),
                    items: SSHKeyType.values.map((type) {
                      return DropdownMenuItem(
                        value: type,
                        child: Text(
                          type.displayName,
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      );
                    }).toList(),
                    onChanged: (value) {
                      setDialogState(() {
                        selectedType = value!;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Generated keys have no passphrase. Set one afterwards from the key list for protection.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    if (nameController.text.isNotEmpty) {
                      _generateKey(selectedType, nameController.text);
                      Navigator.pop(dialogContext);
                    }
                  },
                  child: const Text('Generate'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  bool _hasPassphrase(SSHKey key) {
    return key.passphrase != null && key.passphrase!.isNotEmpty;
  }

  Future<void> _showSetPassphraseDialog(SSHKey key) async {
    final controller = TextEditingController();
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF16213E),
          title: Text('Set passphrase for ${key.name}'),
          content: TextField(
            controller: controller,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Passphrase',
              hintText: 'Minimum 8 characters recommended',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, controller.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (saved == null || saved.isEmpty || !mounted) return;
    final updated = key.copyWith(passphrase: saved);
    setState(() {
      final index = _keys.indexWhere((k) => k.id == key.id);
      if (index >= 0) _keys[index] = updated;
    });
    await _saveKeys();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Passphrase set for ${key.name}')),
    );
  }

  Future<void> _attachCertificate(SSHKey key) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const <String>['pub'],
    );
    if (result.isEmpty) {
      return;
    }
    final file = result.first;
    final path = file.path;
    if (path == null) {
      return;
    }

    late final String contents;
    try {
      contents = await File(path).readAsString();
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not read certificate file: $error')),
      );
      return;
    }

    final line = contents
        .split(RegExp(r'\r?\n'))
        .map((String l) => l.trim())
        .firstWhere((String l) => l.isNotEmpty, orElse: () => '');
    final parsed = tryParseOpenSshCertificateLine(line);
    if (!parsed.isOk || parsed.certificate == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Certificate import failed: ${parsed.error ?? 'invalid file'}',
          ),
        ),
      );
      return;
    }
    final cert = parsed.certificate!;
    if (!cert.isUserCertificate) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Only OpenSSH user certificates can be attached'),
        ),
      );
      return;
    }
    if (cert.isNotYetValid) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Certificate is not yet valid (validAfter in future)'),
        ),
      );
      return;
    }
    if (cert.isExpired) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Certificate has already expired')),
      );
      return;
    }
    final expected = baseKeyAlgorithmForCertificate(cert.algorithm);
    final keyAlgo = switch (key.keyType) {
      SSHKeyType.ed25519 => 'ssh-ed25519',
      SSHKeyType.rsa2048 || SSHKeyType.rsa4096 => 'ssh-rsa',
      SSHKeyType.ecdsa256 => 'ecdsa-sha2-nistp256',
      SSHKeyType.ecdsa384 => 'ecdsa-sha2-nistp384',
      SSHKeyType.ecdsa521 => 'ecdsa-sha2-nistp521',
    };
    if (expected != keyAlgo) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Certificate type (${cert.algorithm}) does not match this '
            '${key.keyType.displayName} key',
          ),
        ),
      );
      return;
    }

    // Re-read the current key so a concurrent passphrase edit is preserved.
    final currentIndex = _keys.indexWhere((k) => k.id == key.id);
    if (currentIndex < 0) {
      return;
    }
    final currentKey = _keys[currentIndex];
    final privateKey = await SecureStorageService.readPrivateKey(currentKey.id) ??
        currentKey.privateKey;
    final passphrase =
        await SecureStorageService.readKeyPassphrase(currentKey.id) ??
            currentKey.passphrase;
    if (!mounted) return;

    try {
      final pairs = (passphrase == null || passphrase.isEmpty)
          ? SSHKeyPair.fromPem(privateKey)
          : SSHKeyPair.fromPem(privateKey, passphrase);
      applyCertificateToIdentities(pairs, cert);
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Certificate does not match this private key: $error',
          ),
        ),
      );
      return;
    }

    final previous = currentKey;
    final updated = currentKey.copyWith(
      certificatePublicKey: cert.toPublicLine(),
    );
    setState(() {
      final index = _keys.indexWhere((k) => k.id == currentKey.id);
      if (index >= 0) {
        _keys[index] = updated;
      }
    });
    try {
      await _saveKeys();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        final index = _keys.indexWhere((k) => k.id == previous.id);
        if (index >= 0) {
          _keys[index] = previous;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save certificate: $error')),
      );
      return;
    }
    if (!mounted) return;
    final expiry = formatCertificateExpiry(cert);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Attached certificate to ${currentKey.name} '
          '(expires $expiry'
          '${cert.principals.isEmpty ? '' : '; ${cert.principals.join(', ')}'})',
        ),
      ),
    );
  }

  Future<void> _removeCertificate(SSHKey key) async {
    final previous = key;
    final updated = key.copyWith(clearCertificate: true);
    setState(() {
      final index = _keys.indexWhere((k) => k.id == key.id);
      if (index >= 0) {
        _keys[index] = updated;
      }
    });
    try {
      await _saveKeys();
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        final index = _keys.indexWhere((k) => k.id == previous.id);
        if (index >= 0) {
          _keys[index] = previous;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to remove certificate: $error')),
      );
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Removed certificate from ${key.name}')),
    );
  }

  Future<void> _showKeyDetails(SSHKey key) async {
    final privateKey =
        await SecureStorageService.readPrivateKey(key.id) ?? key.privateKey;
    if (!mounted) return;
    await WindowSecureFlag.acquire();
    if (!mounted) {
      await WindowSecureFlag.release();
      return;
    }
    final OpenSshCertificate? certificate = key.hasCertificate
        ? tryParseOpenSshCertificateLine(key.certificatePublicKey!).certificate
        : null;
    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          var revealPrivate = false;
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                backgroundColor: const Color(0xFF16213E),
                title: Text(key.name),
                content: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text('Type: ${key.keyType.displayName}'),
                      const SizedBox(height: 8),
                      Text(
                        'Fingerprint: ${sshPublicKeyFingerprint(key.publicKey)}',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Text('Created: ${key.createdAt.toLocal()}'),
                      const SizedBox(height: 8),
                      if (certificate != null) ...<Widget>[
                        Text(
                          'Certificate: ${certificate.algorithm}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Claims below are unverified locally '
                          '(CA signature is not checked until the SSH server '
                          'accepts the certificate).',
                          style: TextStyle(
                            fontSize: 12,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text('Key ID: ${certificate.keyId}'),
                        Text(
                          'Principals: ${certificate.principals.isEmpty ? '(any)' : certificate.principals.join(', ')}',
                        ),
                        Text(
                          'Valid: ${certificate.validitySummary}',
                        ),
                        Text(
                          'Expires: ${formatCertificateExpiry(certificate)}'
                          '${certificate.isExpired ? ' (EXPIRED)' : ''}'
                          '${certificate.isNotYetValid ? ' (NOT YET VALID)' : ''}',
                          style: TextStyle(
                            color: certificate.isExpired ||
                                    certificate.isNotYetValid
                                ? Colors.redAccent
                                : null,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Cert fingerprint: '
                          '${sshPublicKeyFingerprint(certificate.toPublicLine())}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (!_hasPassphrase(key))
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            children: <Widget>[
                              Icon(Icons.warning_amber,
                                  color: Colors.amber, size: 20),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'No passphrase set. Anyone with access to this device can use this key.',
                                  style: TextStyle(
                                      color: Colors.amber, fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 16),
                      const Text('Public Key:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      SelectableText(
                        key.publicKey,
                        style: const TextStyle(
                            fontSize: 10, fontFamily: 'monospace'),
                      ),
                      if (key.hasCertificate) ...<Widget>[
                        const SizedBox(height: 16),
                        const Text(
                          'Certificate public key:',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        SelectableText(
                          key.certificatePublicKey!,
                          style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      const Text('Private Key:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      if (revealPrivate)
                        SelectableText(
                          privateKey,
                          style: const TextStyle(
                              fontSize: 10, fontFamily: 'monospace'),
                        )
                      else
                        TextButton.icon(
                          onPressed: () =>
                              setDialogState(() => revealPrivate = true),
                          icon: const Icon(Icons.visibility),
                          label: const Text('Reveal private key'),
                        ),
                    ],
                  ),
                ),
                actions: <Widget>[
                  if (!_hasPassphrase(key))
                    TextButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        _showSetPassphraseDialog(key);
                      },
                      child: const Text('Set passphrase'),
                    ),
                  if (!key.hasCertificate)
                    TextButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        // ignore: discarded_futures
                        _attachCertificate(key);
                      },
                      child: const Text('Attach cert'),
                    )
                  else
                    TextButton(
                      onPressed: () {
                        Navigator.pop(dialogContext);
                        // ignore: discarded_futures
                        _removeCertificate(key);
                      },
                      child: const Text('Remove cert'),
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('Close'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      await WindowSecureFlag.release();
    }
  }

  void _deleteKey(String id) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF16213E),
          title: const Text('Delete Key'),
          content: const Text('Are you sure you want to delete this key?'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () async {
                setState(() {
                  _keys.removeWhere((k) => k.id == id);
                });
                await SecureStorageService.deletePrivateKey(id);
                await SecureStorageService.deleteKeyPassphrase(id);
                await _saveKeys();
                if (!context.mounted) return;
                Navigator.pop(dialogContext);
              },
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.3,
      maxChildSize: 0.9,
      expand: false,
      builder: (context, scrollController) {
        return Material(
          color: const Color(0xFF1A1A2E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          child: Column(
            children: <Widget>[
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.grey[600],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    const Text(
                      'SSH Keys',
                      style:
                          TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          tooltip: 'Import PuTTY .ppk',
                          icon: const Icon(Icons.upload_file, color: Colors.cyan),
                          onPressed: _isLoading ? null : _importPpk,
                        ),
                        IconButton(
                          tooltip: 'Generate key',
                          icon: _isLoading
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.add, color: Colors.green),
                          onPressed:
                              _isLoading ? null : _showGenerateKeyDialog,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _keys.isEmpty
                    ? const Center(child: Text('No keys generated yet'))
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: _keys.length,
                        itemBuilder: (context, index) {
                          final key = _keys[index];
                          final hasPassphrase = _hasPassphrase(key);
                          final OpenSshCertificate? certificate =
                              key.hasCertificate
                                  ? tryParseOpenSshCertificateLine(
                                      key.certificatePublicKey!,
                                    ).certificate
                                  : null;
                          final String subtitle;
                          if (certificate != null) {
                            final status = certificate.isExpired
                                ? ' · EXPIRED'
                                : certificate.isNotYetValid
                                    ? ' · NOT YET VALID'
                                    : ' · unverified';
                            subtitle =
                                '${key.keyType.displayName} · cert · '
                                'exp ${formatCertificateExpiry(certificate)}'
                                '$status';
                          } else if (hasPassphrase) {
                            subtitle =
                                '${key.keyType.displayName} · '
                                '${sshPublicKeyFingerprint(key.publicKey)}';
                          } else {
                            subtitle =
                                '${key.keyType.displayName} • No passphrase';
                          }
                          return ListTile(
                            leading: Icon(
                              key.hasCertificate
                                  ? Icons.verified_user
                                  : Icons.key,
                              color: key.hasCertificate
                                  ? Colors.lightGreenAccent
                                  : Colors.amber,
                            ),
                            title: Row(
                              children: <Widget>[
                                Expanded(child: Text(key.name)),
                                if (!hasPassphrase)
                                  const Tooltip(
                                    message:
                                        'No passphrase — anyone with device access can use this key',
                                    child: Icon(Icons.warning_amber,
                                        color: Colors.amber, size: 18),
                                  ),
                              ],
                            ),
                            subtitle: Text(subtitle),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                IconButton(
                                  icon: Icon(
                                    key.hasCertificate
                                        ? Icons.badge
                                        : Icons.badge_outlined,
                                    size: 20,
                                    color: key.hasCertificate
                                        ? Colors.lightGreenAccent
                                        : Colors.cyan,
                                  ),
                                  tooltip: key.hasCertificate
                                      ? 'Remove certificate'
                                      : 'Attach *-cert.pub',
                                  onPressed: () {
                                    if (key.hasCertificate) {
                                      // ignore: discarded_futures
                                      _removeCertificate(key);
                                    } else {
                                      // ignore: discarded_futures
                                      _attachCertificate(key);
                                    }
                                  },
                                ),
                                if (!hasPassphrase)
                                  IconButton(
                                    icon: const Icon(Icons.lock_open,
                                        size: 20, color: Colors.amber),
                                    tooltip: 'Set passphrase',
                                    onPressed: () =>
                                        _showSetPassphraseDialog(key),
                                  ),
                                IconButton(
                                  icon: const Icon(Icons.visibility, size: 20),
                                  onPressed: () => _showKeyDetails(key),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete,
                                      size: 20, color: Colors.red),
                                  onPressed: () => _deleteKey(key.id),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
