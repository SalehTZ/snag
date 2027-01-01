import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/legacy.dart' as tray;
import 'package:window_manager/window_manager.dart';

import 'core/app_info.dart';
import 'core/automation_api.dart';
import 'core/desktop_notifications.dart';
import 'core/format.dart';
import 'core/platform_actions.dart';
import 'core/schedule_window.dart';
import 'core/theme/motion.dart';
import 'data/providers.dart';
import 'data/records.dart';
import 'engine/android_engine.dart';
import 'features/downloads/downloads_screen.dart';
import 'features/home/home_screen.dart';
import 'features/queue/download_manager.dart';
import 'features/settings/settings_screen.dart';
import 'l10n/l10n.dart';
import 'widgets/shapes.dart';

enum AppTab { home, downloads, settings }

class TabNotifier extends Notifier<AppTab> {
  @override
  AppTab build() => AppTab.home;
  void go(AppTab tab) => state = tab;
}

final tabProvider = NotifierProvider<TabNotifier, AppTab>(TabNotifier.new);

/// URLs that arrived from outside (share intent, browser extension) and
/// should be fetched by the Home screen.
class IncomingUrlNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];
  void push(String url) => state = [url];
  void pushAll(List<String> urls) => state = [...urls];
  void consume() => state = const [];
}

final incomingUrlProvider =
    NotifierProvider<IncomingUrlNotifier, List<String>>(IncomingUrlNotifier.new);

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WindowListener, tray.TrayListener {
  StreamSubscription<String>? _shareSub;
  bool _trayReady = false;
  bool _quitting = false;
  Timer? _scheduleTimer;

  @override
  void initState() {
    super.initState();
    _shareSub = PlatformActions.sharedText().listen((text) {
      // A .torrent opened with Snag arrives as a file:// link.
      final url = extractUrl(text) ?? (text.startsWith('file:') ? text : null);
      if (url == null) return;
      ref.read(tabProvider.notifier).go(AppTab.home);
      ref.read(incomingUrlProvider.notifier).push(url);
    });
    if (isDesktop) {
      DesktopNotifications.init();
      windowManager.addListener(this);
      tray.trayManager.addListener(this);
      _safeWindowCall(() => windowManager.setPreventClose(true));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final settings = ref.read(settingsProvider);
        if (settings.keepInTray) _syncTray(true);
        _syncBridge();
        _syncAutomation();
        _applySchedule();
        _syncScheduleTimer();
      });
    }
  }

  Future<void> _safeWindowCall(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again whenever the app language changes.
    final engine = ref.read(engineProvider);
    if (engine is AndroidEngine) {
      final l = context.l10n;
      engine.setNotificationLabels(
          downloading: l.notifyDownloading, locale: l.localeName);
    }
  }

  @override
  void dispose() {
    _scheduleTimer?.cancel();
    _shareSub?.cancel();
    if (isDesktop) {
      windowManager.removeListener(this);
      tray.trayManager.removeListener(this);
    }
    super.dispose();
  }

  Future<void> _syncTray(bool enabled) async {
    if (!isDesktop) return;
    if (!enabled) {
      if (_trayReady) {
        _trayReady = false;
        try {
          await tray.trayManager.destroy();
        } catch (_) {}
      }
      return;
    }
    if (_trayReady) return;
    try {
      await tray.trayManager.setIcon('assets/icon/icon.png',
          isTemplate: false, iconSize: 18);
      await tray.trayManager.setToolTip(AppInfo.name);
      _trayReady = true;
      await _updateTrayMenu();
    } catch (_) {
      // No tray host (or plugin unavailable): close protection falls back
      // to the confirmation dialog.
      _trayReady = false;
    }
  }

  Future<void> _updateTrayMenu() async {
    if (!isDesktop || !_trayReady || !mounted) return;
    final l = context.l10n;
    final tasks = ref.read(downloadManagerProvider);
    final canPause = tasks.any((t) =>
        t.status == TaskStatus.running || t.status == TaskStatus.queued);
    final canResume = tasks.any((t) => t.status == TaskStatus.paused);
    try {
      await tray.trayManager.setContextMenu(tray.Menu(items: [
        tray.MenuItem(key: 'show', label: l.trayShow),
        tray.MenuItem.separator(),
        tray.MenuItem(
            key: 'pauseAll', label: l.downloadsPauseAll, disabled: !canPause),
        tray.MenuItem(
            key: 'resumeAll', label: l.downloadsResumeAll, disabled: !canResume),
        tray.MenuItem.separator(),
        tray.MenuItem(key: 'quit', label: l.trayQuit),
      ]));
    } catch (_) {}
  }

  void _syncScheduleTimer() {
    if (!isDesktop) return;
    if (ref.read(settingsProvider).scheduleEnabled) {
      _scheduleTimer ??=
          Timer.periodic(const Duration(seconds: 30), (_) => _applySchedule());
    } else {
      _scheduleTimer?.cancel();
      _scheduleTimer = null;
    }
  }

  void _applySchedule() {
    if (!isDesktop || !mounted) return;
    final settings = ref.read(settingsProvider);
    final manager = ref.read(downloadManagerProvider.notifier);
    final tasks = ref.read(downloadManagerProvider);
    if (!settings.scheduleEnabled) {
      if (tasks.any((t) => t.status == TaskStatus.paused && t.pausedBySchedule)) {
        manager.resumeSchedulePaused();
      }
      return;
    }
    final open = isWithinWindow(
        DateTime.now(), settings.scheduleStart, settings.scheduleStop);
    if (open) {
      if (tasks.any((t) => t.status == TaskStatus.paused && t.pausedBySchedule)) {
        manager.resumeSchedulePaused();
      }
    } else if (tasks.any((t) => t.status == TaskStatus.running || t.status == TaskStatus.queued)) {
      manager.pauseForSchedule();
    }
  }

  Future<void> _syncBridge() async {
    if (!isDesktop) return;
    final settings = ref.read(settingsProvider);
    await ref.read(browserBridgeProvider).sync(settings, _onBridgeUrls);
  }

  Future<void> _syncAutomation() async {
    if (!isDesktop) return;
    final settings = ref.read(settingsProvider);
    await ref.read(automationApiProvider).sync(
      settings,
      AutomationHooks(
        tasks: () => ref.read(downloadManagerProvider),
        enqueue: (items) =>
            ref.read(downloadManagerProvider.notifier).addAll(items),
        control: (id, action) async {
          final m = ref.read(downloadManagerProvider.notifier);
          switch (action) {
            case 'pause':
              await m.pause(id);
            case 'resume':
              m.resume(id);
            case 'cancel':
              await m.cancel(id);
            case 'retry':
              m.retry(id);
            case 'remove':
              m.remove(id);
          }
        },
        controlAll: (action) async {
          final m = ref.read(downloadManagerProvider.notifier);
          switch (action) {
            case 'pause-all':
              await m.pauseAll();
            case 'resume-all':
              m.resumeAll();
            case 'retry-failed':
              m.retryAllFailed();
            case 'clear-finished':
              m.clearFinished();
          }
        },
      ),
    );
  }

  Future<void> _onBridgeUrls(List<String> urls) async {
    await _showWindow();
    if (!mounted) return;
    ref.read(tabProvider.notifier).go(AppTab.home);
    ref.read(incomingUrlProvider.notifier).pushAll(urls);
  }

  Future<void> _showWindow() async {
    if (!isDesktop) return;
    await _safeWindowCall(windowManager.show);
    await _safeWindowCall(windowManager.focus);
  }

  @override
  void onTrayIconMouseDown() {
    _showWindow();
  }

  @override
  void onTrayMenuItemClick(tray.MenuItem menuItem) {
    switch (menuItem.key) {
      case 'show':
        _showWindow();
      case 'pauseAll':
        ref.read(downloadManagerProvider.notifier).pauseAll();
      case 'resumeAll':
        ref.read(downloadManagerProvider.notifier).resumeAll();
      case 'quit':
        _quitNow();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (!isDesktop || _quitting) return;
    final tasks = ref.read(downloadManagerProvider);
    final seeding = ref.read(aria2Provider).seeding.value.isNotEmpty;
    final busy = tasks.any((t) =>
            t.status == TaskStatus.running ||
            t.status == TaskStatus.processing ||
            t.status == TaskStatus.queued) ||
        seeding;
    if (!busy) {
      await ref.read(downloadManagerProvider.notifier).flush();
      await _destroyWindow();
      return;
    }
    if (ref.read(settingsProvider).keepInTray && _trayReady) {
      await _safeWindowCall(windowManager.hide);
      return;
    }
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.downloading_rounded),
        title: Text(l.closeBusyTitle),
        content: Text(l.closeBusyBody),
        actions: [
          FilledButton.tonal(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.closeKeepOpen),
          ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.closeQuitAnyway),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _quitNow();
  }

  Future<void> _quitNow() async {
    if (_quitting) return;
    _quitting = true;
    try {
      final manager = ref.read(downloadManagerProvider.notifier);
      await manager.prepareForExit();
      await ref.read(aria2Provider).stopAllSharing().catchError((_) {});
      await manager.flush();
      if (_trayReady) {
        _trayReady = false;
        await tray.trayManager.destroy().catchError((_) {});
      }
    } catch (_) {}
    await _destroyWindow();
  }

  Future<void> _destroyWindow() async {
    await _safeWindowCall(() => windowManager.setPreventClose(false));
    await _safeWindowCall(windowManager.destroy);
  }

  static const _icons = [
    (Icons.download_outlined, Icons.download_rounded),
    (Icons.downloading_outlined, Icons.downloading_rounded),
    (Icons.tune_outlined, Icons.tune_rounded),
  ];

  static List<String> _labels(AppLocalizations l) =>
      [l.navSnag, l.navQueue, l.navSettings];

  Widget _icon(int i, bool selected, int active) {
    final (outlined, filled) = _icons[i];
    final icon = Icon(selected ? filled : outlined);
    if (i != AppTab.downloads.index || active == 0) return icon;
    return Badge.count(count: active, child: icon);
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(tabProvider);
    final active = ref.watch(activeCountProvider);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final labels = _labels(context.l10n);

    if (isDesktop) {
      ref.listen(settingsProvider.select((s) => s.keepInTray), (_, next) {
        _syncTray(next);
      });
      ref.listen(
          settingsProvider.select(
              (s) => (s.browserBridgeEnabled, s.browserBridgePort, s.browserBridgeToken)),
          (_, _) {
        _syncBridge();
      });
      ref.listen(
          settingsProvider.select(
              (s) => (s.automationEnabled, s.automationPort, s.automationToken)),
          (_, _) {
        _syncAutomation();
      });
      ref.listen(
          settingsProvider.select(
              (s) => (s.scheduleEnabled, s.scheduleStart, s.scheduleStop)), (_, _) {
        _syncScheduleTimer();
        _applySchedule();
      });
      ref.listen(
          downloadManagerProvider.select((tasks) => (
                tasks.any((t) =>
                    t.status == TaskStatus.running ||
                    t.status == TaskStatus.queued),
                tasks.any((t) => t.status == TaskStatus.paused),
              )), (_, _) {
        _updateTrayMenu();
      });
      ref.listen(downloadManagerProvider, (prev, next) {
        final before = {
          for (final t in prev ?? const <DownloadTask>[]) t.id: t.status,
        };
        final l = context.l10n;
        for (final t in next) {
          final old = before[t.id];
          if (old == null || old == t.status) continue;
          final tag = 'snag-${t.id.hashCode & 0xffff}';
          if (t.status == TaskStatus.completed) {
            DesktopNotifications.show(
                tag: tag, title: AppInfo.name, body: l.notifyCompleted(t.title));
          } else if (t.status == TaskStatus.failed) {
            DesktopNotifications.show(
                tag: tag, title: AppInfo.name, body: l.notifyFailed(t.title));
          }
        }
      });
    }

    final pages = const [
      HomeScreen(),
      DownloadsScreen(),
      SettingsScreen(),
    ];

    final body = TabStack(index: tab.index, children: pages);

    void go(int i) => ref.read(tabProvider.notifier).go(AppTab.values[i]);

    final shortcuts = <ShortcutActivator, VoidCallback>{
      for (var i = 0; i < 3; i++)
        SingleActivator(LogicalKeyboardKey(0x31 + i), control: true): () => go(i),
    };

    if (wide) {
      return CallbackShortcuts(
        bindings: shortcuts,
        child: Scaffold(
          body: Row(children: [
            NavigationRail(
              selectedIndex: tab.index,
              onDestinationSelected: go,
              labelType: NavigationRailLabelType.all,
              groupAlignment: -0.85,
              leading: Padding(
                padding: const EdgeInsets.only(top: 12, bottom: 24),
                child: Tooltip(
                  message: AppInfo.name,
                  child: ShapeIcon(
                    icon: Icons.south_rounded,
                    size: 48,
                    lobes: 8,
                    spin: false,
                    color: Theme.of(context).colorScheme.primary,
                    iconColor: Theme.of(context).colorScheme.onPrimary,
                  ),
                ),
              ),
              destinations: [
                for (var i = 0; i < _icons.length; i++)
                  NavigationRailDestination(
                    icon: _icon(i, false, active),
                    selectedIcon: _icon(i, true, active),
                    label: Text(labels[i]),
                  ),
              ],
            ),
            Expanded(child: body),
          ]),
        ),
      );
    }

    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab.index,
        onDestinationSelected: go,
        destinations: [
          for (var i = 0; i < _icons.length; i++)
            NavigationDestination(
              icon: _icon(i, false, active),
              selectedIcon: _icon(i, true, active),
              label: labels[i],
            ),
        ],
      ),
    );
  }
}

/// Shows one page at a time like a tab switcher, but keeps every page that
/// has been opened alive, so a half-typed link or a scroll position survives
/// a trip to another tab. Pages are built the first time they are shown.
class TabStack extends StatefulWidget {
  const TabStack({super.key, required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  State<TabStack> createState() => _TabStackState();
}

class _TabStackState extends State<TabStack>
    with SingleTickerProviderStateMixin {
  late final _visited = {widget.index};
  late final _controller =
      AnimationController(vsync: this, duration: Motion.medium, value: 1);
  late final _fade = CurvedAnimation(parent: _controller, curve: Motion.effects);
  late final _slide = Tween(begin: const Offset(0, 0.015), end: Offset.zero)
      .animate(_fade);

  @override
  void didUpdateWidget(TabStack old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    _visited.add(widget.index);
    _controller.duration = Motion.of(context, Motion.medium);
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _fade.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade,
        child: SlideTransition(
          position: _slide,
          child: IndexedStack(
            index: widget.index,
            sizing: StackFit.expand,
            children: [
              for (var i = 0; i < widget.children.length; i++)
                _page(i, i == widget.index),
            ],
          ),
        ),
      );

  Widget _page(int i, bool active) {
    if (!_visited.contains(i)) return const SizedBox.shrink();
    // Hidden pages stay mounted but must not animate or hold focus.
    return TickerMode(
      enabled: active,
      child: ExcludeFocus(excluding: !active, child: widget.children[i]),
    );
  }
}
