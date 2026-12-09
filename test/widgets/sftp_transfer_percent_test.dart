import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/widgets/sftp/sftp_transfer_banner.dart';

void main() {
  group('transferPercent', () {
    test('returns null when total is unknown', () {
      expect(
        transferPercent(transferredBytes: 10, totalBytes: null),
        isNull,
      );
    });

    test('returns 100 when total is zero', () {
      expect(
        transferPercent(transferredBytes: 0, totalBytes: 0),
        100,
      );
    });

    test('floors percent and clamps to 0..100', () {
      expect(
        transferPercent(transferredBytes: 1, totalBytes: 3),
        33,
      );
      expect(
        transferPercent(transferredBytes: 3, totalBytes: 3),
        100,
      );
      expect(
        transferPercent(transferredBytes: 5, totalBytes: 3),
        100,
      );
      expect(
        transferPercent(transferredBytes: -1, totalBytes: 10),
        0,
      );
    });
  });
}
