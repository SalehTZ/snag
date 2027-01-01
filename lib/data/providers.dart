import 'dart:convert';
import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/automation_api.dart';
import '../core/browser_bridge.dart';
import '../core/update_checker.dart';
import '../engine/android_engine.dart';
import '../engine/aria2.dart';
import '../engine/binary_manager.dart';
import '../engine/desktop_engine.dart';
import '../engine/ytdlp_engine.dart';
import 'json_store.dart';
import 'records.dart';
import 'settings.dart';

/// Everything loaded from disk before the first frame, so the UI never
/// flashes an empty downloads list or default theme.
class Bootstrap {
  Bootstrap({
    required this.prefs,
    required this.taskStore,
    required this.tasks,
    required this.templateStore,
    required this.templates,
    this.systemAccent,
  });

  final SharedPreferences prefs;
  final JsonListStore<DownloadTask> taskStore;
  final List<DownloadTask> tasks;
  final JsonListStore<CommandTemplate> templateStore;
  final List<CommandTemplate> templates;

  /// Wallpaper (Android 12+) or OS accent (desktop) color, if any.
  final Color? systemAccent;

  static const _historyMigratedKey = 'historyMigrated';

  static Future<Bootstrap> load() async {
    final prefs = await SharedPreferences.getInstance();
    final taskStore = await JsonListStore.open<DownloadTask>(
      'downloads',
      decode: DownloadTask.fromJson,
      encode: (t) => t.toJson(),
    );
    final templateStore = await JsonListStore.open<CommandTemplate>(
        'templates',
        decode: CommandTemplate.fromJson,
        encode: (t) => t.toJson());
    var tasks = await taskStore.load();

    // One-time import of the old Library history into the unified Downloads
    // list. Remember that it happened so deleted rows never come back.
    if (!(prefs.getBool(_historyMigratedKey) ?? false)) {
      final historyStore = await JsonListStore.open<HistoryItem>('history',
          decode: HistoryItem.fromJson, encode: (h) => h.toJson());
      final legacy = await historyStore.load();
      final known = {for (final t in tasks) t.id};
      final imported = <DownloadTask>[
        for (final h in legacy)
          if (known.add(h.id))
            DownloadTask(
              id: h.id,
              spec: h.spec,
              meta: h.meta,
              createdAt: h.finishedAt,
              status: TaskStatus.completed,
              filePath: h.filePath,
              finishedAt: h.finishedAt,
              fileSize: h.fileSize,
            ),
      ];
      if (imported.isNotEmpty) {
        tasks = [...tasks, ...imported];
        taskStore.save(tasks);
        await taskStore.flush();
      }
      await prefs.setBool(_historyMigratedKey, true);
    }

    var templates = await templateStore.load();
    if (templates.isEmpty && !prefs.containsKey(_templatesSeededKey)) {
      templates = [...CommandTemplate.defaults];
      templateStore.save(templates);
      await prefs.setBool(_templatesSeededKey, true);
    }
    final restored = restorePausedTasks(tasks);
    if (tasks.any((t) => t.isActive)) {
      taskStore.save(restored);
      await taskStore.flush();
    }
    return Bootstrap(
      systemAccent: await _systemAccent(),
      prefs: prefs,
      taskStore: taskStore,
      tasks: restored,
      templateStore: templateStore,
      templates: templates,
    );
  }

  static const _templatesSeededKey = 'templatesSeeded';

  static Future<Color?> _systemAccent() async {
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (palette != null) return Color(palette.primary.get(40));
      return await DynamicColorPlugin.getAccentColor();
    } catch (_) {
      return null;
    }
  }
}

/// Rows that were still active when the app last closed become paused; nothing
/// starts by itself on launch. Finished rows are left as they were.
List<DownloadTask> restorePausedTasks(Iterable<DownloadTask> tasks) => [
      for (final t in tasks)
        if (t.isActive)
          t.copyWith(
            status: TaskStatus.paused,
            stage: () => null,
            restored: true,
            pausedBySchedule: false,
          )
        else
          t,
    ];

final bootstrapProvider =
    Provider<Bootstrap>((ref) => throw UnimplementedError('override in main'));

// ------------------------------------------------------------------ settings

class SettingsNotifier extends Notifier<AppSettings> {
  static const _key = 'settings.v1';

  @override
  AppSettings build() {
    final raw = ref.read(bootstrapProvider).prefs.getString(_key);
    if (raw == null) return const AppSettings();
    try {
      return AppSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } catch (_) {
      return const AppSettings();
    }
  }

  void update(AppSettings Function(AppSettings s) change) {
    state = change(state);
    ref.read(bootstrapProvider).prefs.setString(_key, jsonEncode(state.toJson()));
  }
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

// ------------------------------------------------------------------ engine

final isDesktop = Platform.isLinux || Platform.isWindows || Platform.isMacOS;

final binaryManagerProvider = Provider<BinaryManager>((ref) => BinaryManager());

final engineProvider = Provider<YtDlpEngine>((ref) {
  if (Platform.isAndroid) return AndroidEngine();
  return DesktopEngine(ref.watch(binaryManagerProvider));
});

final aria2Provider = Provider<Aria2>((ref) {
  final aria2 = Aria2(ref.watch(engineProvider));
  // Turning "Keep sharing" off stops what is sharing now, not just later.
  ref.listen(settingsProvider.select((s) => s.seedHours), (_, hours) {
    if (hours == 0) aria2.stopAllSharing();
  });
  return aria2;
});

final browserBridgeProvider = Provider<BrowserBridge>((ref) {
  final bridge = BrowserBridge();
  ref.onDispose(() {
    bridge.stop();
  });
  return bridge;
});

final automationApiProvider = Provider<AutomationApi>((ref) {
  final api = AutomationApi();
  ref.onDispose(() {
    api.stop();
  });
  return api;
});

// ------------------------------------------------------------------ templates

class TemplatesNotifier extends Notifier<List<CommandTemplate>> {
  @override
  List<CommandTemplate> build() => ref.read(bootstrapProvider).templates;

  void _commit(List<CommandTemplate> items) {
    state = items;
    ref.read(bootstrapProvider).templateStore.save(items);
  }

  void upsert(CommandTemplate t) {
    final exists = state.any((e) => e.id == t.id);
    _commit(exists
        ? [for (final e in state) e.id == t.id ? t : e]
        : [...state, t]);
  }

  void remove(String id) => _commit(state.where((t) => t.id != id).toList());
}

final templatesProvider =
    NotifierProvider<TemplatesNotifier, List<CommandTemplate>>(
        TemplatesNotifier.new);

/// Latest GitHub release of Snag, fetched when the Settings screen asks.
final appUpdateProvider = FutureProvider<AppUpdate>((ref) async {
  return checkForAppUpdate();
});
