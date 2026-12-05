class RemoteFsEntry {
  const RemoteFsEntry({
    required this.name,
    required this.isDirectory,
    this.size,
    this.modifyTime,
    this.isSymbolicLink = false,
    this.linkTarget,
    this.userID,
    this.groupID,
  });

  final String name;
  final bool isDirectory;
  final int? size;

  /// Seconds since epoch (SFTP mtime), if provided by server.
  final int? modifyTime;

  /// True when the remote entry is a symbolic link.
  final bool isSymbolicLink;

  /// Target path from `readlink`, when available.
  final String? linkTarget;

  /// Numeric owner uid when the server reported it.
  final int? userID;

  /// Numeric owner gid when the server reported it.
  final int? groupID;

  bool get isParentLink => name == '..';

  bool get isHidden => name.startsWith('.') && name != '.' && name != '..';

  RemoteFsEntry copyWith({
    String? name,
    bool? isDirectory,
    int? size,
    int? modifyTime,
    bool? isSymbolicLink,
    String? linkTarget,
    int? userID,
    int? groupID,
  }) {
    return RemoteFsEntry(
      name: name ?? this.name,
      isDirectory: isDirectory ?? this.isDirectory,
      size: size ?? this.size,
      modifyTime: modifyTime ?? this.modifyTime,
      isSymbolicLink: isSymbolicLink ?? this.isSymbolicLink,
      linkTarget: linkTarget ?? this.linkTarget,
      userID: userID ?? this.userID,
      groupID: groupID ?? this.groupID,
    );
  }
}
