import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssh_app/models/remote_fs_entry.dart';
import 'package:ssh_app/widgets/sftp/sftp_entry_list.dart';

void main() {
  Future<void> pumpList(
    WidgetTester tester, {
    required List<RemoteFsEntry> entries,
  }) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
    });
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SftpEntryList(
            entries: entries,
            currentPath: 'C:/docs',
            loading: false,
            onOpenEntry: (_) async {},
            onCreateArchiveEntry: (_) async {},
            onExtractEntry: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('archive file actions offer create and extract',
      (WidgetTester tester) async {
    await pumpList(
      tester,
      entries: const <RemoteFsEntry>[
        RemoteFsEntry(name: 'bundle.zip', isDirectory: false, size: 42),
      ],
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    expect(find.text('Create archive…'), findsOneWidget);
    expect(find.text('Extract…'), findsOneWidget);
  });

  testWidgets('plain file actions offer create but not extract',
      (WidgetTester tester) async {
    await pumpList(
      tester,
      entries: const <RemoteFsEntry>[
        RemoteFsEntry(name: 'notes.txt', isDirectory: false, size: 42),
      ],
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    expect(find.text('Create archive…'), findsOneWidget);
    expect(find.text('Extract…'), findsNothing);
  });

  testWidgets('folder actions offer create archive',
      (WidgetTester tester) async {
    await pumpList(
      tester,
      entries: const <RemoteFsEntry>[
        RemoteFsEntry(name: 'proj', isDirectory: true),
      ],
    );

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();

    expect(find.text('Create archive…'), findsOneWidget);
    expect(find.text('Extract…'), findsNothing);
  });
}
