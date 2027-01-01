import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snag/data/json_store.dart';
import 'package:snag/data/providers.dart';
import 'package:snag/data/records.dart';
import 'package:snag/engine/aria2.dart';
import 'package:snag/engine/models.dart';
import 'package:snag/engine/ytdlp_engine.dart';
import 'package:snag/features/download_sheet/batch_sheet.dart';
import 'package:snag/features/downloads/downloads_screen.dart';
import 'package:snag/features/home/home_screen.dart';
import 'package:snag/features/queue/download_manager.dart';
import 'package:snag/l10n/l10n.dart';

class _NoEngine extends YtDlpEngine {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class _FakeAria2 extends Aria2 {
  _FakeAria2() : super(_NoEngine());
  final _seeding = ValueNotifier(const <String, String>{});
  @override
  ValueListenable<Map<String, String>> get seeding => _seeding;
}

class _FakeManager extends DownloadManager {
  _FakeManager(this.tasks);
  final List<DownloadTask> tasks;
  @override
  List<DownloadTask> build() => tasks;
}

class _RecordingManager extends DownloadManager {
  final enqueued = <DownloadSpec>[];
  @override
  List<DownloadTask> build() => const [];
  @override
  void enqueue(DownloadSpec spec, MediaMeta meta) => enqueued.add(spec);
  @override
  void enqueueAll(List<(DownloadSpec, MediaMeta)> items) {
    for (final (spec, _) in items) {
      enqueued.add(spec);
    }
  }
}

late SharedPreferences _prefs;

Future<Bootstrap> _bootstrap(Directory dir, {List<DownloadTask> tasks = const []}) async {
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

final _now = DateTime(2026, 1, 2, 10);

final _tasks = [
  DownloadTask(
    id: 'alpha',
    spec: const DownloadSpec(url: 'https://youtu.be/a'),
    meta: const MediaMeta(title: 'Alpha Video'),
    createdAt: _now,
    status: TaskStatus.running,
    progress: const ProgressUpdate(
        status: 'downloading', downloaded: 50, total: 100, speed: 1024, eta: 30),
  ),
  DownloadTask(
    id: 'beta',
    spec: const DownloadSpec(
        url: 'https://example.com/beta.zip', kind: DownloadKind.file),
    meta: const MediaMeta(title: 'Beta Done', uploader: 'example.com'),
    createdAt: _now.subtract(const Duration(minutes: 1)),
    status: TaskStatus.completed,
    filePath: '/tmp/beta.zip',
    fileSize: 1024,
    finishedAt: _now.subtract(const Duration(minutes: 1)),
  ),
  DownloadTask(
    id: 'gamma',
    spec: const DownloadSpec(url: 'https://example.com/g'),
    meta: const MediaMeta(title: 'Gamma Failed'),
    createdAt: _now.subtract(const Duration(minutes: 2)),
    status: TaskStatus.failed,
    failure: EngineException(EngineErrorKind.botCheck),
  ),
  DownloadTask(
    id: 'delta',
    spec: const DownloadSpec(
        url: 'https://example.com/d.iso', kind: DownloadKind.file),
    meta: const MediaMeta(title: 'Delta Paused'),
    createdAt: _now.subtract(const Duration(minutes: 3)),
    status: TaskStatus.paused,
    progress: const ProgressUpdate(
        status: 'downloading', downloaded: 25, total: 100),
  ),
];

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    _prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('snag-widget');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  testWidgets('wide Downloads table shows statuses and filters', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = await _bootstrap(dir);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        aria2Provider.overrideWithValue(_FakeAria2()),
        downloadManagerProvider.overrideWith(() => _FakeManager(_tasks)),
      ],
      child: _app(const DownloadsScreen()),
    ));
    await tester.pump();

    expect(find.text('Downloads'), findsOneWidget);
    expect(find.text('File'), findsWidgets);
    expect(find.text('Progress'), findsOneWidget);
    expect(find.text('Status'), findsOneWidget);
    expect(find.text('Time left'), findsOneWidget);
    expect(find.text('Alpha Video'), findsOneWidget);
    expect(find.text('Beta Done'), findsOneWidget);
    expect(find.text('Gamma Failed'), findsOneWidget);
    expect(find.text('Downloading'), findsWidgets); // chip + badge
    expect(find.text('Downloaded'), findsWidgets);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Downloaded'));
    await tester.pump();
    expect(find.text('Beta Done'), findsOneWidget);
    expect(find.text('Alpha Video'), findsNothing);
    expect(find.text('Gamma Failed'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
    await tester.pump();
    expect(find.text('Alpha Video'), findsOneWidget);
  });

  testWidgets('checkbox selection shows contextual bulk actions', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = await _bootstrap(dir);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        aria2Provider.overrideWithValue(_FakeAria2()),
        downloadManagerProvider.overrideWith(() => _FakeManager(_tasks)),
      ],
      child: _app(const DownloadsScreen()),
    ));
    await tester.pump();

    // Rows sort as Alpha (running), Delta (paused), Gamma (failed), Beta
    // (completed); the first checkbox is the select-all header.
    final rowCheckboxes = find.byType(Checkbox);
    expect(rowCheckboxes, findsNWidgets(5));
    await tester.tap(rowCheckboxes.at(4)); // Beta
    await tester.pump();

    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Delete files'), findsOneWidget);
    expect(find.text('Remove from list'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pump();
    expect(find.text('Downloads'), findsOneWidget);
    expect(find.text('1 selected'), findsNothing);
  });

  testWidgets('phone long-press enters selection mode', (tester) async {
    tester.view.physicalSize = const Size(412, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = await _bootstrap(dir);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        aria2Provider.overrideWithValue(_FakeAria2()),
        downloadManagerProvider.overrideWith(() => _FakeManager(_tasks)),
      ],
      child: _app(const DownloadsScreen()),
    ));
    await tester.pump();
    expect(find.byType(Checkbox), findsNothing);
    await tester.longPress(find.text('Alpha Video'));
    await tester.pump();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byType(Checkbox), findsWidgets);
  });

  testWidgets('BatchSheet classifies links and selects all or none',
      (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boot = await _bootstrap(dir);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        downloadManagerProvider.overrideWith(() => _FakeManager(const [])),
      ],
      child: _app(const Scaffold(
        body: BatchSheet(urls: [
          'https://example.com/a.zip',
          'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c',
          'https://youtu.be/abc',
        ]),
      )),
    ));
    await tester.pump();
    expect(find.text('3 links found'), findsOneWidget);
    expect(find.text('Download 3 items'), findsOneWidget);
    await tester.tap(find.text('Select none'));
    await tester.pump();
    expect(find.text('Select something to download'), findsOneWidget);
    await tester.tap(find.text('Select all'));
    await tester.pump();
    expect(find.text('Download 3 items'), findsOneWidget);
  });

  testWidgets('Home quick-download routes magnets and files straight to aria2',
      (tester) async {
    final boot = await _bootstrap(dir);
    final container = ProviderContainer(overrides: [
      bootstrapProvider.overrideWithValue(boot),
      downloadManagerProvider.overrideWith(_RecordingManager.new),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: _app(const HomeScreen()),
    ));
    await tester.pump();

    await tester.enterText(find.byType(TextField),
        'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Test');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.bolt_rounded));
    await tester.pump();
    var recorder =
        container.read(downloadManagerProvider.notifier) as _RecordingManager;
    expect(recorder.enqueued, hasLength(1));
    expect(recorder.enqueued.single.kind, DownloadKind.file);
    expect(recorder.enqueued.single.url, startsWith('magnet:'));

    await tester.enterText(find.byType(TextField), 'https://example.com/file.zip');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.bolt_rounded));
    await tester.pump();
    recorder =
        container.read(downloadManagerProvider.notifier) as _RecordingManager;
    expect(recorder.enqueued, hasLength(2));
    expect(recorder.enqueued.last.kind, DownloadKind.file);
  });

  testWidgets('Home multi-link input opens the batch sheet', (tester) async {
    final boot = await _bootstrap(dir);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        bootstrapProvider.overrideWithValue(boot),
        downloadManagerProvider.overrideWith(_RecordingManager.new),
      ],
      child: _app(const HomeScreen()),
    ));
    await tester.pump();
    await tester.enterText(
        find.byType(TextField),
        'https://example.com/a.zip\n'
        'https://youtu.be/abc');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Snag'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('2 links found'), findsOneWidget);
  });
}
