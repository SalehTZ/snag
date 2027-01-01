import 'package:flutter/foundation.dart';
import 'package:nativeapi/nativeapi.dart' hide AppInfo;

import 'app_info.dart';
import '../data/providers.dart' show isDesktop;

/// Best-effort native desktop notifications for finished/failed downloads.
/// Missing backends or trays simply stay silent.
abstract final class DesktopNotifications {
  static bool _ready = false;

  static void init() {
    if (!isDesktop || _ready) return;
    try {
      final manager = NotificationManager.instance;
      if (!manager.isSupported()) return;
      manager.initializeForApp(
          AppInfo.name, NotificationShortcutPolicy.ignore);
      _ready = true;
    } catch (e) {
      debugPrint('Desktop notifications unavailable: $e');
    }
  }

  static void show({
    required String tag,
    required String title,
    required String body,
  }) {
    if (!_ready) return;
    try {
      NotificationManager.instance
          .showLocal(tag, title, '', body, false, const []);
    } catch (_) {}
  }
}
