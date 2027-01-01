import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/app_info.dart';
import '../data/settings.dart';
import 'args_builder.dart';
import 'binary_manager.dart';
import 'ytdlp_engine.dart';

/// Linux / Windows / macOS: spawns the yt-dlp binary directly.
class DesktopEngine extends YtDlpEngine {
  DesktopEngine(this.binaries);

  final BinaryManager binaries;
  final _running = <String, Process>{};
  Process? _aria2;

  /// Tasks between runLines() and process exit, including startup.
  final _inFlight = <String>{};

  /// Cancellations are remembered even before a task has a process, so a
  /// click during startup is never lost.
  final _cancelled = <String>{};

  static const _env = {'PYTHONIOENCODING': 'utf-8', 'PYTHONUTF8': '1'};

  @override
  bool get allowsBrowserCookies => true;

  Future<String> _ytDlp(AppSettings s) async {
    final status =
        await binaries.resolve(Component.ytDlp, override: s.ytDlpPath);
    if (!status.available) {
      throw EngineException(EngineErrorKind.notInstalled);
    }
    return status.path!;
  }

  @override
  Future<ToolPaths> toolPaths(AppSettings s) async {
    final ffmpeg =
        await binaries.resolve(Component.ffmpeg, override: s.ffmpegPath);
    final deno = await binaries.resolve(Component.deno);
    final aria2c = await binaries.resolve(Component.aria2c);
    return ToolPaths(
      aria2c: aria2c.path,
      // A directory lets yt-dlp find ffprobe next to ffmpeg.
      ffmpeg: ffmpeg.path == null ? null : p.dirname(ffmpeg.path!),
      deno: deno.path,
    );
  }

  @override
  Future<String> defaultDownloadDir() async {
    final downloads = await getDownloadsDirectory();
    final base = downloads?.path ??
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        (await getApplicationDocumentsDirectory()).path;
    return p.join(base, AppInfo.name);
  }

  @override
  Future<String> runToString(List<String> args, AppSettings settings) async {
    final exe = await _ytDlp(settings);
    final result = await Process.run(
      exe,
      args,
      environment: _env,
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (result.exitCode != 0) {
      throw _failure('${result.stderr}');
    }
    return '${result.stdout}';
  }

  @override
  Future<String> runToStringTracked(
      List<String> args, AppSettings settings, String taskId) async {
    if (_cancelled.contains(taskId)) {
      _cancelled.remove(taskId);
      throw const CancelledException();
    }
    _inFlight.add(taskId);
    try {
      final exe = await _ytDlp(settings);
      if (_cancelled.remove(taskId)) throw const CancelledException();
      final process = await Process.start(exe, args, environment: _env);
      _running[taskId] = process;
      if (_cancelled.remove(taskId)) {
        process.kill(ProcessSignal.sigkill);
        throw const CancelledException();
      }
      final outF = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final errF = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final code = await process.exitCode;
      final stdout = await outF;
      final stderr = await errF;
      _running.remove(taskId);
      if (_cancelled.remove(taskId)) throw const CancelledException();
      if (code != 0) throw _failure(stderr, code: code);
      return stdout;
    } finally {
      _inFlight.remove(taskId);
      _running.remove(taskId);
      _cancelled.remove(taskId);
    }
  }

  @override
  Stream<String> runLines(
      List<String> args, AppSettings settings, String taskId) {
    final controller = StreamController<String>();
    final errors = <String>[];

    Future<void> run() async {
      _inFlight.add(taskId);
      final exe = await _ytDlp(settings);
      if (_cancelled.remove(taskId)) throw const CancelledException();
      final process = await Process.start(exe, args, environment: _env);
      _running[taskId] = process;
      // Cancelled while the process was still starting.
      if (_cancelled.remove(taskId)) {
        process.kill(ProcessSignal.sigkill);
        throw const CancelledException();
      }

      Stream<String> lines(Stream<List<int>> s) => s
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());

      // Completion futures must exist before the pipes can close, or a fast
      // process finishes before anyone is listening for "done".
      final outDone = lines(process.stdout).forEach(controller.add);
      // yt-dlp prints postprocessor progress and errors on stderr.
      final errDone = lines(process.stderr).forEach((line) {
        errors.add(line);
        if (errors.length > 80) errors.removeAt(0);
        controller.add(line);
      });

      final code = await process.exitCode;
      await Future.wait([outDone, errDone]);
      _running.remove(taskId);

      if (_cancelled.remove(taskId)) {
        controller.addError(const CancelledException());
      } else if (code != 0) {
        controller.addError(_failure(errors.join('\n'), code: code));
      }
    }

    run()
        .catchError((Object e, StackTrace st) => controller.addError(e, st))
        .whenComplete(() {
      _inFlight.remove(taskId);
      _cancelled.remove(taskId);
      _running.remove(taskId);
      controller.close();
    });
    return controller.stream;
  }

  @override
  Future<void> cancel(String taskId) async {
    _cancelled.add(taskId);
    final process = _running[taskId];
    if (process == null) return; // runLines/runToStringTracked kills it on start.
    // SIGINT lets yt-dlp stop ffmpeg children cleanly; escalate if it hangs.
    process.kill(Platform.isWindows ? ProcessSignal.sigterm : ProcessSignal.sigint);
    unawaited(Future.delayed(const Duration(seconds: 4), () {
      if (_running.containsKey(taskId)) process.kill(ProcessSignal.sigkill);
    }));
    try {
      await process.exitCode.timeout(const Duration(seconds: 6));
    } catch (_) {
      if (_running.containsKey(taskId)) process.kill(ProcessSignal.sigkill);
    }
  }

  @override
  Future<void> startAria2(List<String> args, AppSettings settings) async {
    final status = await binaries.resolve(Component.aria2c);
    if (!status.available) {
      throw EngineException(EngineErrorKind.aria2Missing);
    }
    _aria2?.kill();
    final process = _aria2 = await Process.start(status.path!, args);
    // Unread pipes fill up and stall aria2c.
    process.stdout.drain<void>();
    process.stderr.drain<void>();
  }

  @override
  Future<String?> version(AppSettings settings) async {
    final status = await binaries.withVersion(
        await binaries.resolve(Component.ytDlp, override: settings.ytDlpPath));
    return status.version;
  }

  @override
  Future<UpdateResult> update(AppSettings settings) async {
    final before = await version(settings);
    final status =
        await binaries.resolve(Component.ytDlp, override: settings.ytDlpPath);
    if (status.source != ComponentSource.managed) {
      // Never self-update a binary we do not own (apt, brew, pip...);
      // install Snag's own copy, which then takes precedence.
      await binaries.install(Component.ytDlp,
          nightly: settings.updateChannel == UpdateChannel.nightly);
    } else {
      await binaries.updateYtDlp(status.path!,
          nightly: settings.updateChannel == UpdateChannel.nightly);
    }
    final after = await version(settings);
    return UpdateResult(changed: after != before, version: after);
  }

  EngineException _failure(String stderr, {int? code}) {
    final lines = stderr
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final errorLine = lines.lastWhere((l) => l.startsWith('ERROR:'),
        orElse: () => lines.isEmpty ? 'yt-dlp exited with code $code' : lines.last);
    final raw = errorLine.startsWith('ERROR:')
        ? errorLine.substring(6).trim()
        : errorLine;
    return EngineException.fromYtDlp(raw, details: stderr.trim());
  }
}
