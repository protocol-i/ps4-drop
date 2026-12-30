import 'dart:io';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:file_picker/file_picker.dart';

import 'ftp.dart';
import 'batch.dart';

void main() => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'PS4 Drop',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff255ff5)),
      scaffoldBackgroundColor: const Color(0xfff5f7fb),
      useMaterial3: true,
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: blue,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    ),
    home: const Drop(),
  ),
);

class Drop extends StatefulWidget {
  const Drop({super.key, this.consoleFactory = Console.new, this.pickUploads});
  final Console Function(String) consoleFactory;
  final Future<List<Upload>> Function()? pickUploads;
  @override
  State<Drop> createState() => _DropState();
}

String bytes(int n) => n >= 1073741824
    ? '${(n / 1073741824).toStringAsFixed(2)} GiB'
    : '${(n / 1048576).toStringAsFixed(2)} MiB';

class _DropState extends State<Drop> {
  final ip = TextEditingController(
    text: Platform.environment['PS4_DROP_HOST'] ?? '',
  );
  List<Entry> items = [];
  String? host;
  String status = 'Enable GoldHEN FTP and join the same network.';
  bool busy = false, error = false;
  double? fraction;
  Batch? queue;
  String query = '';
  Future<List<Upload>> pickLocal() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return [];
    final jobs = <Upload>[];
    for (final f in files) {
      if (f.path == null) throw 'Save ${f.name} locally first.';
      final file = File(f.path!);
      jobs.add(Upload(f.name, file, await file.length()));
    }
    return jobs;
  }

  Future<Batch?> selectBatch(String h) async {
    final jobs = await (widget.pickUploads ?? pickLocal)();
    if (!mounted || jobs.isEmpty) return null;
    final batch = Batch(h, jobs);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('Upload to $h?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${jobs.length} selected · ${bytes(batch.total)}',
              style: title(16),
            ),
            const SizedBox(height: 12),
            for (final j in jobs) ...[
              Text(j.name),
              Text(
                '${j.folder}/ · ${bytes(j.size)}',
                style: const TextStyle(color: muted),
              ),
              const SizedBox(height: 10),
            ],
            const Text(
              'Keep the app open until verification finishes. Existing files will not be overwritten.',
            ),
            if (queue?.complete == false)
              const Text('Starting this batch replaces the current queue.'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Upload'),
          ),
        ],
      ),
    );
    return ok == true ? batch : null;
  }

  Widget queuePanel(Batch batch, bool ready) => Card(
    color: Colors.white,
    elevation: 0,
    margin: const EdgeInsets.only(top: 16),
    child: Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('Transfer queue', style: title(17))),
              IconButton(
                tooltip: 'Clear queue',
                onPressed: busy
                    ? null
                    : () => setState(() {
                        queue = null;
                        status = '';
                      }),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          Text(
            '${batch.verified} of ${batch.jobs.length} verified · ${bytes(batch.total)}',
            style: const TextStyle(color: muted),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.builder(
              shrinkWrap: true,
              primary: false,
              itemCount: batch.jobs.length,
              itemBuilder: (_, i) {
                final j = batch.jobs[i];
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: Icon(switch (j.phase) {
                    Phase.verified => Icons.check_circle_outline,
                    Phase.waiting => Icons.schedule,
                    Phase.sending => Icons.upload,
                    Phase.failed => Icons.error_outline,
                  }, color: j.phase == Phase.failed ? Colors.red : blue),
                  title: Text(j.name),
                  subtitle: Text(j.failure ?? '${j.folder}/ · ${j.phase.name}'),
                );
              },
            ),
          ),
          if (batch.running && batch.jobs.last.phase == Phase.waiting)
            TextButton(
              onPressed: batch.stop
                  ? null
                  : () => setState(() => batch.stop = true),
              child: Text(
                batch.stop
                    ? 'Stopping after this file…'
                    : 'Stop after this file',
              ),
            )
          else if (!busy && !batch.complete)
            TextButton(
              onPressed: ready ? () => run(retry: true) : null,
              child: const Text('Retry unfinished files'),
            ),
        ],
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    if (Platform.isMacOS && Platform.environment['PS4_DROP_CONNECT'] == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await run(find: ip.text.trim().isEmpty);
        if (!mounted) return;
        await WidgetsBinding.instance.endOfFrame;
        debugPrint(
          host == null
              ? 'PS4 Drop: $status'
              : 'PS4 Drop connected: $host, ${items.length} files',
        );
      });
    }
  }

  @override
  void dispose() {
    ip.dispose();
    super.dispose();
  }

  Future<void> run({
    bool find = false,
    Entry? move,
    bool upload = false,
    bool retry = false,
  }) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = false;
      fraction = null;
      status = upload
          ? 'Choose files…'
          : move != null
          ? 'Review package…'
          : find
          ? 'Finding console…'
          : 'Connecting…';
    });
    try {
      if (find) ip.text = await discover();
      final h = ip.text.trim();
      final c = widget.consoleFactory(h);
      String? verified;
      if (upload || retry) {
        final batch = retry ? queue : await selectBatch(h);
        if (batch == null || !mounted) {
          status = 'Selection cancelled.';
          return;
        }
        queue = batch;
        await batch.send(c, (job, index, sent, elapsed) {
          if (!mounted) return;
          setState(() {
            final total = job.size;
            fraction = total > 0 ? (sent / total).clamp(0, 1) : null;
            final detail = job.phase == Phase.failed
                ? 'Failed'
                : job.phase == Phase.verified
                ? 'Verified'
                : sent >= total
                ? 'Checking file size…'
                : '${bytes(sent)} of ${bytes(total)} (${(100 * sent / total).floor()}%) · ${rateLabel(sent, total, elapsed)}';
            status =
                'File ${index + 1} of ${batch.jobs.length} · ${job.name}\n$detail';
          });
        });
        verified = batch.complete
            ? 'Size verified for all ${batch.jobs.length} files.'
            : 'Queue stopped with ${batch.jobs.length - batch.verified} unfinished. See the queue for details.';
        error = !batch.complete;
      } else if (move != null) {
        final name = move.name;
        const dir = pkg;
        if (!mounted) return;
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Move package?'),
            content: Text(
              '$name\n\n$h  →  $dir/\n\nKeep the app open until verification finishes.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Move'),
              ),
            ],
          ),
        );
        if (ok != true) {
          status = 'Cancelled.';
          return;
        }
        setState(() => status = 'Preparing $name…');
        await c.transfer(name, null, (sent, total) {
          if (mounted) {
            setState(() {
              fraction = sent / total;
              status =
                  'Sending ${bytes(sent)} of ${bytes(total)} • ${(fraction! * 100).floor()}%';
            });
          }
        });
        verified = 'Size verified • $dir/$name';
      }
      items = await c.inventory();
      if (queue?.host != h) queue = null;
      host = h;
      status = verified ?? '';
      filter = 0;
    } catch (e) {
      error = true;
      host = null;
      query = '';
      items = [];
      if (e is SocketException) {
        final code = e.osError?.errorCode;
        final hint = Platform.isMacOS && code == 9
            ? 'Check your firewall (such as LuLu) for a blocked PS4 Drop connection to ${ip.text.trim()} on TCP 2121 and FTP data ports. Then reconnect.'
            : Platform.isMacOS && [1, 13, 51, 65].contains(code)
            ? 'Check Local Network access for PS4 Drop in System Settings → Privacy & Security, then reconnect.'
            : 'Check the console IP and GoldHEN FTP server on port 2121.';
        status = '${e.osError?.message ?? e.message} ($code). $hint';
      } else {
        status = '$e';
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  int filter = 0;
  void help() => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Transfer guide'),
      scrollable: true,
      content: const Text(
        '1. Connect both devices to a trusted local network. FTP is unencrypted.\n\n2. Enable the GoldHEN FTP server on port 2121. Use Find PS4 or enter the console IP.\n\n3. Choose one or more files and confirm the destinations. Keep both devices awake until the size check finishes.\n\nPackages     /data/pkg/\nOther files     /data/PS4Drop/\n\nUse Move for packages in /data/Pkg/. Install packages on the console.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Got it'),
        ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final connected = host != null;
    final ready = connected && !busy;
    final shown = items
        .where((e) => e.name.toLowerCase().contains(query.toLowerCase()))
        .where(
          (e) =>
              filter == 0 ||
              (filter == 1 ? e.folder != other : e.folder == other),
        )
        .toList();
    final narrow = MediaQuery.sizeOf(context).width < 660;
    final pad = narrow ? 18.0 : 30.0;
    final field = TextField(
      controller: ip,
      enabled: !busy,
      style: const TextStyle(color: Colors.white, fontSize: 16),
      cursorColor: Colors.white,
      onSubmitted: (_) => run(),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: Colors.white.withValues(alpha: .10),
        prefixIcon: const Icon(
          Icons.lan_outlined,
          color: Color(0xffbfceef),
          size: 19,
        ),
        hintText: 'Console IP',
        hintStyle: const TextStyle(color: Colors.white70),
        enabledBorder: outline,
        focusedBorder: outline.copyWith(
          borderSide: const BorderSide(color: Colors.white),
        ),
        border: outline,
      ),
    );
    final connect = FilledButton(
      onPressed: busy ? null : () => run(),
      child: const Text('Connect'),
    );
    final find = TextButton.icon(
      style: TextButton.styleFrom(foregroundColor: Colors.white),
      onPressed: busy ? null : () => run(find: true),
      icon: const Icon(Icons.radar, size: 19),
      label: const Text('Find PS4'),
    );
    final upload = FilledButton.icon(
      onPressed: ready ? () => run(upload: true) : null,
      icon: const Icon(Icons.file_upload_outlined, size: 20),
      label: const Text('Upload files'),
    );
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1020),
            child: ListView(
              padding: EdgeInsets.fromLTRB(pad, 16, pad, 32),
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: blue,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.layers_rounded,
                        color: Colors.white,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Text('PS4 Drop', style: title(23)),
                    const Spacer(),
                    IconButton(
                      onPressed: help,
                      tooltip: 'Transfer guide',
                      icon: const Icon(
                        Icons.help_outline_rounded,
                        color: muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xff101b38),
                                Color(0xff182e60),
                                Color(0xff214baf),
                              ],
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                            ),
                          ),
                          child: CustomPaint(painter: Hardware(narrow)),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.all(pad),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.circle,
                                  size: 9,
                                  color: connected
                                      ? const Color(0xff52e4bb)
                                      : const Color(0xffb6c6e6),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  connected ? 'Connected' : 'Disconnected',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Text(
                              connected ? 'PlayStation 4' : 'Connect to PS4',
                              style: title(narrow ? 22 : 32, Colors.white),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              connected
                                  ? '$host  ·  FTP 2121'
                                  : 'GoldHEN FTP  ·  Port 2121',
                              style: const TextStyle(
                                color: Color(0xffc3d2f3),
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 22),
                            if (connected)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(
                                    alpha: .12,
                                  ),
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                ),
                                onPressed: busy
                                    ? null
                                    : () => setState(() {
                                        host = null;
                                        query = '';
                                        items = [];
                                        status = '';
                                      }),
                                icon: const Icon(Icons.swap_horiz, size: 19),
                                label: const Text('Change console'),
                              )
                            else if (narrow) ...[
                              field,
                              const SizedBox(height: 10),
                              Wrap(spacing: 12, children: [connect, find]),
                            ] else
                              Row(
                                children: [
                                  SizedBox(width: 195, child: field),
                                  const SizedBox(width: 10),
                                  connect,
                                  const SizedBox(width: 6),
                                  find,
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (status.isNotEmpty) ...[
                  const SizedBox(height: 15),
                  if (busy) LinearProgressIndicator(value: fraction),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        error
                            ? Icons.error_outline
                            : status.startsWith('Size verified')
                            ? Icons.check_circle_outline
                            : Icons.info_outline,
                        size: 18,
                        color: error ? Colors.red : muted,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          status,
                          style: TextStyle(
                            color: error ? Colors.red.shade800 : muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                if (connected && queue != null) queuePanel(queue!, ready),
                const SizedBox(height: 28),
                Row(
                  children: [
                    Expanded(child: Text('Console files', style: title(21))),
                    if (connected)
                      IconButton(
                        onPressed: ready ? () => run() : null,
                        tooltip: 'Refresh files',
                        icon: const Icon(Icons.refresh_rounded, color: muted),
                      ),
                    if (!narrow && connected) ...[
                      const SizedBox(width: 10),
                      upload,
                    ],
                  ],
                ),
                if (narrow && connected) ...[
                  const SizedBox(height: 10),
                  upload,
                ],
                const SizedBox(height: 14),
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: line),
                  ),
                  child: Column(
                    children: [
                      if (connected) ...[
                        TextField(
                          onChanged: (v) => setState(() => query = v.trim()),
                          decoration: const InputDecoration(
                            prefixIcon: Icon(Icons.search),
                            hintText: 'Search console files',
                            border: InputBorder.none,
                          ),
                        ),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (i, label) in [
                                'All files',
                                'Packages',
                                'Other files',
                              ].indexed)
                                TextButton(
                                  onPressed: () => setState(() => filter = i),
                                  style: TextButton.styleFrom(
                                    foregroundColor: filter == i ? blue : muted,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border(
                                        bottom: BorderSide(
                                          color: filter == i
                                              ? blue
                                              : Colors.transparent,
                                          width: 2,
                                        ),
                                      ),
                                    ),
                                    child: Text(label),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: line),
                      ],
                      if (shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 34,
                            horizontal: 16,
                          ),
                          child: Column(
                            children: [
                              const Icon(
                                Icons.folder_open_rounded,
                                size: 42,
                                color: Color(0xff7893c6),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                connected
                                    ? (query.isEmpty
                                          ? 'No files here'
                                          : 'No matching files')
                                    : 'No console connected',
                                style: title(17),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                connected
                                    ? (query.isEmpty
                                          ? 'Upload a file or check another tab.'
                                          : 'Try another filename or tab.')
                                    : 'Connect to view and upload files.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: muted),
                              ),
                            ],
                          ),
                        ),
                      for (final (i, e) in shown.indexed) ...[
                        if (i > 0) const Divider(height: 1, color: line),
                        Padding(
                          padding: EdgeInsets.all(narrow ? 13 : 20),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: const Color(0xffedf3ff),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  e.folder == other
                                      ? Icons.insert_drive_file_outlined
                                      : Icons.inventory_2_outlined,
                                  color: blue,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(e.name, style: title(15)),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${e.folder}/${narrow ? '  ·  ${bytes(e.size)}' : ''}',
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (!narrow)
                                Text(
                                  bytes(e.size),
                                  style: const TextStyle(color: muted),
                                ),
                              if (e.folder == old)
                                TextButton(
                                  onPressed: ready ? () => run(move: e) : null,
                                  child: const Text('Move'),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Packages  →  /data/pkg/     •     Other files  →  /data/PS4Drop/',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 12, height: 1.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const ink = Color(0xff12203c),
    muted = Color(0xff596885),
    blue = Color(0xff255ff5),
    line = Color(0xffe1e7f1);
final outline = OutlineInputBorder(
  borderRadius: BorderRadius.circular(12),
  borderSide: const BorderSide(color: Colors.white30),
);
TextStyle title(double size, [Color color = ink]) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: FontWeight.w700,
  letterSpacing: -.4,
);

class Hardware extends CustomPainter {
  final bool small;
  Hardware(this.small);
  @override
  bool shouldRepaint(Hardware oldDelegate) => oldDelegate.small != small;
  @override
  void paint(Canvas c, Size s) {
    final scale = small
        ? (s.width / 820).clamp(.25, .52)
        : ((s.width - 455) / 330).clamp(.5, 1.15);
    c.translate(
      s.width - (small ? 6 : 24) - scale * 285,
      small ? 18 : s.height * .48 - 70 * scale,
    );
    c.scale(scale);
    for (int i = 0; i < 6; i++) {
      c.drawCircle(
        const Offset(155, 80),
        128 + i * 34,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = const Color(0x1effffff),
      );
    }
    void face(List<Offset> pts, int a, int b) {
      final path = Path()..addPolygon(pts, true);
      c.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(colors: [Color(a), Color(b)])
              .createShader(path.getBounds()),
      );
    }

    c.drawOval(
      const Rect.fromLTWH(10, 112, 265, 44),
      Paint()
        ..color = Colors.black54
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 17),
    );
    for (final y in [42.0, 19.0, 0.0]) {
      c.save();
      c.translate(0, y);
      face(
        const [Offset(0, 57), Offset(179, 88), Offset(175, 104), Offset(4, 73)],
        0xff324267,
        0xff121b36,
      );
      face(
        const [
          Offset(179, 88),
          Offset(282, 32),
          Offset(277, 48),
          Offset(175, 104),
        ],
        0xff10182e,
        0xff070e22,
      );
      face(
        const [Offset(0, 57), Offset(102, 6), Offset(282, 32), Offset(179, 88)],
        0xff526993,
        0xff1e2c4b,
      );
      c.drawLine(
        const Offset(1, 57),
        const Offset(179, 88),
        Paint()
          ..strokeWidth = 1.3
          ..color = Colors.white30,
      );
      if (y == 19) {
        c.drawLine(
          const Offset(5, 73),
          const Offset(175, 104),
          Paint()
            ..color = const Color(0xff32ccff)
            ..strokeWidth = 3
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
        c.drawLine(
          const Offset(5, 73),
          const Offset(175, 104),
          Paint()
            ..color = const Color(0xff82edff)
            ..strokeWidth = 1.6,
        );
      }
      if (y == 0) {
        c.drawLine(
          const Offset(16, 67),
          const Offset(102, 82),
          Paint()
            ..color = Colors.black87
            ..strokeWidth = 3,
        );
      }
      c.restore();
    }
  }
}
