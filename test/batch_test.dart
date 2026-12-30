import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps4_drop/batch.dart';
import 'package:ps4_drop/ftp.dart';

class TestConsole extends Console {
  TestConsole() : super('127.0.0.1');
  final calls = <String>[];
  bool fail = true;
  @override
  Future<void> transfer(
    String name,
    File? file,
    void Function(int, int) tick,
  ) async {
    calls.add(name);
    if (fail && name == 'b.txt') throw const SocketException('offline');
    tick(3, 3);
  }
}

void main() {
  test('speed and ETA for large files', () {
    expect(
      rateLabel(10485760, 104857600, const Duration(seconds: 2)),
      '5.0 MiB/s · 0m 18s left',
    );
    expect(
      rateLabel(1 << 30, 10 << 30, const Duration(seconds: 600)),
      contains('1h 30m'),
    );
    expect(rateLabel(0, 0, Duration.zero), contains('Calculating'));
  });
  late Batch batch;
  late TestConsole console;
  late File f;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() => dir.delete(recursive: true));
    f = await File('${dir.path}/file').writeAsString('abc');
    console = TestConsole();
    batch = Batch(console.host, [
      for (final name in ['a.PKG', 'b.txt', 'c.txt']) Upload(name, f, 3),
    ]);
  });
  void tick(Upload job, int i, int sent, Duration elapsed) {}
  test('stop on network failure and retry only unfinished files', () async {
    await batch.send(console, tick);
    expect(batch.jobs.map((j) => j.phase), [
      Phase.verified,
      Phase.failed,
      Phase.waiting,
    ]);
    expect(batch.jobs.first.folder, pkg);
    expect(batch.jobs.last.folder, other);
    console.fail = false;
    await batch.send(console, tick);
    expect(console.calls, ['a.PKG', 'b.txt', 'b.txt', 'c.txt']);
    expect(batch.complete, true);
  });
  test('stop after current and reject wrong console', () async {
    await batch.send(console, (j, i, n, t) {
      batch.stop = true;
    });
    expect(batch.verified, 1);
    await expectLater(
      batch.send(Console('192.168.1.20'), tick),
      throwsStateError,
    );
    console.fail = false;
    await batch.send(console, tick);
    expect(console.calls, ['a.PKG', 'b.txt', 'c.txt']);
  });
  test('reject modified files before transfer', () async {
    await f.writeAsString('changed');
    await batch.send(console, tick);
    expect(console.calls, isEmpty);
    expect(batch.jobs.last.failure, contains('changed'));
  });
}
