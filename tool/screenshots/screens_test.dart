// ignore_for_file: invalid_use_of_visible_for_testing_member
// Renders every screen with real fonts and fake data into PNGs, for design
// review and the README:
//
//   flutter test tool/screenshots --update-goldens
//
// Output lands in tool/screenshots/goldens/.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snag/core/theme/theme.dart';
import 'package:snag/core/update_checker.dart';
import 'package:snag/data/json_store.dart';
import 'package:snag/data/providers.dart';
import 'package:snag/data/records.dart';
import 'package:snag/data/settings.dart';
import 'package:snag/engine/args_builder.dart';
import 'package:snag/engine/aria2.dart';
import 'package:snag/engine/binary_manager.dart';
import 'package:snag/engine/models.dart';
import 'package:snag/engine/ytdlp_engine.dart';
import 'package:snag/engine/file_probe.dart';
import 'package:snag/features/download_sheet/batch_sheet.dart';
import 'package:snag/features/download_sheet/download_sheet.dart';
import 'package:snag/features/download_sheet/file_sheet.dart';
import 'package:snag/features/queue/download_manager.dart';
import 'package:snag/features/settings/app_update_card.dart';
import 'package:snag/features/settings/browser_bridge_card.dart';
import 'package:snag/features/settings/support_card.dart';
import 'package:snag/features/setup/components_controller.dart';
import 'package:snag/features/setup/setup_screen.dart';
import 'package:snag/l10n/l10n.dart';
import 'package:snag/shell.dart';

class FakeEngine extends YtDlpEngine {
  @override
  bool get allowsBrowserCookies => true;
  @override
  Future<ToolPaths> toolPaths(AppSettings settings) async => const ToolPaths();
  @override
  Future<String> defaultDownloadDir() async => '/home/you/Downloads/Snag';
  @override
  Future<String> runToString(List<String> args, AppSettings settings) async => '{}';
  @override
  Stream<String> runLines(List<String> a, AppSettings s, String id) =>
      const Stream.empty();
  @override
  Future<void> cancel(String taskId) async {}
  @override
  Future<void> startAria2(List<String> args, AppSettings settings) async {}
  @override
  Future<String?> version(AppSettings settings) async => '2026.09.30';
  @override
  Future<UpdateResult> update(AppSettings settings) async =>
      const UpdateResult(changed: true, version: '2026.09.30');
}

/// A torrent whose file list is already read.
class FakeAria2 extends Aria2 {
  FakeAria2() : super(FakeEngine());
  @override
  Future<List<TorrentFile>> torrentFiles(String url, AppSettings s) async => [
        (index: 1, path: 'Big Buck Bunny.mp4', size: 263 * 1024 * 1024),
        (index: 2, path: 'Big Buck Bunny.en.srt', size: 140 * 1024),
        (index: 3, path: 'Extras/Making of.mp4', size: 412 * 1024 * 1024),
        (index: 4, path: 'Extras/Poster.jpg', size: 2 * 1024 * 1024),
      ];
  @override
  Future<void> stopFiles(String url, AppSettings s) async {}
  @override
  ValueListenable<Map<String, String>> get seeding =>
      ValueNotifier(const {'/z.mp4': 'gid'});
  @override
  Future<TransferStats?> stats({String? taskId, String? path}) async =>
      switch (taskId) {
        'tt' => torrentStats,
        't6' => directStats,
        _ => null,
      };
}

/// A piece map with a few fronts moving, like aria2's split ranges.
List<bool> fronts(int count, List<(int, int)> runs) => List.generate(
    count, (i) => runs.any((r) => i >= r.$1 && i < r.$2));

final directStats = TransferStats(
  total: 754 * 1024 * 1024,
  done: 412 * 1024 * 1024,
  uploaded: 0,
  down: 9 * 1024 * 1024,
  up: 0,
  connections: 8,
  pieceLength: 1024 * 1024,
  pieces: fronts(754, [(0, 120), (188, 260), (377, 470), (565, 640)]),
  links: [
    for (final (i, kb) in [2300, 1900, 1400, 1200, 900, 700, 400, 200].indexed)
      (label: 'mirror${i % 3 + 1}.debian.org', down: kb * 1024, up: 0,
          progress: null),
  ],
);

final torrentStats = TransferStats(
  total: 677 * 1024 * 1024,
  done: 402 * 1024 * 1024,
  uploaded: 131 * 1024 * 1024,
  down: 4.2 * 1024 * 1024 ~/ 1,
  up: 610 * 1024,
  connections: 23,
  seeders: 9,
  pieceLength: 512 * 1024,
  pieces: [for (var i = 0; i < 1354; i++) (i * 7919) % 100 < 59],
  infoHash: 'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c',
  created: DateTime(2024, 3, 2),
  comment: 'Big Buck Bunny, Blender Foundation',
  files: [
    (path: 'Big Buck Bunny.mp4', length: 263 * 1024 * 1024, done: 263 * 1024 * 1024),
    (path: 'Big Buck Bunny.en.srt', length: 140 * 1024, done: 140 * 1024),
    (path: 'Extras/Making of.mp4', length: 412 * 1024 * 1024, done: 139 * 1024 * 1024),
  ],
  links: [
    (label: '185.21.216.143', down: 1600 * 1024, up: 120 * 1024, progress: 1.0),
    (label: '94.130.12.7', down: 1100 * 1024, up: 300 * 1024, progress: 1.0),
    (label: '2a01:4f8:c17::1', down: 800 * 1024, up: 90 * 1024, progress: 0.71),
    (label: '73.42.188.20', down: 420 * 1024, up: 60 * 1024, progress: 0.38),
    (label: '151.80.3.99', down: 0, up: 40 * 1024, progress: 0.12),
  ],
);

final detailTasks = [
  DownloadTask(
    id: 'tt',
    spec: const DownloadSpec(
        url: 'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c',
        kind: DownloadKind.file),
    meta: const MediaMeta(title: 'Big Buck Bunny'),
    createdAt: now,
    status: TaskStatus.running,
    progress: const ProgressUpdate(
        status: 'downloading', downloaded: 402 * 1024 * 1024,
        total: 677 * 1024 * 1024),
  ),
  tasks.firstWhere((t) => t.id == 't6'),
];

class FakeQueue extends DownloadManager {
  FakeQueue(this.tasks);
  final List<DownloadTask> tasks;
  @override
  List<DownloadTask> build() => tasks;
}

class FakeComponents extends ComponentsController {
  FakeComponents(this.states);
  final Map<Component, ComponentState> states;
  @override
  Map<Component, ComponentState> build() => states;
}

class TabAt extends TabNotifier {
  TabAt(this.tab);
  final AppTab tab;
  @override
  AppTab build() => tab;
}

final now = DateTime.now();

final history = [
  DownloadTask(
    id: 'h1',
    spec: const DownloadSpec(url: 'https://youtu.be/a', quality: VideoQuality.p1080),
    meta: const MediaMeta(
        title: 'Building a tiny synthesizer from scratch, part 3: filters',
        uploader: 'Signal Path',
        duration: 1342),
    createdAt: now.subtract(const Duration(minutes: 12)),
    status: TaskStatus.completed,
    finishedAt: now.subtract(const Duration(minutes: 12)),
    filePath: '/x.mp4',
    fileSize: 412 * 1024 * 1024,
  ),
  DownloadTask(
    id: 'h2',
    spec: const DownloadSpec(
        url: 'https://soundcloud.com/x',
        mode: DownloadMode.audio,
        audioFormat: AudioFormat.mp3),
    meta: const MediaMeta(
        title: 'Late night lo-fi session (live)', uploader: 'Mellow Rooms',
        duration: 3721),
    createdAt: now.subtract(const Duration(hours: 3)),
    status: TaskStatus.completed,
    finishedAt: now.subtract(const Duration(hours: 3)),
    filePath: '/y.mp3',
    fileSize: 88 * 1024 * 1024,
  ),
  DownloadTask(
    id: 'h3',
    spec: const DownloadSpec(url: 'https://vimeo.com/1'),
    meta: const MediaMeta(
        title: 'Aerial footage of the northern coast at golden hour',
        uploader: 'Wide Open Studio',
        duration: 245),
    createdAt: now.subtract(const Duration(days: 1, hours: 2)),
    status: TaskStatus.completed,
    finishedAt: now.subtract(const Duration(days: 1, hours: 2)),
    filePath: '/z.mp4',
    fileSize: 156 * 1024 * 1024,
  ),
];

final tasks = [
  DownloadTask(
    id: 't1',
    spec: const DownloadSpec(url: 'https://youtu.be/1', quality: VideoQuality.p1080),
    meta: const MediaMeta(
        title: 'The surprisingly deep history of the paperclip', duration: 912),
    createdAt: now,
    status: TaskStatus.running,
    progress: const ProgressUpdate(
        status: 'downloading',
        downloaded: 182 * 1024 * 1024,
        total: 301 * 1024 * 1024,
        speed: 6.4 * 1024 * 1024,
        eta: 19),
  ),
  DownloadTask(
    id: 't2',
    spec: const DownloadSpec(url: 'https://youtu.be/2'),
    meta: const MediaMeta(title: 'Conference keynote 2026, full talk', duration: 3410),
    createdAt: now,
    status: TaskStatus.processing,
    stage: 'Merging video and audio',
  ),
  DownloadTask(
    id: 't6',
    spec: const DownloadSpec(
        url: 'https://cdimage.debian.org/debian-13.1.0-amd64-netinst.iso',
        kind: DownloadKind.file),
    meta: const MediaMeta(
        title: 'debian-13.1.0-amd64-netinst.iso', uploader: 'cdimage.debian.org'),
    createdAt: now,
    status: TaskStatus.paused,
    progress: const ProgressUpdate(
        status: 'downloading', downloaded: 412 * 1024 * 1024, total: 754 * 1024 * 1024),
  ),
  DownloadTask(
    id: 't3',
    spec: const DownloadSpec(
        url: 'https://youtu.be/3',
        mode: DownloadMode.audio,
        audioFormat: AudioFormat.opus),
    meta: const MediaMeta(title: 'Rainy cafe ambience, 3 hours'),
    createdAt: now,
  ),
  DownloadTask(
    id: 't4',
    spec: const DownloadSpec(url: 'https://youtu.be/4'),
    meta: const MediaMeta(title: 'How bridges stand up', duration: 640),
    createdAt: now,
    status: TaskStatus.failed,
    failure: EngineException(EngineErrorKind.botCheck),
  ),
  DownloadTask(
    id: 't5',
    spec: const DownloadSpec(url: 'https://youtu.be/5'),
    meta: const MediaMeta(title: 'Ten minute pasta, no shortcuts', duration: 602),
    createdAt: now,
    status: TaskStatus.completed,
    filePath: '/p.mp4',
  ),
];

final sampleInfo = MediaInfo(
  url: 'https://www.youtube.com/watch?v=abc',
  title: 'Building a tiny synthesizer from scratch, part 3: filters and envelopes',
  uploader: 'Signal Path',
  duration: 1342,
  extractor: 'Youtube',
  subtitleLangs: const ['de', 'en', 'es', 'fa', 'fr', 'ja'],
  formats: const [
    MediaFormat(id: '313', ext: 'webm', height: 2160, vcodec: 'vp9', acodec: 'none'),
    MediaFormat(id: '137', ext: 'mp4', height: 1080, vcodec: 'avc1', acodec: 'none'),
    MediaFormat(id: '140', ext: 'm4a', vcodec: 'none', acodec: 'mp4a', abr: 129),
  ],
);

Future<void> loadFonts() async {
  final sdk = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final figtree = FontLoader('Figtree');
  final vazir = FontLoader('Vazirmatn');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    figtree.addFont(rootBundle.load('assets/fonts/Figtree-$w.ttf'));
    vazir.addFont(rootBundle.load('assets/fonts/Vazirmatn-$w.ttf'));
  }
  await figtree.load();
  await vazir.load();
  // Real devices resolve 'monospace' themselves; the test renderer does not.
  const mono = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';
  if (File(mono).existsSync()) {
    await (FontLoader('monospace')
          ..addFont(Future.value(
              ByteData.sublistView(File(mono).readAsBytesSync()))))
        .load();
  }
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
        .readAsBytesSync())));
  await icons.load();
}

Future<Bootstrap> bootstrap({bool withHistory = true}) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('snag-shots');
  return Bootstrap(
    prefs: await SharedPreferences.getInstance(),
    taskStore: JsonListStore.at(File('${dir.path}/q.json'),
        decode: DownloadTask.fromJson, encode: (t) => t.toJson()),
    tasks: withHistory ? history : const [],
    templateStore: JsonListStore.at(File('${dir.path}/t.json'),
        decode: CommandTemplate.fromJson, encode: (t) => t.toJson()),
    templates: CommandTemplate.defaults,
    systemAccent: null,
  );
}

const readyComponents = {
  Component.ytDlp: ComponentState(
      status: ComponentStatus(Component.ytDlp, ComponentSource.managed,
          version: '2026.09.30')),
  Component.ffmpeg: ComponentState(
      status: ComponentStatus(Component.ffmpeg, ComponentSource.system,
          version: '8.0.1')),
  Component.deno: ComponentState(
      busy: true, progress: 0.62, stage: InstallStage.downloading,
      status: ComponentStatus(Component.deno, ComponentSource.missing)),
};

Future<void> shoot(
  WidgetTester tester,
  String name,
  Widget home, {
  required Size size,
  double dpr = 1.5,
  Brightness brightness = Brightness.light,
  List overrides = const [],
  bool withHistory = true,
  String? settingsJson,
  AppUpdate? appUpdate,
  Locale locale = const Locale('en'),
  Future<void> Function(WidgetTester)? before,
}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  final boot = await tester.runAsync(() => bootstrap(withHistory: withHistory));
  if (settingsJson != null) {
    await boot!.prefs.setString('settings.v1', settingsJson);
  }
  final seed = const Color(0xFF6750A4);
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      bootstrapProvider.overrideWithValue(boot!),
      engineProvider.overrideWithValue(FakeEngine()),
      componentsProvider.overrideWith(() => FakeComponents(readyComponents)),
      appUpdateProvider.overrideWith((_) async =>
          appUpdate ??
          const AppUpdate(
              current: '0.3.0',
              latest: '0.3.0',
              url: 'https://github.com/SalehTZ/snag/releases/latest')),
      ...overrides,
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.build(AppTheme.schemeFromSeed(seed, brightness),
          cursive: isCursiveScript(locale)),
      home: home,
    ),
  ));
  if (before != null) await before(tester);
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
}

void main() {
  const desktop = Size(1200, 800);
  const phone = Size(412, 892);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        return {'text': 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'};
      }
      return null;
    });
  });

  for (final b in Brightness.values) {
    final tag = b.name;
    testWidgets('home $tag', (t) async {
      await shoot(t, 'home_desktop_$tag', const AppShell(), size: desktop, brightness: b);
      await shoot(t, 'home_phone_$tag', const AppShell(), size: phone, dpr: 2.5, brightness: b);
    });

    testWidgets('home support $tag', (t) async {
      await shoot(t, 'home_support_phone_$tag', const AppShell(),
          size: phone, dpr: 2.5, brightness: b,
          overrides: [
            downloadManagerProvider
                .overrideWith(() => FakeQueue([...history, ...history]))
          ]);
    });

    testWidgets('queue $tag', (t) async {
      final o = [
        tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
        downloadManagerProvider.overrideWith(() => FakeQueue(tasks)),
      ];
      await shoot(t, 'queue_desktop_$tag', const AppShell(), size: desktop, brightness: b, overrides: o);
      await shoot(t, 'queue_phone_$tag', const AppShell(), size: phone, dpr: 2.5, brightness: b, overrides: o);
    });

    testWidgets('library $tag', (t) async {
      final o = [
        tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
        aria2Provider.overrideWithValue(FakeAria2()),
      ];
      await shoot(t, 'library_desktop_$tag', const AppShell(), size: desktop, brightness: b, overrides: o);
      await shoot(t, 'library_empty_phone_$tag', const AppShell(),
          size: phone, dpr: 2.5, brightness: b, overrides: o, withHistory: false);
    });

    testWidgets('settings $tag', (t) async {
      final o = [tabProvider.overrideWith(() => TabAt(AppTab.settings))];
      await shoot(t, 'settings_desktop_$tag', const AppShell(), size: const Size(1200, 1600), brightness: b, overrides: o);
    });

    testWidgets('sheet $tag', (t) async {
      await shoot(
        t,
        'sheet_phone_$tag',
        Scaffold(body: DownloadSheet(info: sampleInfo)),
        size: phone,
        dpr: 2.5,
        brightness: b,
      );
    });

    testWidgets('file sheet $tag', (t) async {
      await shoot(
        t,
        'file_sheet_phone_$tag',
        const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: FileSheet(
              file: RemoteFile(
                url: 'https://github.com/SalehTZ/snag/releases/download/v0.1.0/snag-android.apk',
                name: 'snag-android.apk',
                size: 61 * 1024 * 1024,
              ),
            ),
          ),
        ),
        size: phone,
        dpr: 2.5,
        brightness: b,
      );
    });

    testWidgets('torrent sheet $tag', (t) async {
      await shoot(
        t,
        'torrent_sheet_phone_$tag',
        const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: FileSheet(
              file: RemoteFile(
                url: 'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c',
                name: 'Big Buck Bunny',
              ),
            ),
          ),
        ),
        size: phone,
        dpr: 2.5,
        brightness: b,
        overrides: [aria2Provider.overrideWithValue(FakeAria2())],
      );
    });

    for (final (name, title) in [
      ('torrent', 'Big Buck Bunny'),
      ('file', 'debian-13.1.0-amd64-netinst.iso'),
    ]) {
      testWidgets('$name details $tag', (t) async {
        await shoot(t, '${name}_details_phone_$tag', const AppShell(),
            size: const Size(412, 1400), dpr: 2, brightness: b,
            overrides: [
              tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
              downloadManagerProvider.overrideWith(() => FakeQueue(detailTasks)),
              aria2Provider.overrideWithValue(FakeAria2()),
            ],
            before: (t) async {
              await t.pump();
              await t.tap(find.text(title).first);
            });
      });
    }

    testWidgets('setup $tag', (t) async {
      await shoot(t, 'setup_desktop_$tag', const SetupScreen(), size: desktop, brightness: b);
    });

    testWidgets('batch sheet $tag', (t) async {
      await shoot(
        t,
        'batch_sheet_phone_$tag',
        const Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 740,
              child: BatchSheet(urls: [
                'https://youtu.be/abc123',
                'https://example.com/archive.zip',
                'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny',
              ]),
            ),
          ),
        ),
        size: phone,
        dpr: 2.5,
        brightness: b,
      );
    });
  }

  testWidgets('downloads restored banner & side pane light', (t) async {
    final restored = [
      tasks[0],
      tasks[2].copyWith(restored: true),
      tasks[4],
      tasks[5],
    ];
    await shoot(
      t,
      'downloads_restored_desktop_light',
      const AppShell(),
      size: const Size(1340, 800),
      overrides: [
        tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
        downloadManagerProvider.overrideWith(() => FakeQueue(restored)),
      ],
      before: (t) async {
        await t.pump();
        await t.tap(find.text('The surprisingly deep history of the paperclip'));
      },
    );
  });

  testWidgets('settings new cards light', (t) async {
    await shoot(
      t,
      'settings_new_cards_phone_light',
      Scaffold(
        body: ListView(
          padding: const EdgeInsets.symmetric(vertical: 16),
          children: const [
            BrowserBridgeCard(),
            Divider(height: 24),
            AppUpdateCard(),
          ],
        ),
      ),
      size: const Size(412, 620),
      dpr: 2.5,
      settingsJson:
          '{"browserBridgeEnabled":true,"browserBridgeToken":"a1b2c3d4e5f60718293a4b5c6d7e8f90","scheduleEnabled":true,"scheduleStart":120,"scheduleStop":420}',
      appUpdate: const AppUpdate(
          current: '0.3.0',
          latest: '0.4.0',
          url: 'https://github.com/SalehTZ/snag/releases/latest'),
    );
  });

  // Persian: right-to-left layout, Vazirmatn, Persian digits, Jalali dates.
  const fa = Locale('fa');
  testWidgets('farsi', (t) async {
    await shoot(t, 'fa_home_phone', const AppShell(),
        size: phone, dpr: 2.5, locale: fa);
    await shoot(t, 'fa_home_desktop_dark', const AppShell(),
        size: desktop, brightness: Brightness.dark, locale: fa);
    await shoot(t, 'fa_queue_phone', const AppShell(),
        size: phone, dpr: 2.5, locale: fa, overrides: [
      tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
      downloadManagerProvider.overrideWith(() => FakeQueue(tasks)),
    ]);
    await shoot(t, 'fa_torrent_details_phone', const AppShell(),
        size: const Size(412, 1400), dpr: 2, locale: fa, overrides: [
      tabProvider.overrideWith(() => TabAt(AppTab.downloads)),
      downloadManagerProvider.overrideWith(() => FakeQueue(detailTasks)),
      aria2Provider.overrideWithValue(FakeAria2()),
    ], before: (t) async {
      await t.pump();
      await t.tap(find.text('Big Buck Bunny').first);
    });
    await shoot(t, 'fa_library_phone', const AppShell(),
        size: phone, dpr: 2.5, locale: fa,
        overrides: [tabProvider.overrideWith(() => TabAt(AppTab.downloads))]);
    await shoot(t, 'fa_sheet_phone', Scaffold(body: DownloadSheet(info: sampleInfo)),
        size: phone, dpr: 2.5, locale: fa);
    await shoot(t, 'fa_settings_phone', const AppShell(),
        size: const Size(412, 1800), dpr: 2, locale: fa,
        overrides: [tabProvider.overrideWith(() => TabAt(AppTab.settings))]);
    await shoot(t, 'fa_setup_desktop', const SetupScreen(),
        size: desktop, locale: fa);
    await shoot(
      t,
      'fa_batch_sheet_phone',
      const Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: 640,
            child: BatchSheet(urls: [
              'https://youtu.be/abc123',
              'https://example.com/archive.zip',
              'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Big+Buck+Bunny',
            ]),
          ),
        ),
      ),
      size: phone,
      dpr: 2.5,
      locale: fa,
    );
  });

  for (final locale in const [Locale('en'), Locale('fa')]) {
    testWidgets('crypto sheet ${locale.languageCode}', (t) async {
      await shoot(
        t,
        'crypto_sheet_phone_${locale.languageCode}',
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showCryptoSheet(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        size: const Size(412, 892),
        dpr: 2.5,
        locale: locale,
        before: (t) async {
          await t.tap(find.text('open'));
        },
      );
    });
  }
}

