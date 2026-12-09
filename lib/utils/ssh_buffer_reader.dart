import 'dart:convert';
import 'dart:typed_data';

/// Minimal SSH wire-format reader for OpenSSH certificate blobs.
class SshBufferReader {
  SshBufferReader(this._data);

  final Uint8List _data;
  int _offset = 0;

  int get remaining => _data.length - _offset;

  void _ensure(int count) {
    if (count < 0 || _offset + count > _data.length) {
      throw const FormatException('SSH buffer truncated');
    }
  }

  Uint8List readBytes(int length) {
    _ensure(length);
    final slice = Uint8List.sublistView(_data, _offset, _offset + length);
    _offset += length;
    return slice;
  }

  int readUint32() {
    _ensure(4);
    final value = (_data[_offset] << 24) |
        (_data[_offset + 1] << 16) |
        (_data[_offset + 2] << 8) |
        _data[_offset + 3];
    _offset += 4;
    return value;
  }

  /// Reads a uint64 as a Dart [int].
  ///
  /// Values with the high bit set (including OpenSSH "forever"
  /// `0xffffffffffffffff`) are returned as a negative [int] via two's
  /// complement wrapping on the native 64-bit representation. Callers that
  /// need an unsigned forever sentinel should treat `value < 0` as unbounded.
  int readUint64() {
    _ensure(8);
    var value = 0;
    for (var i = 0; i < 8; i++) {
      value = (value << 8) | _data[_offset + i];
    }
    _offset += 8;
    return value;
  }

  Uint8List readString() {
    final length = readUint32();
    return readBytes(length);
  }

  String readUtf8() => utf8.decode(readString());

  /// Skips an SSH mpint (RSA public exponent / modulus).
  void skipMpint() {
    readString();
  }
}

/// Minimal SSH wire-format writer for reconstructing subject public keys.
class SshBufferWriter {
  final BytesBuilder _builder = BytesBuilder(copy: false);

  void writeUint32(int value) {
    _builder.add(<int>[
      (value >> 24) & 0xff,
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ]);
  }

  void writeBytes(List<int> data) {
    _builder.add(data);
  }

  void writeString(List<int> data) {
    writeUint32(data.length);
    writeBytes(data);
  }

  void writeUtf8(String value) {
    writeString(utf8.encode(value));
  }

  Uint8List takeBytes() => _builder.takeBytes();
}
