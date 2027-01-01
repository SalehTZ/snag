import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/files.dart';
import '../../core/schedule_window.dart';
import '../../data/json_store.dart';
import '../../data/providers.dart';
import '../../data/records.dart';
import '../../engine/aria2.dart';
import '../../engine/models.dart';
import '../../engine/output_parser.dart';
import '../../engine/ytdlp_engine.dart';

export '../../data/records.dart' show DownloadTask, TaskStatus;

/// Owns the unified downloads list: concurrency, lifecycle, persistence and
/// handing finished work to the completed rows.
class DownloadManager extends Notifier<List<DownloadTask>> {
  final _subs = <String, StreamSubscription<EngineEvent>>{};
  final _lastEmit = <String, DateTime>{};
  final _attempts = <String, int>{};
  final _stopping = <String, Future<void>>{};
  final _retryTimers = <String, Timer>{};
  final _rng = Random();

  /// Base delay for automatic retries of transient failures.
  static Duration autoRetryBase = const Duration(seconds: 5);
  bool _bulkPausing = false;

  @override
  List<DownloadTask> build() {
    ref.onDispose(() {
      for (final s in _subs.values) {
        s.cancel();
      }
      for (final timer in _retryTimers.values) {
        timer.cancel();
      }
      _retryTimers.clear();
    });
    // Raising the concurrency limit should start waiting downloads at once.
    ref.listen(settingsProvider.select((s) => s.concurrency), (_, _) => _pump());
    return ref.read(bootstrapProvider).tasks;
  }

  YtDlpEngine get _engine => ref.read(engineProvider);
  Aria2 get _aria2 => ref.read(aria2Provider);
  JsonListStore<DownloadTask> get _store =>
      ref.read(bootstrapProvider).taskStore;

  String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '${_rng.nextInt(1 << 20).toRadixString(36)}';

  // ------------------------------------------------------------ public API

  void enqueue(DownloadSpec spec, MediaMeta meta) {
    addAll([(spec, meta)]);
  }

  void enqueueAll(List<(DownloadSpec, MediaMeta)> items) {
    addAll(items);
  }

  /// Adds [items] and returns their new stable ids (used by the local API).
  List<String> addAll(List<(DownloadSpec, MediaMeta)> items) {
    if (items.isEmpty) return const [];
    final now = DateTime.now();
    final added = [
      for (final (spec, meta) in items)
        DownloadTask(id: _newId(), spec: spec, meta: meta, createdAt: now),
    ];
    _setTasks([...state, ...added]);
    _pump();
    return [for (final t in added) t.id];
  }

  Future<void> cancel(String id) async {
    final task = _find(id);
    if (task == null || task.isFinished) return;
    final hadStream = _subs.containsKey(id);
    _retryTimers.remove(id)?.cancel();
    _patch(id, (t) => t.copyWith(
        status: TaskStatus.cancelled,
        stage: () => null,
        restored: false,
        pausedBySchedule: false));
    if (hadStream) {
      if (task.spec.kind == DownloadKind.file) {
        await _aria2.cancel(id);
      } else {
        _stopping[id] = _engine.cancel(id).catchError((_) {});
      }
    } else {
      // Invalidate a _start() that is still awaiting its output folder.
      _attempts[id] = (_attempts[id] ?? 0) + 1;
    }
    _pump();
  }

  Future<void> pause(String id, {bool forSchedule = false}) async {
    final task = _find(id);
    if (task == null) return;
    switch (task.status) {
      case TaskStatus.queued:
        _patch(
            id,
            (t) => t.copyWith(
                status: TaskStatus.paused,
                restored: false,
                pausedBySchedule: forSchedule));
      case TaskStatus.running:
        _patch(
            id,
            (t) => t.copyWith(
                status: TaskStatus.paused,
                restored: false,
                pausedBySchedule: forSchedule));
        if (_subs.containsKey(id)) {
          if (task.spec.kind == DownloadKind.file) {
            await _aria2.pause(id);
          } else {
            _stopping[id] = _engine.cancel(id).catchError((_) {});
          }
        }
        // A paused download no longer holds a slot.
        if (!_bulkPausing) _pump();
      case TaskStatus.paused:
      case TaskStatus.processing:
      case TaskStatus.completed:
      case TaskStatus.failed:
      case TaskStatus.cancelled:
        return;
    }
  }

  void resume(String id) {
    final task = _find(id);
    if (task == null || task.status != TaskStatus.paused) return;
    _patch(
        id,
        (t) => t.copyWith(
            status: TaskStatus.queued,
            restored: false,
            pausedBySchedule: false));
    _pump();
  }

  Future<void> pauseAll() async {
    final ids = [
      for (final t in state)
        if (t.status == TaskStatus.running || t.status == TaskStatus.queued)
          t.id,
    ];
    _bulkPausing = true;
    try {
      for (final id in ids) {
        await pause(id);
      }
    } finally {
      _bulkPausing = false;
    }
    // Processing rows cannot pause; anything else that became queued waits.
    _pump();
  }

  void resumeAll() {
    final paused = {
      for (final t in state)
        if (t.status == TaskStatus.paused) t.id,
    };
    if (paused.isEmpty) return;
    _setTasks([
      for (final t in state)
        paused.contains(t.id)
            ? t.copyWith(
                status: TaskStatus.queued,
                restored: false,
                pausedBySchedule: false)
            : t,
    ]);
    _pump();
  }

  /// Called when the daily schedule window closes: pauses downloads running or
  /// waiting now and remembers them so opening the window resumes them.
  Future<void> pauseForSchedule() async {
    final ids = [
      for (final t in state)
        if (t.status == TaskStatus.running || t.status == TaskStatus.queued)
          t.id,
    ];
    if (ids.isEmpty) return;
    _bulkPausing = true;
    try {
      for (final id in ids) {
        await pause(id, forSchedule: true);
      }
    } finally {
      _bulkPausing = false;
    }
    _pump();
  }

  /// Resumes only the rows paused automatically by the schedule window.
  void resumeSchedulePaused() {
    final paused = {
      for (final t in state)
        if (t.status == TaskStatus.paused && t.pausedBySchedule) t.id,
    };
    if (paused.isEmpty) return;
    _setTasks([
      for (final t in state)
        paused.contains(t.id)
            ? t.copyWith(
                status: TaskStatus.queued,
                pausedBySchedule: false,
                restored: false)
            : t,
    ]);
    _pump();
  }

  /// Hides the "paused from last session" banner; rows stay paused.
  void dismissRestored() {
    if (!state.any((t) => t.restored)) return;
    _setTasks([
      for (final t in state)
        t.restored ? t.copyWith(restored: false) : t,
    ]);
  }

  void retry(String id) {
    final task = _find(id);
    if (task == null) return;
    if (task.status != TaskStatus.failed &&
        task.status != TaskStatus.cancelled) {
      return;
    }
    _retryTimers.remove(id)?.cancel();
    _resetForRetry(task);
    _pump();
  }

  /// Turns a failed media row into a direct file download (e.g. when yt-dlp
  /// says the link is not a supported video page but the URL is a file).
  void tryAsFile(String id) {
    final task = _find(id);
    if (task == null || task.status != TaskStatus.failed) return;
    _retryTimers.remove(id)?.cancel();
    final spec = DownloadSpec(
      url: task.spec.url,
      kind: DownloadKind.file,
      connections: task.spec.connections,
    );
    _patch(
      id,
      (t) => DownloadTask(
        id: t.id,
        spec: spec,
        meta: t.meta,
        createdAt: t.createdAt,
        status: TaskStatus.queued,
      ),
    );
    _pump();
  }

  void retryMany(Iterable<String> ids) {
    final wanted = ids.toSet();
    final targets = [
      for (final t in state)
        if (wanted.contains(t.id) &&
            (t.status == TaskStatus.failed ||
                t.status == TaskStatus.cancelled))
          t,
    ];
    if (targets.isEmpty) return;
    _setTasks([
      for (final t in state)
        targets.any((x) => x.id == t.id) ? _retried(t) : t,
    ]);
    _pump();
  }

  void retryAllFailed() {
    retryMany(state.where((t) => t.status == TaskStatus.failed).map((t) => t.id));
  }

  void remove(String id) {
    final task = _find(id);
    if (task == null) return;
    final hadStream = _subs.containsKey(id);
    if (hadStream) {
      if (task.spec.kind == DownloadKind.file) {
        unawaited(_aria2.cancel(id).catchError((_) {}));
      } else {
        _stopping[id] = _engine.cancel(id).catchError((_) {});
      }
    }
    _attempts[id] = (_attempts[id] ?? 0) + 1;
    _retryTimers.remove(id)?.cancel();
    unawaited(_subs.remove(id)?.cancel());
    _lastEmit.remove(id);
    _setTasks(state.where((t) => t.id != id).toList());
    _pump();
  }

  void removeMany(Iterable<String> ids) {
    for (final id in ids.toList()) {
      remove(id);
    }
  }

  /// Puts removed finished rows back (Undo), keeping them in their prior
  /// state without starting anything.
  void restore(Iterable<DownloadTask> tasks) {
    final known = {for (final t in state) t.id};
    final add = [
      for (final t in tasks)
        if (known.add(t.id)) t,
    ];
    if (add.isEmpty) return;
    _setTasks([...state, ...add]);
  }

  /// Removes finished rows; torrents still sharing stay so they can be
  /// stopped from their row. Files on disk are never touched.
  void clearFinished() {
    final seeding = _aria2.seeding.value;
    final keep = <String>[];
    for (final t in state) {
      if (!t.isFinished) continue;
      if (t.status == TaskStatus.completed &&
          t.filePath != null &&
          seeding.containsKey(t.filePath)) {
        continue;
      }
      keep.add(t.id);
    }
    if (keep.isEmpty) return;
    removeMany(keep);
  }

  /// Changes the speed limit for active aria2 downloads and future ones.
  void setSpeedLimit(String? limit) {
    ref
        .read(settingsProvider.notifier)
        .update((s) => s.copyWith(rateLimit: () => limit));
    unawaited(_aria2.setSpeedLimit(limit).catchError((_) {}));
  }

  /// Persists the current list and waits for the pending write to land.
  Future<void> flush() => _store.flush();

  /// Marks every active row as paused-for-restart, stops live processes
  /// cleanly (keeping `.part` files) and flushes the store. Used when the
  /// user chooses "Quit anyway" while downloads are running.
  Future<void> prepareForExit() async {
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    final active = [
      for (final t in state)
        if (t.isActive)
          t.copyWith(status: TaskStatus.paused, restored: true, stage: () => null),
    ];
    if (active.isEmpty) {
      await flush();
      return;
    }
    final activeIds = {for (final t in active) t.id};
    _setTasks([
      for (final t in state)
        if (activeIds.contains(t.id))
          t.copyWith(status: TaskStatus.paused, restored: true, stage: () => null)
        else
          t,
    ]);
    final stops = <Future<void>>[];
    for (final t in state) {
      if (!activeIds.contains(t.id)) continue;
      if (!_subs.containsKey(t.id)) continue;
      if (t.spec.kind == DownloadKind.file) {
        stops.add(_aria2.pause(t.id).catchError((_) {}));
      } else {
        final f = _engine.cancel(t.id).catchError((_) {});
        _stopping[t.id] = f;
        stops.add(f);
      }
    }
    await Future.wait(stops);
    await flush();
  }

  // ------------------------------------------------------------ internals

  DownloadTask? _find(String id) =>
      state.where((t) => t.id == id).firstOrNull;

  void _setTasks(List<DownloadTask> next) {
    state = next;
    _store.save(next);
  }

  void _patch(String id, DownloadTask Function(DownloadTask) change) {
    _setTasks([for (final t in state) t.id == id ? change(t) : t]);
  }

  DownloadTask _retried(DownloadTask task) => task.copyWith(
        status: TaskStatus.queued,
        progress: () => null,
        stage: () => null,
        failure: () => null,
        log: const [],
        finishedAt: null,
        fileSize: null,
        restored: false,
        pausedBySchedule: false,
        autoRetries: 0,
      );

  void _resetForRetry(DownloadTask task) {
    _patch(task.id, (_) => _retried(task));
  }

  int get _runningCount => state
      .where((t) =>
          t.status == TaskStatus.running ||
          t.status == TaskStatus.processing)
      .length;

  void _pump() {
    final settings = ref.read(settingsProvider);
    if (settings.scheduleEnabled &&
        !isWithinWindow(
            DateTime.now(), settings.scheduleStart, settings.scheduleStop)) {
      final queued = {
        for (final t in state)
          if (t.status == TaskStatus.queued) t.id,
      };
      if (queued.isNotEmpty) {
        _setTasks([
          for (final t in state)
            queued.contains(t.id)
                ? t.copyWith(
                    status: TaskStatus.paused,
                    pausedBySchedule: true,
                    restored: false)
                : t,
        ]);
      }
      return;
    }
    final limit = settings.concurrency;
    var running = _runningCount;
    for (final task in state) {
      if (running >= limit) break;
      if (task.status != TaskStatus.queued) continue;
      running++;
      if (_subs.containsKey(task.id) && task.spec.kind == DownloadKind.file) {
        // aria2 stream is still alive, only paused: unpause it in place.
        _patch(task.id, (t) => t.copyWith(status: TaskStatus.running));
        unawaited(_unpauseLiveFile(task.id));
      } else {
        unawaited(_start(task));
      }
    }
  }

  Future<void> _unpauseLiveFile(String id) async {
    try {
      await _aria2.resume(id);
    } catch (e) {
      // aria2 lost the download (e.g. its process restarted): start it again,
      // which resumes the partial file through the .aria2 control file.
      if (_find(id)?.status != TaskStatus.running) return;
      final sub = _subs.remove(id);
      final attempt = (_attempts[id] ?? 0) + 1;
      _attempts[id] = attempt;
      unawaited(sub?.cancel());
      _patch(id, (t) => t.copyWith(status: TaskStatus.queued));
      _pump();
    }
  }

  Future<void> _start(DownloadTask task) async {
    final id = task.id;
    final attempt = (_attempts[id] ?? 0) + 1;
    _attempts[id] = attempt;
    _patch(id, (t) => t.copyWith(status: TaskStatus.running, restored: false));

    final stopping = _stopping.remove(id);
    if (stopping != null) {
      try {
        await stopping;
      } catch (_) {}
    }
    if (!ref.mounted || _attempts[id] != attempt) return;

    final previous = _subs.remove(id);
    unawaited(previous?.cancel());

    final settings = ref.read(settingsProvider);
    String outputDir;
    try {
      outputDir =
          task.outputDir ?? settings.downloadDir ?? await _engine.defaultDownloadDir();
      if (!ref.mounted) return;
      await Directory(outputDir).create(recursive: true);
    } catch (e) {
      if (!ref.mounted || _attempts[id] != attempt) return;
      _fail(
          id,
          EngineException(EngineErrorKind.folderNotWritable,
              details: '$e'));
      _pump();
      return;
    }
    if (!ref.mounted || _attempts[id] != attempt) return;
    var current = _find(id);
    if (current == null || current.status != TaskStatus.running) return;
    if (current.outputDir != outputDir) {
      _patch(id, (t) => t.copyWith(outputDir: outputDir));
      current = _find(id);
      if (current == null) return;
    }

    final stream = (current.spec.kind == DownloadKind.file
        ? _aria2.download
        : _engine.download)(
      spec: current.spec,
      settings: settings,
      outputDir: outputDir,
      taskId: id,
    );
    final sub = stream.listen(
      (event) {
        if (_attempts[id] == attempt) _onEvent(id, event);
      },
      onError: (Object e) {
        if (_attempts[id] != attempt) return;
        _subs.remove(id);
        _handleError(id, e);
        _pump();
      },
      onDone: () {
        if (_attempts[id] != attempt) return;
        _subs.remove(id);
        final t = _find(id);
        if (t != null &&
            (t.status == TaskStatus.running ||
                t.status == TaskStatus.processing)) {
          unawaited(_complete(t).then((_) {
            if (ref.mounted) _pump();
          }));
        } else {
          _pump();
        }
      },
      cancelOnError: true,
    );
    _subs[id] = sub;
    if (_attempts[id] != attempt || _find(id)?.status != TaskStatus.running) {
      unawaited(sub.cancel());
      if (identical(_subs[id], sub)) _subs.remove(id);
    }
  }

  void _onEvent(String id, EngineEvent event) {
    switch (event) {
      case ProgressEvent(:final progress):
        final task = _find(id);
        if (task == null) return;
        // A poll that left aria2 before the pause/cancel landed.
        if (task.status != TaskStatus.running) return;
        // Throttle UI rebuilds to ~10 fps per task, but always show the end.
        final now = DateTime.now();
        final last = _lastEmit[id];
        final done = progress.status == 'finished';
        if (!done &&
            last != null &&
            now.difference(last) < const Duration(milliseconds: 100)) {
          return;
        }
        _lastEmit[id] = now;
        _patch(id, (t) => t.copyWith(
              status: TaskStatus.running,
              progress: () => progress,
              stage: () => null,
            ));
      case PostprocessEvent():
        if (_find(id)?.status != TaskStatus.running) return;
        _patch(id, (t) => t.copyWith(
              status: TaskStatus.processing,
              stage: () => event.name,
            ));
      case MetaEvent(:final meta):
        _patch(id, (t) => t.copyWith(meta: meta.merge(t.meta)));
      case FileEvent(:final path):
        _patch(id, (t) => t.copyWith(filePath: path));
      case LogEvent(:final message):
        if (message.isEmpty) return;
        _patch(id, (t) {
          final log = [...t.log, message];
          return t.copyWith(
              log: log.length > 200 ? log.sublist(log.length - 200) : log);
        });
    }
  }

  static const _maxAutoRetries = 3;

  static bool _isTransient(EngineErrorKind kind) =>
      kind == EngineErrorKind.network || kind == EngineErrorKind.rateLimited;

  void _handleError(String id, Object e) {
    final task = _find(id);
    if (task == null) return;
    if (task.status == TaskStatus.paused || task.status == TaskStatus.cancelled) {
      return;
    }
    if (e is CancelledException) {
      _patch(id, (t) =>
          t.copyWith(status: TaskStatus.cancelled, stage: () => null));
      return;
    }
    final ex = e is EngineException
        ? e
        : EngineException(EngineErrorKind.unknown,
            raw: '$e', details: task.log.join('\n'));
    if (_isTransient(ex.kind) && task.autoRetries < _maxAutoRetries) {
      final next = task.autoRetries + 1;
      _fail(id, e, autoRetries: next);
      _scheduleAutoRetry(id, next);
    } else {
      _fail(id, e);
    }
  }

  void _scheduleAutoRetry(String id, int retryNumber) {
    _retryTimers.remove(id)?.cancel();
    final multiplier = retryNumber <= 1 ? 1 : (retryNumber == 2 ? 3 : 9);
    _retryTimers[id] = Timer(autoRetryBase * multiplier, () {
      _retryTimers.remove(id);
      if (!ref.mounted) return;
      final task = _find(id);
      if (task == null || task.status != TaskStatus.failed) return;
      _patch(
          id,
          (t) => t.copyWith(
                status: TaskStatus.queued,
                failure: () => null,
                stage: () => null,
                restored: false,
              ));
      _pump();
    });
  }

  void _fail(String id, Object e, {int? autoRetries}) {
    final task = _find(id);
    if (task == null) return;
    final ex = e is EngineException
        ? e
        : EngineException(EngineErrorKind.unknown,
            raw: '$e', details: task.log.join('\n'));
    _patch(
        id,
        (t) => t.copyWith(
              status: TaskStatus.failed,
              stage: () => null,
              failure: () => ex,
              autoRetries: autoRetries,
            ));
  }

  Future<void> _complete(DownloadTask task) async {
    int? size;
    if (task.filePath != null) {
      try {
        size = await pathSize(task.filePath!);
      } catch (_) {}
    }
    if (_find(task.id) == null) return;
    _patch(
        task.id,
        (t) => t.copyWith(
              status: TaskStatus.completed,
              stage: () => null,
              fileSize: size,
              finishedAt: DateTime.now(),
            ));
  }
}

final downloadManagerProvider =
    NotifierProvider<DownloadManager, List<DownloadTask>>(DownloadManager.new);

/// Count of active tasks, for the Downloads nav badge.
final activeCountProvider = Provider<int>((ref) =>
    ref.watch(downloadManagerProvider).where((t) => t.isActive).length);

/// Completed rows, newest first (used by Home's recent strip and support ask).
final completedDownloadsProvider = Provider<List<DownloadTask>>((ref) {
  final items = ref
      .watch(downloadManagerProvider)
      .where((t) => t.status == TaskStatus.completed)
      .toList();
  items.sort((a, b) =>
      (b.finishedAt ?? b.createdAt).compareTo(a.finishedAt ?? a.createdAt));
  return items;
});

/// How many rows were restored paused from the previous session.
final restoredCountProvider = Provider<int>((ref) => ref
    .watch(downloadManagerProvider)
    .where((t) => t.restored && t.status == TaskStatus.paused)
    .length);
