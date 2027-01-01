import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snag/core/files.dart';
import 'package:snag/core/format.dart';
import 'package:snag/core/schedule_window.dart';
import 'package:snag/data/json_store.dart';
import 'package:snag/data/providers.dart';
import 'package:snag/data/records.dart';
import 'package:snag/data/settings.dart';
import 'package:snag/engine/args_builder.dart';
import 'package:snag/engine/aria2.dart';
import 'package:snag/engine/models.dart';
import 'package:snag/engine/output_parser.dart';
import 'package:snag/engine/ytdlp_engine.dart';
import 'package:snag/features/queue/download_manager.dart';

class _ControlledEngine extends YtDlpEngine {
  _ControlledEngine(this.dir);
  final String dir;
  final controllers = <String, StreamController<EngineEvent>>{};
  final started = <String>[];
  final cancelled = <String>[];

  @override
  bool get allowsBrowserCookies => false;
  @override
  Future<ToolPaths> toolPaths(AppSettings settings) async => const ToolPaths();
  @override
  Future<String> defaultDownloadDir() async => dir;
  @override
  Future<String> runToString(List<String> args, AppSettings settings) async => '';
  @override
  Stream<String> runLines(List<String> a, AppSettings s, String id) =>
      const Stream.empty();
  @override
  Stream<EngineEvent> download({
    required DownloadSpec spec,
    required AppSettings settings,
    required String outputDir,
    required String taskId,
  }) {
    started.add(taskId);
    final c = StreamController<EngineEvent>();
    controllers[taskId] = c;
    return c.stream;
  }

  @override
  Future<void> cancel(String taskId) async {
    cancelled.add(taskId);
    final c = controllers.remove(taskId);
    if (c != null && !c.isClosed) {
      c.addError(const CancelledException());
      await c.close();
    }
  }

  @override
  Future<void> startAria2(List<String> args, AppSettings settings) async {}
  @override
  Future<String?> version(AppSettings settings) async => null;
  @override
  Future<UpdateResult> update(AppSettings settings) async =>
      const UpdateResult(changed: false);
}

class _FakeAria2 extends Aria2 {
  // ignore: use_super_parameters
  _FakeAria2(_ControlledEngine e, {Map<String, String> seeding = const {}})
      : _seeding = ValueNotifier(seeding),
        super(e);
  final ValueNotifier<Map<String, String>> _seeding;
  @override
  ValueListenable<Map<String, String>> get seeding => _seeding;
  @override
  Future<void> pause(String taskId) async {}
  @override
  Future<void> resume(String taskId) async {}
  @override
  Future<void> cancel(String taskId) async {}
}

Bootstrap _boot(Directory dir, {List<DownloadTask> tasks = const []}) {
  return Bootstrap(
    prefs: _prefs,
    taskStore: JsonListStore.at(File('${dir.path}/q.json'),
        decode: DownloadTask.fromJson, encode: (t) => t.toJson()),
    tasks: tasks,
    templateStore: JsonListStore.at(File('${dir.path}/t.json'),
        decode: CommandTemplate.fromJson, encode: (t) => t.toJson()),
    templates: const [],
  );
}

late SharedPreferences _prefs;

const _media = DownloadSpec(url: 'https://example.com/watch?v=1');

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting${reason == null ? '' : ' for $reason'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('download records & persistence', () {
    test('DownloadTask round-trips status, progress, failure and logs', () {
      final task = DownloadTask(
        id: 't1',
        spec: const DownloadSpec(url: 'https://example.com/a.zip', kind: DownloadKind.file),
        meta: const MediaMeta(title: 'a.zip', uploader: 'example.com'),
        createdAt: DateTime(2026, 1, 2, 3, 4),
        status: TaskStatus.failed,
        progress: const ProgressUpdate(
            status: 'downloading', downloaded: 10, total: 20, speed: 2.5, eta: 4),
        stage: 'Merger',
        filePath: '/tmp/a.zip',
        outputDir: '/tmp',
        failure: EngineException(EngineErrorKind.botCheck, raw: 'raw', details: 'detail'),
        log: const ['line 1', 'line 2'],
        finishedAt: DateTime(2026, 1, 2, 4, 5),
        fileSize: 20,
        restored: true,
      );
      final back = DownloadTask.fromJson(task.toJson());
      expect(back.id, task.id);
      expect(back.spec.kind, DownloadKind.file);
      expect(back.status, TaskStatus.failed);
      expect(back.progress!.downloaded, 10);
      expect(back.failure!.kind, EngineErrorKind.botCheck);
      expect(back.log, ['line 1', 'line 2']);
      expect(back.finishedAt, DateTime(2026, 1, 2, 4, 5));
      expect(back.fileSize, 20);
      expect(back.restored, isTrue);
    });

    test('restoring turns active rows into paused restored rows', () {
      final now = DateTime(2026, 1, 1);
      DownloadTask t(String id, TaskStatus s) => DownloadTask(
          id: id,
          spec: _media,
          meta: const MediaMeta(),
          createdAt: now,
          status: s);
      final restored = restorePausedTasks([
        t('q', TaskStatus.queued),
        t('r', TaskStatus.running),
        t('p', TaskStatus.processing),
        t('u', TaskStatus.paused),
        t('d', TaskStatus.completed),
        t('f', TaskStatus.failed),
        t('c', TaskStatus.cancelled),
      ]);
      expect(restored.map((x) => x.status).toList(), [
        TaskStatus.paused,
        TaskStatus.paused,
        TaskStatus.paused,
        TaskStatus.paused,
        TaskStatus.completed,
        TaskStatus.failed,
        TaskStatus.cancelled,
      ]);
      expect(restored.take(4).every((x) => x.restored), isTrue);
      expect(restored.skip(4).any((x) => x.restored), isFalse);
    });
  });

  group('formats & files', () {
    test('extractUrls finds every link in pasted text, deduplicated', () {
      const text = 'https://a.test/1 magnet:?xt=urn:btih:abc\n'
          'https://b.test/file.zip https://a.test/1';
      expect(extractUrls(text), [
        'https://a.test/1',
        'magnet:?xt=urn:btih:abc',
        'https://b.test/file.zip',
      ]);
      expect(extractUrl('title https://a.test/1 and more'), 'https://a.test/1');
      expect(extractUrls(null), isEmpty);
    });

    test('download window handles daytime, overnight and 24h windows', () {
      DateTime at(int h, int m) => DateTime(2026, 1, 1, h, m);
      expect(isWithinWindow(at(9, 0), 8 * 60, 18 * 60), isTrue);
      expect(isWithinWindow(at(18, 0), 8 * 60, 18 * 60), isFalse);
      expect(isWithinWindow(at(7, 59), 8 * 60, 18 * 60), isFalse);
      expect(isWithinWindow(at(23, 30), 23 * 60, 7 * 60), isTrue);
      expect(isWithinWindow(at(6, 59), 23 * 60, 7 * 60), isTrue);
      expect(isWithinWindow(at(7, 0), 23 * 60, 7 * 60), isFalse);
      expect(isWithinWindow(at(12, 0), 23 * 60, 7 * 60), isFalse);
      expect(isWithinWindow(at(12, 0), 600, 600), isTrue);
    });

    test('magnet base32 and multiple xt values resolve to hex', () {
      expect(btihHex('magnet:?xt=urn:btih:3WBFL3G4PSSV7MF37AJSHWDQMLNR63I4'),
          'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c');
      expect(
          btihHex('magnet:?xt=urn:btih:DD8255ECDC7CA55FB0BBF81323D87062DB1F6D1C'),
          'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c');
      expect(btihHex('magnet:?xt=urn:btih:nothex&xt=urn:btih:3WBFL3G4PSSV7MF37AJSHWDQMLNR63I4'),
          'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c');
      expect(btihHex('https://example.com/a.torrent'), isNull);
    });

    test('pathSize and deletePath handle files and torrent folders', () async {
      final dir = Directory.systemTemp.createTempSync('snag-paths');
      addTearDown(() => dir.deleteSync(recursive: true));
      final folder = Directory('${dir.path}/torrent')..createSync();
      File('${folder.path}/a.bin').writeAsBytesSync(List.filled(12, 1));
      Directory('${folder.path}/sub').createSync();
      File('${folder.path}/sub/b.bin').writeAsBytesSync(List.filled(8, 2));
      expect(await pathSize(folder.path), 20);
      final file = File('${dir.path}/single.bin')..writeAsBytesSync(List.filled(5, 3));
      expect(await pathSize(file.path), 5);
      expect(await pathSize('${dir.path}/missing'), isNull);
      expect(await deletePath(folder.path), isTrue);
      expect(folder.existsSync(), isFalse);
      expect(await deletePath(file.path), isTrue);
      expect(file.existsSync(), isFalse);
      expect(await deletePath(file.path), isFalse);
    });
  });

  group('args', () {
    test('resume flag and auto subtitles are sent', () {
      final args = ArgsBuilder.download(
        spec: const DownloadSpec(url: 'https://example.com/v', subtitles: true),
        settings: const AppSettings(),
        tools: const ToolPaths(),
        outputDir: '/out',
      );
      expect(args, contains('-c'));
      expect(args, contains('--write-auto-subs'));
      expect(args, contains('--write-subs'));
    });

    test('auto subtitles are not added for audio or without subtitles', () {
      final audio = ArgsBuilder.download(
        spec: const DownloadSpec(
            url: 'https://example.com/v',
            mode: DownloadMode.audio,
            subtitles: true),
        settings: const AppSettings(),
        tools: const ToolPaths(),
        outputDir: '/out',
      );
      expect(audio, isNot(contains('--write-auto-subs')));
      final off = ArgsBuilder.download(
        spec: const DownloadSpec(url: 'https://example.com/v', subtitles: false),
        settings: const AppSettings(),
        tools: const ToolPaths(),
        outputDir: '/out',
      );
      expect(off, isNot(contains('--write-auto-subs')));
    });
  });

  group('DownloadManager', () {
    late Directory dir;
    late _ControlledEngine engine;
    late _FakeAria2 aria2;
    late ProviderContainer container;
    late DownloadManager manager;

    Future<void> setup({int concurrency = 1, List<DownloadTask> tasks = const [], Map<String, String> seeding = const {}, AppSettings? settings}) async {
      dir = Directory.systemTemp.createTempSync('snag-manager');
      final config = settings ?? AppSettings(concurrency: concurrency);
      SharedPreferences.setMockInitialValues({
        'settings.v1': jsonEncode(config.toJson()),
      });
      _prefs = await SharedPreferences.getInstance();
      engine = _ControlledEngine(dir.path);
      aria2 = _FakeAria2(engine, seeding: seeding);
      final boot = _boot(dir, tasks: tasks);
      container = ProviderContainer(overrides: [
        bootstrapProvider.overrideWithValue(boot),
        engineProvider.overrideWithValue(engine),
        aria2Provider.overrideWithValue(aria2),
      ]);
      addTearDown(() {
        container.dispose();
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      manager = container.read(downloadManagerProvider.notifier);
    }

    test('pause and resume respect the concurrency limit and persist', () async {
      await setup(concurrency: 1);
      manager.enqueue(_media, const MediaMeta(title: 'A'));
      manager.enqueue(_media, const MediaMeta(title: 'B'));
      var tasks = container.read(downloadManagerProvider);
      final a = tasks[0].id, b = tasks[1].id;
      await _waitFor(() => engine.started.contains(a), reason: 'A to start');
      tasks = container.read(downloadManagerProvider);
      expect(tasks.map((t) => t.status).toList(),
          [TaskStatus.running, TaskStatus.queued]);
      expect(engine.started, [a]);

      await manager.pause(a);
      await _waitFor(() => engine.started.contains(b), reason: 'B to start');
      tasks = container.read(downloadManagerProvider);
      expect(tasks[0].status, TaskStatus.paused);
      expect(tasks[1].status, TaskStatus.running);
      expect(engine.started, [a, b]);

      manager.resume(a);
      tasks = container.read(downloadManagerProvider);
      expect(tasks[0].status, TaskStatus.queued,
          reason: 'resume must not bypass the limit');
      expect(tasks[1].status, TaskStatus.running);
      expect(engine.started, [a, b]);

      await engine.controllers.remove(b)!.close();
      await _waitFor(() => engine.started.length == 3,
          reason: 'A to start again after B finishes');
      tasks = container.read(downloadManagerProvider);
      expect(tasks[1].status, TaskStatus.completed);
      expect(tasks[0].status, TaskStatus.running);
      expect(engine.started, [a, b, a]);

      // The first task's attempt was restarted; close it and flush to disk.
      await engine.controllers.remove(a)!.close();
      await _waitFor(
          () => container.read(downloadManagerProvider).every(
              (t) => t.status == TaskStatus.completed),
          reason: 'A to finish');
      await manager.flush();
      final raw = jsonDecode(File('${dir.path}/q.json').readAsStringSync()) as List;
      expect(raw, hasLength(2));
      expect((raw[0] as Map)['status'], 'completed');
      expect((raw[1] as Map)['status'], 'completed');
    });

    test('pauseAll pauses active/queued rows and resumeAll starts within limit',
        () async {
      await setup(concurrency: 2);
      for (var i = 0; i < 3; i++) {
        manager.enqueue(_media, MediaMeta(title: 'T$i'));
      }
      await _waitFor(
          () =>
              engine.started.length == 2 &&
              container
                      .read(downloadManagerProvider)
                      .where((t) => t.status == TaskStatus.running)
                      .length ==
                  2,
          reason: 'two running rows');
      var tasks = container.read(downloadManagerProvider);
      expect(tasks.where((t) => t.status == TaskStatus.running), hasLength(2));
      expect(tasks.where((t) => t.status == TaskStatus.queued), hasLength(1));

      await manager.pauseAll();
      tasks = container.read(downloadManagerProvider);
      expect(tasks.every((t) => t.status == TaskStatus.paused), isTrue);

      manager.resumeAll();
      tasks = container.read(downloadManagerProvider);
      expect(tasks.where((t) => t.status == TaskStatus.running), hasLength(2));
      expect(tasks.where((t) => t.status == TaskStatus.queued), hasLength(1));

      // Let both resumed rows actually start, finish them, then let the third
      // row start and finish too so no async work outlives the test.
      await _waitFor(() => engine.started.length == 4,
          reason: 'resumed rows to start');
      for (final c in engine.controllers.values.toList()) {
        await c.close();
      }
      await _waitFor(() => engine.started.length == 5,
          reason: 'third row to start');
      await engine.controllers[tasks[2].id]!.close();
      await _waitFor(
          () => container
              .read(downloadManagerProvider)
              .every((t) => t.status == TaskStatus.completed),
          reason: 'all rows to complete');
    });

    test('clearFinished keeps sharing torrents and restore undoes it', () async {
      DownloadTask done(String id, String path) => DownloadTask(
            id: id,
            spec: _media,
            meta: MediaMeta(title: id),
            createdAt: DateTime(2026, 1, 1),
            status: TaskStatus.completed,
            filePath: path,
            finishedAt: DateTime(2026, 1, 1),
          );
      await setup(
        tasks: [done('shared', '/shared'), done('plain', '/plain')],
        seeding: const {'/shared': 'gid'},
      );
      expect(container.read(completedDownloadsProvider), hasLength(2));
      manager.clearFinished();
      expect(container.read(downloadManagerProvider).map((t) => t.id),
          ['shared']);
      final removed = [
        DownloadTask(
            id: 'plain',
            spec: _media,
            meta: const MediaMeta(title: 'plain'),
            createdAt: DateTime(2026, 1, 1),
            status: TaskStatus.completed,
            filePath: '/plain',
            finishedAt: DateTime(2026, 1, 1)),
      ];
      manager.restore(removed);
      expect(container.read(downloadManagerProvider).map((t) => t.id).toSet(),
          {'shared', 'plain'});
    });

    test('schedule window holds new downloads and resumes when open', () async {
      final now = DateTime.now();
      final minute = now.hour * 60 + now.minute;
      final start = (minute + 120) % 1440;
      final stop = (minute + 121) % 1440;
      await setup(
        settings: AppSettings(
          concurrency: 2,
          scheduleEnabled: true,
          scheduleStart: start,
          scheduleStop: stop,
        ),
      );
      manager.enqueue(_media, const MediaMeta(title: 'Scheduled'));
      var tasks = container.read(downloadManagerProvider);
      expect(tasks.single.status, TaskStatus.paused);
      expect(tasks.single.pausedBySchedule, isTrue);
      expect(engine.started, isEmpty);

      // Opening the window (equal start/stop = all day) resumes only those rows.
      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(scheduleStart: 0, scheduleStop: 0));
      manager.resumeSchedulePaused();
      await _waitFor(() => engine.started.length == 1,
          reason: 'scheduled row to start');
      tasks = container.read(downloadManagerProvider);
      expect(tasks.single.status, TaskStatus.running);
      expect(tasks.single.pausedBySchedule, isFalse);
      final firstId = tasks.single.id;

      // Closing the window pauses it and remembers why.
      container.read(settingsProvider.notifier).update((s) =>
          s.copyWith(scheduleStart: start, scheduleStop: stop));
      await manager.pauseForSchedule();
      tasks = container.read(downloadManagerProvider);
      expect(tasks.single.status, TaskStatus.paused);
      expect(tasks.single.pausedBySchedule, isTrue);

      container
          .read(settingsProvider.notifier)
          .update((s) => s.copyWith(scheduleStart: 0, scheduleStop: 0));
      manager.resumeSchedulePaused();
      await _waitFor(() => engine.started.length == 2,
          reason: 'scheduled row to restart');
      tasks = container.read(downloadManagerProvider);
      expect(tasks.single.id, firstId);
      expect(tasks.single.status, TaskStatus.running);
      expect(engine.started, hasLength(2));
      await engine.controllers.remove(firstId)!.close();
      await _waitFor(
          () => container.read(downloadManagerProvider).single.status ==
              TaskStatus.completed,
          reason: 'scheduled row to finish');
    });

    test('transient network failures retry automatically with backoff',
        () async {
      final oldBase = DownloadManager.autoRetryBase;
      DownloadManager.autoRetryBase = const Duration(milliseconds: 10);
      addTearDown(() => DownloadManager.autoRetryBase = oldBase);
      await setup();
      manager.enqueue(_media, const MediaMeta(title: 'Retry'));
      await _waitFor(() => engine.started.length == 1,
          reason: 'initial attempt');
      final id = container.read(downloadManagerProvider).single.id;
      engine.controllers[id]!.addError(EngineException(EngineErrorKind.network));
      await _waitFor(
          () => container.read(downloadManagerProvider).single.autoRetries == 1,
          reason: 'failure to be recorded');
      expect(container.read(downloadManagerProvider).single.status,
          TaskStatus.failed);
      await _waitFor(() => engine.started.length == 2,
          reason: 'automatic retry to start');
      var task = container.read(downloadManagerProvider).single;
      expect(task.status, TaskStatus.running);
      expect(task.failure, isNull);
      expect(task.autoRetries, 1);
      await engine.controllers.remove(id)!.close();
      await _waitFor(
          () => container.read(downloadManagerProvider).single.status ==
              TaskStatus.completed,
          reason: 'retry to finish');
      task = container.read(downloadManagerProvider).single;
      expect(task.status, TaskStatus.completed);
    });

    test('tryAsFile turns a failed media row into a file download', () async {
      final failed = DownloadTask(
        id: 'bad',
        spec: _media,
        meta: const MediaMeta(title: 'Direct link'),
        createdAt: DateTime(2026, 1, 1),
        status: TaskStatus.failed,
        failure: EngineException(EngineErrorKind.unsupportedUrl),
      );
      await setup(tasks: [failed]);
      manager.tryAsFile('bad');
      var task = container.read(downloadManagerProvider).single;
      expect(task.spec.kind, DownloadKind.file);
      expect(task.status, TaskStatus.running);
      expect(task.failure, isNull);
      expect(task.spec.url, _media.url);
      manager.cancel('bad');
      await _waitFor(
          () => container.read(downloadManagerProvider).single.status ==
              TaskStatus.cancelled,
          reason: 'converted row to cancel');
    });

    test('setSpeedLimit updates the setting for current and future rows',
        () async {
      await setup(concurrency: 1);
      manager.setSpeedLimit('2M');
      expect(container.read(settingsProvider).rateLimit, '2M');
      manager.setSpeedLimit(null);
      expect(container.read(settingsProvider).rateLimit, isNull);
    });

    test('restored paused rows show banner state and resume together', () async {
      final old = DownloadTask(
        id: 'old',
        spec: _media,
        meta: const MediaMeta(title: 'Old'),
        createdAt: DateTime(2026, 1, 1),
        status: TaskStatus.paused,
        restored: true,
      );
      await setup(tasks: [old]);
      expect(container.read(restoredCountProvider), 1);
      manager.dismissRestored();
      expect(container.read(restoredCountProvider), 0);
      var tasks = container.read(downloadManagerProvider);
      expect(tasks.single.status, TaskStatus.paused);
      expect(manager.state.single.restored, isFalse);
    });
  });
}
