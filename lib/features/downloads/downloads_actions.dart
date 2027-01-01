import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/files.dart';
import '../../core/platform_actions.dart';
import '../../data/providers.dart';
import '../../l10n/l10n.dart';
import '../../shell.dart';
import '../../widgets/common.dart';
import '../queue/download_manager.dart';

/// Row and bulk actions for the unified Downloads list.
abstract final class DownloadsActions {
  static Future<void> open(
      BuildContext context, WidgetRef ref, DownloadTask task) async {
    final path = task.filePath;
    if (path == null) return;
    final type = await FileSystemEntity.type(path);
    final ok = type == FileSystemEntityType.directory
        ? await PlatformActions.openFolder(path)
        : await PlatformActions.openFile(path);
    if (!ok && context.mounted) {
      showSnack(context, context.l10n.commonFileMissing,
          actionLabel: context.l10n.commonDownloadAgain,
          onAction: () => redownload(context, ref, task));
    }
  }

  static void redownload(
      BuildContext context, WidgetRef ref, DownloadTask task) {
    final tabs = ref.read(tabProvider.notifier);
    ref.read(downloadManagerProvider.notifier).enqueue(task.spec, task.meta);
    showSnack(context, context.l10n.commonAddedToQueue,
        actionLabel: context.l10n.commonView,
        onAction: () => tabs.go(AppTab.downloads));
  }

  static void copyLink(BuildContext context, DownloadTask task) {
    Clipboard.setData(ClipboardData(text: task.spec.url));
    showSnack(context, context.l10n.commonLinkCopied);
  }

  static void removeEntry(
      BuildContext context, WidgetRef ref, DownloadTask task) {
    final manager = ref.read(downloadManagerProvider.notifier);
    manager.remove(task.id);
    showSnack(context, context.l10n.downloadsRemoved,
        actionLabel: context.l10n.commonUndo,
        onAction: () => manager.restore([task]));
  }

  static Future<void> removeMany(BuildContext context, WidgetRef ref,
      List<DownloadTask> tasks) async {
    if (tasks.isEmpty) return;
    final manager = ref.read(downloadManagerProvider.notifier);
    final removed = [...tasks];
    manager.removeMany(removed.map((t) => t.id));
    showSnack(context, context.l10n.downloadsRemoved,
        actionLabel: context.l10n.commonUndo,
        onAction: () => manager.restore(removed));
  }

  /// Clears finished rows but leaves every file on disk. Torrents still
  /// sharing stay so they can still be stopped from their row.
  static Future<void> clearFinished(BuildContext context, WidgetRef ref) async {
    final l = context.l10n;
    final all = ref.read(downloadManagerProvider);
    final seeding = ref.read(aria2Provider).seeding.value;
    final cleared = [
      for (final t in all)
        if (t.isFinished &&
            !(t.status == TaskStatus.completed &&
                t.filePath != null &&
                seeding.containsKey(t.filePath)))
          t,
    ];
    if (cleared.isEmpty) return;
    final sharing = all
        .where((t) =>
            t.status == TaskStatus.completed &&
            t.filePath != null &&
            seeding.containsKey(t.filePath))
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.clear_all_rounded),
        title: Text(l.downloadsClearTitle),
        content: Text([
          l.downloadsClearBody(cleared.length),
          if (sharing > 0) l.libraryClearKeepsSharing(sharing),
        ].join(' ')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.commonCancel),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.queueClearFinished),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final manager = ref.read(downloadManagerProvider.notifier);
    final removed = [...cleared];
    manager.removeMany(removed.map((t) => t.id));
    if (context.mounted) {
      showSnack(context, l.libraryCleared,
          actionLabel: l.commonUndo,
          onAction: () => manager.restore(removed));
    }
  }

  /// Destructive: confirm with focus on the safe action.
  static Future<void> deleteFile(
      BuildContext context, WidgetRef ref, DownloadTask task) async {
    final path = task.filePath;
    if (path == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded),
        title: Text(context.l10n.libraryDeleteTitle),
        content: Text(context.l10n.libraryDeleteBody(task.title)),
        actions: [
          FilledButton.tonal(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.libraryKeepIt),
          ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.libraryDeleteFile),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      // A torrent still sharing holds the file open.
      await ref.read(aria2Provider).stopSharing(path);
      final deleted = await deletePath(path);
      if (!deleted) {
        if (context.mounted) {
          showSnack(context, context.l10n.commonFileMissing);
        }
        return;
      }
    } catch (e) {
      if (context.mounted) {
        showSnack(context, context.l10n.libraryDeleteFailed('$e'));
      }
      return;
    }
    ref.read(downloadManagerProvider.notifier).remove(task.id);
    if (context.mounted) showSnack(context, context.l10n.libraryDeleted);
  }

  /// Destructive bulk delete with one confirmation.
  static Future<void> deleteFiles(
      BuildContext context, WidgetRef ref, List<DownloadTask> tasks) async {
    final withPath = [
      for (final t in tasks)
        if (t.filePath != null) t,
    ];
    if (withPath.isEmpty) return;
    final l = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.delete_forever_rounded),
        title: Text(l.downloadsDeleteManyTitle(withPath.length)),
        content: Text(l.downloadsDeleteManyBody),
        actions: [
          FilledButton.tonal(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(l.libraryKeepIt),
          ),
          TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.downloadsDeleteFiles),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final aria2 = ref.read(aria2Provider);
    final manager = ref.read(downloadManagerProvider.notifier);
    final removed = <String>[];
    String? error;
    for (final task in withPath) {
      try {
        await aria2.stopSharing(task.filePath!);
        final deleted = await deletePath(task.filePath!);
        if (deleted) removed.add(task.id);
      } catch (e) {
        error = '$e';
      }
    }
    if (removed.isNotEmpty) manager.removeMany(removed);
    if (!context.mounted) return;
    if (error != null) {
      showSnack(context, l.libraryDeleteFailed(error));
    } else if (removed.isNotEmpty) {
      showSnack(context, l.libraryDeleted);
    }
  }
}
