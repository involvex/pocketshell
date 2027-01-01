// lib/widgets/sftp_browser.dart
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:ssh_app/models/remote_fs_entry.dart';
import 'package:ssh_app/providers/sftp_controller.dart';
import 'package:ssh_app/providers/ssh_provider.dart';
import 'package:ssh_app/services/saf_file_service.dart';
import 'package:ssh_app/services/sftp_archive_service.dart';
import 'package:ssh_app/services/sftp_helper.dart';
import 'package:ssh_app/services/share_intent_service.dart';
import 'package:ssh_app/utils/remote_fs_sort.dart';
import 'package:ssh_app/widgets/sftp/sftp_browser_header.dart';
import 'package:ssh_app/widgets/sftp/sftp_entry_list.dart';
import 'package:ssh_app/widgets/sftp/sftp_image_preview.dart';
import 'package:ssh_app/widgets/sftp/sftp_permissions_sheet.dart';
import 'package:ssh_app/widgets/sftp/sftp_text_preview.dart';
import 'package:ssh_app/widgets/sftp/sftp_transfer_banner.dart';

class SftpBrowser extends StatefulWidget {
  final String sessionId;

  /// Cached share files to enqueue after the remote listing loads.
  final List<SharedFile>? pendingUploads;

  const SftpBrowser({
    required this.sessionId,
    this.pendingUploads,
    super.key,
  });

  @override
  State<SftpBrowser> createState() => _SftpBrowserState();
}

class _SftpBrowserState extends State<SftpBrowser> {
  SftpController? _controller;
  String? _sessionError;

  @override
  void initState() {
    super.initState();
    final SSHProvider provider =
        Provider.of<SSHProvider>(context, listen: false);
    final matches =
        provider.sessions.where((session) => session.id == widget.sessionId);
    final session = matches.isEmpty ? null : matches.first;
    final client = session?.client;

    if (client == null) {
      _sessionError = 'Connect to the SSH session before opening SFTP.';
      return;
    }

    _controller = SftpController(client: client)..browserVisible = true;
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    await controller.init();
    final List<SharedFile>? pending = widget.pendingUploads;
    if (pending == null || pending.isEmpty || !mounted) {
      return;
    }
    final int completed = await controller.uploadNamedFiles(
      <({File file, String? remoteName})>[
        for (final SharedFile shared in pending)
          (file: File(shared.path), remoteName: shared.name),
      ],
    );
    if (!mounted) {
      return;
    }
    _showOperationSnackBar(
      controller: controller,
      success: completed > 0 && controller.error == null,
      successMessage:
          completed == 1 ? 'Uploaded' : 'Uploaded $completed file(s)',
    );
    _maybeShowVerifyMessage(controller);
  }

  Future<void> _showCopiedSnackbar() async {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Path copied')),
    );
  }

  void _showOperationSnackBar({
    required SftpController controller,
    required bool success,
    required String successMessage,
  }) {
    if (!mounted) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (success) {
      messenger.showSnackBar(SnackBar(content: Text(successMessage)));
      return;
    }
    final String? error = controller.error;
    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
    }
  }

  /// Picks a download destination. On Android this is usually a SAF
  /// `content://` tree URI (handled by the SAF gateway); on desktop it is a
  /// plain `file://` directory.
  Future<LocalDownloadTarget?> _pickDownloadTarget() async {
    final Uri? uri = await FilePicker.pickDirectory();
    if (uri == null) {
      return null;
    }
    final target = LocalDownloadTarget.classify(uri);
    if (target.kind == LocalTargetKind.unsupported) {
      if (!mounted) {
        return null;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(target.unsupportedMessage)),
      );
      return null;
    }
    return target;
  }

  /// Picks a local *source* directory for folder upload. SAF trees cannot
  /// be listed/read as `dart:io` directories, so this stays file-only.
  Future<Directory?> _pickLocalDirectory() async {
    final Uri? uri = await FilePicker.pickDirectory();
    if (uri == null) {
      return null;
    }
    if (uri.scheme == 'file') {
      return Directory(uri.toFilePath());
    }
    if (!mounted) {
      return null;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          uri.scheme == 'content'
              ? 'Folder upload needs a folder from local disk on this '
                  'device. Android SAF folders can be used for downloads.'
              : 'This folder location cannot be used for folder upload. '
                  'Pick a folder from local disk on this device.',
        ),
      ),
    );
    return null;
  }

  Future<void> _createDirectory(String name) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    await controller.mkdir(name);
  }

  Future<void> _upload() async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }

    // pickFiles defaults to multi-select in file_picker 12+.
    final result = await FilePicker.pickFiles();
    if (result.isEmpty) {
      return;
    }

    final files =
        result.where((f) => f.path != null).map((f) => File(f.path!)).toList();
    if (files.isEmpty) {
      return;
    }

    final int completed = await controller.uploadMany(files);
    _showOperationSnackBar(
      controller: controller,
      success: completed > 0 && controller.error == null,
      successMessage:
          completed == 1 ? 'Uploaded' : 'Uploaded $completed file(s)',
    );
    _maybeShowVerifyMessage(controller);
  }

  Future<void> _uploadDirectory() async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }

    final Directory? pickedDirectory = await _pickLocalDirectory();
    if (pickedDirectory == null) {
      return;
    }

    final int completed = await controller.uploadDirectory(pickedDirectory);
    _showOperationSnackBar(
      controller: controller,
      success: completed > 0 && controller.error == null,
      successMessage: completed == 1
          ? 'Uploaded folder (1 file)'
          : 'Uploaded folder ($completed files)',
    );
  }

  Future<void> _downloadSelected() async {
    final SftpController? controller = _controller;
    if (controller == null || controller.selectedNames.isEmpty) {
      return;
    }
    final LocalDownloadTarget? target = await _pickDownloadTarget();
    if (target == null) {
      return;
    }
    final int completed = target.isSafTree
        ? await controller.downloadSelectedToSaf(target.treeUri)
        : await controller.downloadSelected(target.directory);
    _showOperationSnackBar(
      controller: controller,
      success: completed > 0 && controller.error == null,
      successMessage: 'Downloaded $completed item(s)',
    );
  }

  Future<String?> _promptDestinationDir(String title) async {
    final textController = TextEditingController(
      text: _controller?.currentPath ?? '/',
    );
    final result = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(title),
          content: TextField(
            controller: textController,
            decoration: const InputDecoration(
              labelText: 'Destination directory',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(context, textController.text.trim()),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
    textController.dispose();
    return result;
  }

  Future<void> _copyEntry(RemoteFsEntry entry) async {
    final c = _controller;
    if (c == null) return;
    final dest = await _promptDestinationDir('Copy to directory');
    if (dest == null || dest.isEmpty) return;
    final ok = await c.copyEntry(entry, dest);
    _showOperationSnackBar(
      controller: c,
      success: ok,
      successMessage: 'Copied',
    );
  }

  Future<void> _moveEntry(RemoteFsEntry entry) async {
    final c = _controller;
    if (c == null) return;
    final dest = await _promptDestinationDir('Move to directory');
    if (dest == null || dest.isEmpty) return;
    final ok = await c.moveEntry(entry, dest);
    _showOperationSnackBar(
      controller: c,
      success: ok,
      successMessage: 'Moved',
    );
  }

  Future<void> _download(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }

    final LocalDownloadTarget? target = await _pickDownloadTarget();
    if (target == null) {
      return;
    }
    if (target.isSafTree) {
      final bool safExists =
          await controller.safFileExists(target.treeUri, entry.name);
      if (safExists &&
          !await _confirmOverwrite(
            title: entry.isDirectory
                ? 'Overwrite local folder?'
                : 'Overwrite local file?',
            message: entry.isDirectory
                ? 'A folder named "${entry.name}" already exists in this '
                    'location. Existing files with the same names may be '
                    'replaced. Continue?'
                : 'A file named "${entry.name}" already exists in this folder. '
                    'Do you want to replace it?',
          )) {
        return;
      }
      final bool safSuccess =
          await controller.downloadToSaf(entry, target.treeUri);
      _showOperationSnackBar(
        controller: controller,
        success: safSuccess,
        successMessage: 'Downloaded',
      );
      return;
    }
    final Directory localDirectory = target.directory;
    final String localPath = controller.localDownloadPath(
      localDirectory,
      entry.name,
    );
    final bool localExists = entry.isDirectory
        ? await Directory(localPath).exists()
        : await File(localPath).exists();
    if (localExists &&
        !await _confirmOverwrite(
          title: entry.isDirectory
              ? 'Overwrite local folder?'
              : 'Overwrite local file?',
          message: entry.isDirectory
              ? 'A folder named "${entry.name}" already exists in this '
                  'location. Existing files with the same names may be '
                  'replaced. Continue?'
              : 'A file named "${entry.name}" already exists in this folder. '
                  'Do you want to replace it?',
        )) {
      return;
    }

    final bool success = await controller.download(entry, localDirectory);
    _showOperationSnackBar(
      controller: controller,
      success: success,
      successMessage: 'Downloaded',
    );
    _maybeShowVerifyMessage(controller);
  }

  void _maybeShowVerifyMessage(SftpController controller) {
    final String? message = controller.transferVerifyMessage;
    if (!mounted || message == null) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _editPermissions(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    final int? mode = await controller.statEntryMode(entry);
    if (!mounted) {
      return;
    }
    await showSftpPermissionsSheet(
      context: context,
      entry: entry,
      initialMode: mode,
      onApply: (SftpPermissionsApply apply) {
        return controller.setPermissions(
          entry,
          apply.mode,
          recursive: apply.recursive,
          userID: apply.userID,
          groupID: apply.groupID,
        );
      },
    );
    _showOperationSnackBar(
      controller: controller,
      success: controller.error == null,
      successMessage: 'Permissions updated',
    );
  }

  Future<({String name, SftpArchiveFormat format})?> _promptArchiveOptions({
    required String initialName,
    required SftpArchiveFormat initialFormat,
  }) async {
    final TextEditingController nameController =
        TextEditingController(text: initialName);
    SftpArchiveFormat format = initialFormat;
    final result = await showDialog<({String name, SftpArchiveFormat format})>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) {
            return AlertDialog(
              title: const Text('Create archive'),
              content: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    TextField(
                      controller: nameController,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Archive name',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    RadioGroup<SftpArchiveFormat>(
                      groupValue: format,
                      onChanged: (SftpArchiveFormat? value) {
                        if (value == null) {
                          return;
                        }
                        setState(() {
                          format = value;
                          final String stripped =
                              SftpArchiveService.stripArchiveExtension(
                            nameController.text.trim(),
                          );
                          nameController.text = stripped.isEmpty
                              ? 'archive${value.extension}'
                              : '$stripped${value.extension}';
                          nameController.selection = TextSelection.collapsed(
                            offset: nameController.text.length,
                          );
                        });
                      },
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (final SftpArchiveFormat option
                              in SftpArchiveFormat.values)
                            RadioListTile<SftpArchiveFormat>(
                              title: Text(option.label),
                              value: option,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop(
                      (name: nameController.text.trim(), format: format),
                    );
                  },
                  child: const Text('Create'),
                ),
              ],
            );
          },
        );
      },
    );
    nameController.dispose();
    if (result == null || result.name.isEmpty) {
      return null;
    }
    return result;
  }

  Future<void> _createArchiveForEntry(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    final options = await _promptArchiveOptions(
      initialName: SftpArchiveService.suggestedArchiveName(
        entry.name,
        SftpArchiveFormat.zip,
      ),
      initialFormat: SftpArchiveFormat.zip,
    );
    if (options == null || !mounted) {
      return;
    }
    final String? created = await controller.createArchiveForEntries(
      <RemoteFsEntry>[entry],
      options.format,
      archiveName: options.name,
    );
    if (!mounted) {
      return;
    }
    _showOperationSnackBar(
      controller: controller,
      success: created != null,
      successMessage: 'Archive created: $created',
    );
  }

  Future<void> _archiveSelected(SftpArchiveFormat format) async {
    final SftpController? controller = _controller;
    if (controller == null || controller.selectedEntries.isEmpty) {
      return;
    }
    final List<RemoteFsEntry> entries = controller.selectedEntries;
    final String initialName = entries.length == 1
        ? SftpArchiveService.suggestedArchiveName(entries.first.name, format)
        : 'archive${format.extension}';
    final options = await _promptArchiveOptions(
      initialName: initialName,
      initialFormat: format,
    );
    if (options == null || !mounted) {
      return;
    }
    final String? created = await controller.createArchiveForEntries(
      entries,
      options.format,
      archiveName: options.name,
    );
    if (!mounted) {
      return;
    }
    if (created != null) {
      controller.clearSelection();
    }
    _showOperationSnackBar(
      controller: controller,
      success: created != null,
      successMessage: 'Archive created: $created',
    );
  }

  Future<void> _extractEntry(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    final String destination = SftpArchiveService.extractFolderName(entry.name);
    if (!await _confirmOverwrite(
      title: 'Extract archive?',
      message: 'Extract "${entry.name}" into folder "$destination" '
          'in the current directory? Existing files with the same '
          'names may be replaced.',
      confirmLabel: 'Extract',
    )) {
      return;
    }
    if (!mounted) {
      return;
    }
    final bool ok = await controller.extractArchiveEntry(entry);
    _showOperationSnackBar(
      controller: controller,
      success: ok,
      successMessage: 'Extracted to $destination',
    );
  }

  Future<bool> _confirmOverwrite({
    required String title,
    required String message,
    String confirmLabel = 'Overwrite',
  }) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<void> _editEntry(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    if (!isSftpTextPreviewExtension(entry.name)) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This file cannot be edited here.')),
      );
      return;
    }
    await showSftpTextPreviewDialog(
      context: context,
      fileName: entry.name,
      onLoad: () => controller.readRemoteBytes(
        entry,
        maxBytes: kSftpPreviewMaxBytes,
      ),
      onSave: (Uint8List data) => controller.writeRemoteBytes(entry, data),
    );
  }

  Future<void> _previewEntry(RemoteFsEntry entry) async {
    final SftpController? controller = _controller;
    if (controller == null) {
      return;
    }
    if (!isSftpImagePreviewExtension(entry.name)) {
      if (!mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This file cannot be previewed here.')),
      );
      return;
    }
    await showSftpImagePreviewDialog(
      context: context,
      fileName: entry.name,
      onLoad: () => controller.readRemoteBytes(
        entry,
        maxBytes: kSftpPreviewMaxBytes,
      ),
    );
  }

  @override
  void dispose() {
    _controller?.browserVisible = false;
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SftpController? controller = _controller;

    if (controller == null) {
      return Material(
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.7,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _sessionError ?? 'SFTP is unavailable for this session.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      child: AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, Widget? child) {
          return Column(
            children: <Widget>[
              SftpBrowserHeader(
                currentPath: controller.currentPath,
                drives: controller.drives,
                filterTerm: controller.filterTerm,
                sortField: controller.sortField,
                sortAscending: controller.sortAscending,
                onCopyPath: _showCopiedSnackbar,
                onDriveSelected: (String drive) =>
                    controller.navigateTo('$drive:/'),
                onFilterChanged: controller.setFilter,
                onSortChanged: (
                  RemoteFsSortField field,
                  bool ascending,
                ) =>
                    controller.setSort(field, ascending: ascending),
                onRefresh: controller.refresh,
                onCreateDirectory: _createDirectory,
                onUpload: _upload,
                onUploadDirectory: _uploadDirectory,
                verifyTransfers: controller.verifyTransfers,
                onVerifyTransfersChanged: (bool value) {
                  controller.verifyTransfers = value;
                },
                showHiddenFiles: controller.showHiddenFiles,
                onShowHiddenFilesChanged: controller.setShowHiddenFiles,
              ),
              if (controller.selectionMode)
                Material(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Text('${controller.selectedNames.length} selected'),
                        const Spacer(),
                        PopupMenuButton<SftpArchiveFormat>(
                          tooltip: 'Create archive from selection',
                          icon: const Icon(Icons.archive_outlined),
                          onSelected: _archiveSelected,
                          itemBuilder: (BuildContext context) {
                            return <PopupMenuEntry<SftpArchiveFormat>>[
                              for (final SftpArchiveFormat format
                                  in SftpArchiveFormat.values)
                                PopupMenuItem<SftpArchiveFormat>(
                                  value: format,
                                  child: Text(
                                    'Archive as ${format.label.toLowerCase()}',
                                  ),
                                ),
                            ];
                          },
                        ),
                        TextButton(
                          onPressed: _downloadSelected,
                          child: const Text('Download'),
                        ),
                        TextButton(
                          onPressed: controller.clearSelection,
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (controller.transferLabel != null)
                SftpTransferBanner(
                  label: controller.transferLabel!,
                  transferredBytes: controller.transferBytes,
                  totalBytes: controller.transferTotal,
                  queuedCount: controller.queuedCount,
                  onCancel: controller.cancelTransfer,
                  onClearQueue: controller.clearQueue,
                ),
              Expanded(
                child: SftpEntryList(
                  entries: controller.visibleEntries,
                  currentPath: controller.currentPath,
                  loading: controller.loading,
                  error: controller.error,
                  selectionMode: controller.selectionMode,
                  selectedNames: controller.selectedNames,
                  onToggleSelected: controller.toggleSelected,
                  onOpenEntry: controller.openEntry,
                  onDownloadEntry: _download,
                  onEditEntry: _editEntry,
                  onPreviewEntry: _previewEntry,
                  onRenameEntry: controller.rename,
                  onDeleteEntry: controller.deleteEntry,
                  onCopyEntry: _copyEntry,
                  onMoveEntry: _moveEntry,
                  onPermissionsEntry: _editPermissions,
                  onCreateArchiveEntry: _createArchiveForEntry,
                  onExtractEntry: _extractEntry,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
