import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

const wait = Duration(seconds: 35);
const pkg = '/data/pkg', old = '/data/Pkg', other = '/data/PS4Drop';
String destination(String name) =>
    name.toLowerCase().endsWith('.pkg') ? pkg : other;
typedef Entry = ({String name, int size, String folder});
Future<String> discover() async {
  final s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    s.broadcastEnabled = true;
    s.send(
      utf8.encode(
        'SRCH * HTTP/1.1\ndevice-discovery-protocol-version:00020020\n',
      ),
      InternetAddress('255.255.255.255'),
      987,
    );
    return await s
        .where((e) => e == RawSocketEvent.read)
        .map((_) => s.receive())
        .where(
          (d) =>
              d != null &&
              utf8
                  .decode(d.data, allowMalformed: true)
                  .contains('host-type:PS4'),
        )
        .map((d) => d!.address.address)
        .first
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () => throw 'No response. Enter the console IP manually.',
        );
  } finally {
    s.close();
  }
}

bool local(String host) {
  final a = InternetAddress.tryParse(host)?.rawAddress;
  return a != null &&
      a.length == 4 &&
      (a[0] == 10 ||
          a[0] == 192 && a[1] == 168 ||
          a[0] == 172 && a[1] >= 16 && a[1] <= 31);
}

Map<String, int> parseList(String raw) {
  final result = <String, int>{};
  for (final line in const LineSplitter().convert(raw)) {
    if (line.isEmpty) continue;
    final m = RegExp(r'^(?:\S+\s+){4}(\d+)\s+(?:\S+\s+){3}(.+)$')
        .firstMatch(line);
    if (m == null) throw 'Unexpected directory listing. Stopped.';
    if (!['.', '..'].contains(m[2])) result[m[2]!] = int.parse(m[1]!);
  }
  return result;
}

class Console {
  final String host;
  final int port;
  Console(this.host, {this.port = 2121});
  late Socket control;
  late StreamIterator<String> lines;
  Future<T> session<T>(Future<T> Function() task) async {
    if (!local(host) && host != "127.0.0.1") {
      throw 'Enter a private IPv4 address.';
    }
    control = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 6),
    );
    lines = StreamIterator(
      control
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter()),
    );
    try {
      if (!(await cmd('', [220])).contains('GoldHEN')) {
        throw 'Expected GoldHEN FTP.';
      }
      if ((await cmd('USER anonymous', [230, 331])).startsWith('331')) {
        await cmd('PASS anonymous@', [230]);
      }
      await cmd('TYPE I', [200]);
      return await task();
    } finally {
      try {
        await lines.cancel();
      } finally {
        control.destroy();
      }
    }
  }

  Future<String> cmd(String request, List<int> expected) async {
    if (request.contains(RegExp(r'[\r\n]'))) throw 'Invalid name';
    if (request.isNotEmpty) control.write('$request\r\n');
    if (!await lines.moveNext().timeout(wait)) {
      throw 'Disconnected. Refresh before retrying.';
    }
    final r = lines.current;
    if (!expected.contains(int.tryParse(r.split(' ').first))) throw r;
    return r;
  }

  Future<T> data<T>(String command, Future<T> Function(Socket) action) async {
    final r = await cmd('PASV', [227]);
    final p = RegExp(r'(\d+),(\d+)\)').firstMatch(r)!;
    final socket = await Socket.connect(
      host,
      int.parse(p[1]!) * 256 + int.parse(p[2]!),
      timeout: wait,
    );
    try {
      await cmd(command, [125, 150]);
      final value = await action(socket);
      await cmd('', [226, 250]);
      return value;
    } finally {
      socket.destroy();
    }
  }

  Future<Map<String, int>> list(String path) async {
    await cmd('CWD $path', [250]);
    return parseList(
      await data('LIST', (s) => utf8.decoder.bind(s).join().timeout(wait)),
    );
  }

  Future<List<Entry>> inventory() => session(() async {
    final dirs = await list('/data');
    final items = <Entry>[];
    for (final folder in [pkg, old, other]) {
      if (dirs.containsKey(folder.substring(6))) {
        for (final e in (await list(folder)).entries) {
          if (folder == other || e.key.toLowerCase().endsWith('.pkg')) {
            items.add((folder: folder, name: e.key, size: e.value));
          }
        }
      }
    }
    return items;
  });
  Future<void> transfer(
    String name,
    File? file,
    void Function(int, int) tick,
  ) async {
    if (name.trim() != name ||
        name.startsWith('.') ||
        name.contains(RegExp(r'[/\\\x00-\x1f]')) ||
        name.isEmpty) {
      throw 'Unsupported filename.';
    }
    final target = destination(name);
    final temp = '.drop-${Random.secure().nextInt(1 << 30)}.part';
    late int size;
    await session(() async {
      if (!(await list('/data')).containsKey(target.substring(6))) {
        await cmd('MKD $target', [250, 257]);
      }
      void check(Map<String, int> contents) {
        if (contents.containsKey(name) || contents.containsKey(temp)) {
          throw 'File already exists. Nothing overwritten.';
        }
      }

      check(await list(target));
      String source = '$old/$name';
      if (file != null) {
        size = await file.length();
        if (size == 0) throw 'Empty file.';
        source = '$target/$temp';
        int sent = 0, flushed = 0;
        await data('STOR $temp', (s) async {
          await for (final bytes in file.openRead()) {
            s.add(bytes);
            sent += bytes.length;
            if (sent - flushed >= 1048576) {
              flushed = sent;
              await s.flush().timeout(wait);
              tick(sent, size);
            }
          }
          await s.flush().timeout(wait);
          await s.close().timeout(wait);
          tick(sent, size);
        });
        final contents = await list(target);
        if (contents[temp] != size || sent != size) {
          throw 'Size mismatch. Temporary file: $source';
        }
        if (contents.containsKey(name)) {
          throw 'Destination changed. Temporary file: $source';
        }
      } else {
        size = (await list(old))[name] ?? (throw 'Source missing');
        check(await list(target));
      }
      await cmd('RNFR $source', [350]);
      await cmd('RNTO $target/$name', [250]);
    });
    await session(() async {
      if ((await list(target))[name] != size ||
          file == null && (await list(old)).containsKey(name)) {
        throw 'Verification failed. Refresh before retrying.';
      }
    });
    tick(size, size);
  }
}
