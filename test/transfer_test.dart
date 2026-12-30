import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps4_drop/ftp.dart';
import 'package:ps4_drop/batch.dart';

void main() {
  test('multi-chunk upload, duplicate, move and reconnect', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final files = <String, int>{'/data/Pkg/game.pkg': 62};
    final dir = await Directory.systemTemp.createTemp();
    addTearDown(() async {
      await server.close();
      await dir.delete(recursive: true);
    });
    server.listen((client) async {
      String path = '', from = '';
      late Future<Socket> channel;
      void reply(String r) => client.write('$r\r\n');
      reply('220 GoldHEN');
      await for (final line
          in utf8.decoder.bind(client).transform(const LineSplitter())) {
        final arg = line.substring(line.indexOf(' ') + 1);
        switch (line.split(' ').first) {
          case 'USER':
            reply('331 login');
          case 'PASS':
            reply('230 OK');
          case 'TYPE':
            reply('200 OK');
          case 'CWD':
            path = arg;
            reply('250 OK');
          case 'PASV':
            final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
            channel = s.first.whenComplete(s.close);
            reply('227 passive (127,0,0,1,${s.port ~/ 256},${s.port % 256})');
          case 'LIST':
            reply('150 list');
            final data = await channel;
            void entry(String n, int size) =>
                data.write('-rw 1 0 0 $size Jan 1 2026 $n\r\n');
            if (path == '/data') {
              for (final n in ['pkg', 'Pkg', 'PS4Drop']) {
                entry(n, 0);
              }
            }
            files.forEach((file, size) {
              if (file.startsWith('$path/')) entry(file.split('/').last, size);
            });
            await data.close();
            reply('226 done');
          case 'STOR':
            reply('150 ready');
            final data = await channel;
            files['$path/$arg'] = await data.fold<int>(
              0,
              (a, b) => a + b.length,
            );
            await data.close();
            reply('226 done');
          case 'RNFR':
            from = arg;
            reply('350 OK');
          case 'RNTO':
            files[arg] = files.remove(from)!;
            reply('250 OK');
          default:
            reply('500 unexpected');
        }
      }
      client.destroy();
    });
    final c = Console('127.0.0.1', port: server.port);
    final file = File('${dir.path}/demo.txt');
    await file.writeAsBytes(List.filled(2100000, 65));
    void progress(int a, int b) {}
    await c.transfer('demo.txt', file, progress);
    expect(files['/data/PS4Drop/demo.txt'], 2100000);
    await expectLater(
      c.transfer('demo.txt', file, progress),
      throwsA(contains('already exists')),
    );
    final batch = Batch(c.host, [
      for (final name in ['first.pkg', 'demo.txt', 'third.txt'])
        Upload(name, file, 2100000),
    ]);
    await batch.send(c, (_, i, s, t) {});
    expect(batch.verified, 2);
    expect(batch.jobs[1].failure, contains('already exists'));
    expect(files['/data/pkg/first.pkg'], 2100000);
    expect(files['/data/PS4Drop/third.txt'], 2100000);
    expect(files.keys.where((k) => k.endsWith('.part')), isEmpty);
    await c.transfer('game.pkg', null, progress);
    expect(files['/data/pkg/game.pkg'], 62);
    expect(files.containsKey('/data/Pkg/game.pkg'), false);
  });
}
