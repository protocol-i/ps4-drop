import 'dart:async';
import 'dart:io';

import 'ftp.dart';

enum Phase { waiting, sending, verified, failed }

class Upload {
  Upload(this.name, this.file, this.size);
  final String name;
  final File file;
  final int size;
  String get folder => destination(name);
  Phase phase = Phase.waiting;
  String? failure;
}

String rateLabel(int sent, int total, Duration elapsed) {
  if (sent <= 0 || elapsed.inMilliseconds < 300) return 'Calculating speed…';
  final rate = sent * 1000 / elapsed.inMilliseconds;
  final eta = Duration(seconds: ((total - sent) / rate).ceil());
  final speed = rate >= 1048576
      ? '${(rate / 1048576).toStringAsFixed(1)} MiB/s'
      : '${(rate / 1024).toStringAsFixed(1)} KiB/s';
  final time = eta.inHours > 0
      ? '${eta.inHours}h ${eta.inMinutes % 60}m'
      : '${eta.inMinutes}m ${eta.inSeconds % 60}s';
  return '$speed · $time left';
}

class Batch {
  Batch(this.host, this.jobs);
  final String host;
  final List<Upload> jobs;
  int get verified => jobs.where((j) => j.phase == Phase.verified).length;
  bool get complete => verified == jobs.length;
  int get total => jobs.fold(0, (n, j) => n + j.size);
  bool running = false;
  bool stop = false;
  Future<void> send(
    Console console,
    void Function(Upload, int, int, Duration) notify,
  ) async {
    if (console.host != host || running) {
      throw StateError('Check the queue destination.');
    }
    running = true;
    stop = false;
    try {
      for (final (index, job) in jobs.indexed) {
        if (stop) break;
        if (job.phase == Phase.verified) continue;
        job.phase = Phase.sending;
        job.failure = null;
        final clock = Stopwatch()..start();
        int last = 0;
        void update(int sent) => notify(job, index, sent, clock.elapsed);
        update(0);
        try {
          if (await job.file.length() != job.size) {
            throw 'File size changed. Select the file again.';
          }
          await console.transfer(job.name, job.file, (sent, total) {
            if (sent >= total || clock.elapsedMilliseconds - last >= 200) {
              last = clock.elapsedMilliseconds;
              update(sent);
            }
          });
          job.phase = Phase.verified;
        } catch (e) {
          job.phase = Phase.failed;
          job.failure = e.toString();
          if (e is SocketException || e is TimeoutException) stop = true;
        }
        update(job.phase == Phase.verified ? job.size : 0);
      }
    } finally {
      running = false;
    }
  }
}
