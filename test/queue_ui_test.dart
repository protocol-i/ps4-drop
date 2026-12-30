import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ps4_drop/main.dart';
import 'package:ps4_drop/ftp.dart';
import 'package:ps4_drop/batch.dart';

class LocalConsole extends Console {
  LocalConsole(super.host);
  @override
  Future<List<Entry>> inventory() async => [
    (name: 'Demo.pkg', size: 200, folder: pkg),
    (name: 'guide.txt', size: 100, folder: other),
  ];
  @override
  Future<void> transfer(
    String name,
    File? f,
    void Function(int, int) tick,
  ) async {
    tick(3, 3);
  }
}

class Sample extends Fake implements File {
  @override
  Future<int> length() async => 3;
}

void main() {
  testWidgets('phone connects, filters and confirms two uploads', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 850);
    await tester.pumpWidget(
      MaterialApp(
        home: Drop(
          consoleFactory: LocalConsole.new,
          pickUploads: () async => [
            Upload('a.pkg', Sample(), 3),
            Upload('b.txt', Sample(), 3),
          ],
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '192.168.1.10');
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(find.text('guide.txt'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'DEMO');
    await tester.pumpAndSettle();
    expect(find.text('Demo.pkg'), findsOneWidget);
    expect(find.text('guide.txt'), findsNothing);
    await tester.tap(find.text('Upload files'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('a.pkg'), findsOneWidget);
    expect(find.text('b.txt'), findsOneWidget);
    await tester.tap(find.text('Upload'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 of 2 verified'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
