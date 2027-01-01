import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform_actions.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/theme.dart';
import '../../data/providers.dart';
import '../../engine/models.dart';
import '../../engine/ytdlp_engine.dart';
import '../../l10n/l10n.dart';
import '../../shell.dart';
import '../../widgets/common.dart';
import '../queue/download_manager.dart';
import '../queue/transfer_details.dart';
import '../setup/components_controller.dart';
import 'downloads_actions.dart';

enum _Filter { all, downloading, waiting, paused, downloaded, failed }

enum _SortField { activity, name, progress, status, speed }

enum _HeaderMenuAction { retryFailed, pauseAll, resumeAll, clearFinished }

class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  _SortField _sort = _SortField.activity;
  bool _asc = false;
  final _selected = <String>{};
  String? _focusedId;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _filtering => _search.text.isNotEmpty || _filter != _Filter.all;

  void _clearFilters() => setState(() {
        _search.clear();
        _filter = _Filter.all;
      });

  void _toggleSelect(String id) => setState(() {
        if (!_selected.remove(id)) _selected.add(id);
      });

  void _clearSelection() => setState(_selected.clear);

  void _toggleAllVisible(List<DownloadTask> visible) {
    final ids = {for (final t in visible) t.id};
    final allSelected = ids.isNotEmpty && ids.every(_selected.contains);
    setState(() {
      if (allSelected) {
        _selected.removeAll(ids);
      } else {
        _selected.addAll(ids);
      }
    });
  }

  void _toggleSort(_SortField field) => setState(() {
        if (_sort == field) {
          _asc = !_asc;
        } else {
          _sort = field;
          _asc = field == _SortField.name;
        }
      });

  bool _matches(DownloadTask t) {
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty &&
        !t.title.toLowerCase().contains(q) &&
        !(t.meta.uploader?.toLowerCase().contains(q) ?? false) &&
        !t.spec.url.toLowerCase().contains(q)) {
      return false;
    }
    return switch (_filter) {
      _Filter.all => true,
      _Filter.downloading => t.status == TaskStatus.running ||
          t.status == TaskStatus.processing,
      _Filter.waiting => t.status == TaskStatus.queued,
      _Filter.paused => t.status == TaskStatus.paused,
      _Filter.downloaded => t.status == TaskStatus.completed,
      _Filter.failed => t.status == TaskStatus.failed ||
          t.status == TaskStatus.cancelled,
    };
  }

  static int _rank(TaskStatus s) => switch (s) {
        TaskStatus.running || TaskStatus.processing => 0,
        TaskStatus.paused => 1,
        TaskStatus.queued => 2,
        TaskStatus.failed => 3,
        TaskStatus.completed => 4,
        TaskStatus.cancelled => 5,
      };

  int _compare(DownloadTask a, DownloadTask b) {
    int result;
    switch (_sort) {
      case _SortField.activity:
        result = _rank(a.status).compareTo(_rank(b.status));
        if (result == 0) {
          final ad = a.finishedAt ?? a.createdAt;
          final bd = b.finishedAt ?? b.createdAt;
          result = bd.compareTo(ad); // newest first
        }
      case _SortField.name:
        result = a.title.toLowerCase().compareTo(b.title.toLowerCase());
      case _SortField.progress:
        result =
            (a.progress?.fraction ?? (a.status == TaskStatus.completed ? 1 : 0))
                .compareTo(b.progress?.fraction ??
                    (b.status == TaskStatus.completed ? 1 : 0));
      case _SortField.status:
        result = _rank(a.status).compareTo(_rank(b.status));
      case _SortField.speed:
        result = (a.progress?.speed ?? 0).compareTo(b.progress?.speed ?? 0);
    }
    if (result == 0) result = a.id.compareTo(b.id);
    return _sort == _SortField.activity ? result : (_asc ? result : -result);
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(downloadManagerProvider);
    final manager = ref.read(downloadManagerProvider.notifier);
    final aria2 = ref.watch(aria2Provider);
    final rateLimit = ref.watch(settingsProvider.select((s) => s.rateLimit));
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: aria2.seeding,
      builder: (context, seeding, _) =>
          _build(context, tasks, seeding, manager, rateLimit),
    );
  }

  bool _sharing(DownloadTask t, Map<String, String> seeding) =>
      t.status == TaskStatus.completed &&
      t.filePath != null &&
      seeding.containsKey(t.filePath);

  Widget _build(BuildContext context, List<DownloadTask> all,
      Map<String, String> seeding, DownloadManager manager, String? rateLimit) {
    final l = context.l10n;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = screenWidth < 600;
    final labeled = screenWidth >= 960;
    final ids = {for (final t in all) t.id};
    _selected.removeWhere((id) => !ids.contains(id));
    if (_focusedId != null && !ids.contains(_focusedId)) _focusedId = null;

    final visible = all.where(_matches).toList()..sort(_compare);
    final selectedTasks = [
      for (final t in all)
        if (_selected.contains(t.id)) t,
    ];
    final restored =
        all.where((t) => t.restored && t.status == TaskStatus.paused).length;
    final failedCount = all.where((t) => t.status == TaskStatus.failed).length;
    final canPauseAll = all.any((t) =>
        t.status == TaskStatus.running || t.status == TaskStatus.queued);
    final canResumeAll = all.any((t) => t.status == TaskStatus.paused);
    final hasClearable =
        all.any((t) => t.isFinished && !_sharing(t, seeding));

    final header = _selected.isNotEmpty
        ? PageHeader(
            title: l.downloadsSelected(_selected.length),
            actions: [
              IconButton(
                tooltip: l.downloadsClearSelection,
                onPressed: _clearSelection,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          )
        : PageHeader(
            title: l.queueTitle,
            actions: _buildHeaderActions(
              context: context,
              manager: manager,
              rateLimit: rateLimit,
              compact: compact,
              labeled: labeled,
              failedCount: failedCount,
              canPauseAll: canPauseAll,
              canResumeAll: canResumeAll,
              hasClearable: hasClearable,
            ),
          );

    final searchBar = SearchBar(
      controller: _search,
      hintText: l.librarySearchHint,
      leading: const Padding(
        padding: EdgeInsetsDirectional.only(start: 8),
        child: Icon(Icons.search_rounded),
      ),
      trailing: [
        if (_search.text.isNotEmpty)
          IconButton(
            tooltip: l.libraryClearSearch,
            onPressed: () => setState(_search.clear),
            icon: const Icon(Icons.close_rounded),
          ),
      ],
      elevation: const WidgetStatePropertyAll(0),
      constraints: const BoxConstraints(minHeight: 46, maxHeight: 46),
      onChanged: (_) => setState(() {}),
    );

    final filterChips = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final f in _Filter.values) ...[
          ChoiceChip(
            label: Text(switch (f) {
              _Filter.all => l.filterAll,
              _Filter.downloading => l.filterDownloading,
              _Filter.waiting => l.filterWaiting,
              _Filter.paused => l.filterPaused,
              _Filter.downloaded => l.filterDownloaded,
              _Filter.failed => l.filterFailed,
            }),
            selected: _filter == f,
            onSelected: (_) => setState(() => _filter = f),
          ),
          const SizedBox(width: 8),
        ],
        if (_filtering)
          ActionChip(
            avatar: const Icon(Icons.filter_alt_off_rounded, size: 18),
            label: Text(l.commonClear),
            onPressed: _clearFilters,
          ),
      ]),
    );

    final toolbars = <Widget>[
      AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.spatial,
        alignment: Alignment.topCenter,
        child: restored > 0 && _selected.isEmpty
            ? _RestoredBanner(
                count: restored,
                onResumeAll: manager.resumeAll,
                onDismiss: manager.dismissRestored,
              )
            : const SizedBox(width: double.infinity),
      ),
      AnimatedSwitcher(
        duration: Motion.of(context, Motion.short),
        switchInCurve: Motion.effects,
        switchOutCurve: Motion.effects,
        child: _selected.isNotEmpty
            ? _SelectionBar(
                key: const ValueKey('selection'),
                tasks: selectedTasks,
                seeding: seeding,
                onPause: () {
                  for (final t in selectedTasks) {
                    if (t.status == TaskStatus.running ||
                        t.status == TaskStatus.queued) {
                      manager.pause(t.id);
                    }
                  }
                },
                onResume: () {
                  for (final t in selectedTasks) {
                    if (t.status == TaskStatus.paused) manager.resume(t.id);
                  }
                },
                onRetry: () {
                  manager.retryMany(selectedTasks
                      .where((t) =>
                          t.status == TaskStatus.failed ||
                          t.status == TaskStatus.cancelled)
                      .map((t) => t.id));
                },
                onStopSharing: () {
                  final a = ref.read(aria2Provider);
                  for (final t in selectedTasks) {
                    if (_sharing(t, seeding) && t.filePath != null) {
                      a.stopSharing(t.filePath!);
                    }
                  }
                },
                onRemove: () =>
                    DownloadsActions.removeMany(context, ref, selectedTasks),
                onDeleteFiles: () => DownloadsActions.deleteFiles(context, ref,
                    selectedTasks.where((t) => t.filePath != null).toList()),
              )
            : Padding(
                key: const ValueKey('filters'),
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: LayoutBuilder(builder: (context, box) {
                  if (box.maxWidth >= 960) {
                    return Row(children: [
                      SizedBox(width: 300, child: searchBar),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: filterChips,
                        ),
                      ),
                    ]);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchBar,
                      const SizedBox(height: 10),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: filterChips,
                      ),
                    ],
                  );
                }),
              ),
      ),
    ];

    Widget content;
    if (all.isEmpty) {
      content = EmptyState(
        icon: Icons.downloading_rounded,
        title: l.queueEmptyTitle,
        body: l.queueEmptyBody,
        action: FilledButton.tonalIcon(
          onPressed: () => ref.read(tabProvider.notifier).go(AppTab.home),
          icon: const Icon(Icons.add_link_rounded),
          label: Text(l.queuePasteLink),
        ),
      );
    } else if (visible.isEmpty) {
      content = EmptyState(
        icon: Icons.search_off_rounded,
        title: l.libraryNoMatches,
        body: _search.text.isEmpty
            ? l.libraryNothingInCategory
            : l.libraryNothingMatches(_search.text.trim()),
        action: OutlinedButton(
          onPressed: _clearFilters,
          child: Text(l.libraryClearFilters),
        ),
      );
    } else {
      content = LayoutBuilder(builder: (context, constraints) {
        final table = constraints.maxWidth >= 880;
        final canSidePane = table && constraints.maxWidth >= 1180;
        final sidePane = canSidePane &&
            _focusedId != null &&
            all.any((t) => t.id == _focusedId);
        if (!table) {
          return _compactList(context, visible, seeding);
        }
        final tableWidget = Align(
          alignment: Alignment.topCenter,
          child: _tableView(context, visible, seeding,
              canSidePane: canSidePane),
        );
        if (!sidePane) return tableWidget;
        final scheme = Theme.of(context).colorScheme;
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(child: tableWidget),
          Container(
            width: 368,
            margin: const EdgeInsetsDirectional.only(end: 16, bottom: 16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.45)),
            ),
            clipBehavior: Clip.antiAlias,
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.short),
              child: _TaskDetails(
                key: ValueKey(_focusedId),
                taskId: _focusedId!,
                onClose: () => setState(() => _focusedId = null),
              ),
            ),
          ),
        ]);
      });
    }

    return Scaffold(
      appBar: header,
      body: ReadableWidth(
        maxWidth: 1240,
        child: Column(children: [
          ...toolbars,
          Expanded(child: content),
        ]),
      ),
    );
  }

  List<Widget> _buildHeaderActions({
    required BuildContext context,
    required DownloadManager manager,
    required String? rateLimit,
    required bool compact,
    required bool labeled,
    required int failedCount,
    required bool canPauseAll,
    required bool canResumeAll,
    required bool hasClearable,
  }) {
    final l = context.l10n;
    final hasOverflow =
        failedCount > 0 || canPauseAll || canResumeAll || hasClearable;
    if (compact) {
      return [
        _SpeedLimitMenu(manager: manager, current: rateLimit, compact: true),
        if (hasOverflow)
          PopupMenuButton<_HeaderMenuAction>(
            tooltip: l.commonMore,
            onSelected: (action) => switch (action) {
              _HeaderMenuAction.retryFailed => manager.retryAllFailed(),
              _HeaderMenuAction.pauseAll => manager.pauseAll(),
              _HeaderMenuAction.resumeAll => manager.resumeAll(),
              _HeaderMenuAction.clearFinished =>
                DownloadsActions.clearFinished(context, ref),
            },
            itemBuilder: (context) => [
              if (failedCount > 0)
                PopupMenuItem(
                  value: _HeaderMenuAction.retryFailed,
                  child: ListTile(
                    leading: const Icon(Icons.refresh_rounded),
                    title: Text(l.queueRetryFailed(failedCount)),
                  ),
                ),
              if (canPauseAll)
                PopupMenuItem(
                  value: _HeaderMenuAction.pauseAll,
                  child: ListTile(
                    leading: const Icon(Icons.pause_circle_outline_rounded),
                    title: Text(l.downloadsPauseAll),
                  ),
                ),
              if (canResumeAll)
                PopupMenuItem(
                  value: _HeaderMenuAction.resumeAll,
                  child: ListTile(
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: Text(l.downloadsResumeAll),
                  ),
                ),
              if (hasClearable)
                PopupMenuItem(
                  value: _HeaderMenuAction.clearFinished,
                  child: ListTile(
                    leading: const Icon(Icons.done_all_rounded),
                    title: Text(l.queueClearFinished),
                  ),
                ),
            ],
          ),
      ];
    }

    if (labeled) {
      return [
        if (failedCount > 0)
          TextButton.icon(
            onPressed: manager.retryAllFailed,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(l.queueRetryFailed(failedCount)),
          ),
        if (canPauseAll)
          TextButton.icon(
            onPressed: manager.pauseAll,
            icon: const Icon(Icons.pause_circle_outline_rounded, size: 18),
            label: Text(l.downloadsPauseAll),
          ),
        if (canResumeAll)
          TextButton.icon(
            onPressed: manager.resumeAll,
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: Text(l.downloadsResumeAll),
          ),
        if (hasClearable)
          TextButton.icon(
            onPressed: () => DownloadsActions.clearFinished(context, ref),
            icon: const Icon(Icons.done_all_rounded, size: 18),
            label: Text(l.queueClearFinished),
          ),
        const SizedBox(width: 4),
        _SpeedLimitMenu(manager: manager, current: rateLimit, compact: false),
      ];
    }

    return [
      if (failedCount > 0)
        IconButton(
          tooltip: l.queueRetryFailed(failedCount),
          onPressed: manager.retryAllFailed,
          icon: const Icon(Icons.refresh_rounded),
        ),
      if (canPauseAll)
        IconButton(
          tooltip: l.downloadsPauseAll,
          onPressed: manager.pauseAll,
          icon: const Icon(Icons.pause_circle_outline_rounded),
        ),
      if (canResumeAll)
        IconButton(
          tooltip: l.downloadsResumeAll,
          onPressed: manager.resumeAll,
          icon: const Icon(Icons.play_circle_outline_rounded),
        ),
      _SpeedLimitMenu(manager: manager, current: rateLimit, compact: false),
      if (hasClearable)
        IconButton(
          tooltip: l.queueClearFinished,
          onPressed: () => DownloadsActions.clearFinished(context, ref),
          icon: const Icon(Icons.done_all_rounded),
        ),
    ];
  }

  // ---------------------------------------------------------------- table

  Widget _tableView(BuildContext context, List<DownloadTask> visible,
      Map<String, String> seeding, {required bool canSidePane}) {
    final scheme = Theme.of(context).colorScheme;
    final l = context.l10n;
    final visibleIds = {for (final t in visible) t.id};
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selected.contains);
    final someSelected = visibleIds.any(_selected.contains);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(children: [
              SizedBox(
                width: 44,
                child: Checkbox(
                  value: allSelected ? true : (someSelected ? null : false),
                  tristate: true,
                  onChanged: (_) => _toggleAllVisible(visible),
                ),
              ),
              _headerCell(context, l.downloadsFile, _SortField.name, flex: 5),
              _headerCell(context, l.downloadsProgress, _SortField.progress,
                  flex: 3),
              SizedBox(
                width: 118,
                child:
                    _headerCell(context, l.downloadsStatus, _SortField.status),
              ),
              SizedBox(
                width: 86,
                child: _headerCell(context, l.downloadsSpeed, _SortField.speed,
                    alignEnd: true),
              ),
              SizedBox(
                width: 84,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    l.downloadsTimeLeft,
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ),
              const SizedBox(width: 98),
            ]),
          ),
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.42),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 4),
              itemCount: visible.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                indent: 56,
                color: scheme.outlineVariant.withValues(alpha: 0.22),
              ),
              itemBuilder: (context, i) {
                final task = visible[i];
                return _tableRow(context, task, _sharing(task, seeding),
                    canSidePane: canSidePane);
              },
            ),
          ),
        ]),
      ),
    );
  }

  Widget _headerCell(BuildContext context, String text, _SortField field,
      {int? flex, bool alignEnd = false}) {
    final scheme = Theme.of(context).colorScheme;
    final active = _sort == field;
    final child = InkWell(
      onTap: () => _toggleSort(field),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment:
              alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                text,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              active
                  ? (_asc
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded)
                  : Icons.unfold_more_rounded,
              size: 13,
              color: active
                  ? scheme.primary
                  : scheme.onSurfaceVariant.withValues(alpha: 0.45),
            ),
          ],
        ),
      ),
    );
    return flex == null ? child : Expanded(flex: flex, child: child);
  }

  Widget _tableRow(
    BuildContext context,
    DownloadTask task,
    bool sharing, {
    required bool canSidePane,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    final l = context.l10n;
    final fmt = context.fmt;
    final selected = _selected.contains(task.id);
    final focused = _focusedId == task.id;
    final selectionMode = _selected.isNotEmpty;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.short),
      curve: Motion.effects,
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.45)
          : focused
              ? scheme.secondaryContainer.withValues(alpha: 0.35)
              : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (selectionMode) {
            _toggleSelect(task.id);
          } else if (canSidePane) {
            setState(() => _focusedId = task.id);
          } else {
            _showDetailsSheet(context, task.id);
          }
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Row(children: [
            SizedBox(
              width: 44,
              child: Checkbox(
                value: selected,
                onChanged: (_) => _toggleSelect(task.id),
              ),
            ),
            Expanded(
              flex: 5,
              child: Row(children: [
                MediaThumb(
                  url: task.meta.thumbnail,
                  width: 64,
                  radius: 10,
                  icon: kindIcon(task.spec),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: task.title,
                        child: Text(
                          task.title,
                          textDirection: contentDirection(task.title),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (task.meta.uploader != null) task.meta.uploader!,
                          l.summary(task.spec),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 8),
            Expanded(flex: 3, child: _progressCell(context, task)),
            SizedBox(
              width: 118,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 6),
                  child: _StatusBadge(task: task, sharing: sharing),
                ),
              ),
            ),
            SizedBox(
              width: 86,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  task.status == TaskStatus.running &&
                          task.progress?.speed != null
                      ? fmt.speed(task.progress!.speed)
                      : '-',
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: task.status == TaskStatus.running
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            SizedBox(
              width: 84,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  _timeLeftText(context, task),
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ),
            ),
            SizedBox(
              width: 98,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: _TaskActions(task: task, compact: true),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- compact

  Widget _compactList(BuildContext context, List<DownloadTask> visible,
      Map<String, String> seeding) {
    final scheme = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: visible.length,
      separatorBuilder: (_, _) => Divider(
        height: 1,
        indent: 16,
        endIndent: 16,
        color: scheme.outlineVariant.withValues(alpha: 0.22),
      ),
      itemBuilder: (context, i) {
        final task = visible[i];
        return _compactRow(context, task, _sharing(task, seeding));
      },
    );
  }

  Widget _compactRow(BuildContext context, DownloadTask task, bool sharing) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final selected = _selected.contains(task.id);
    final selectionMode = _selected.isNotEmpty;
    final subtitle = _compactSubtitle(context, task);
    return AnimatedContainer(
      duration: Motion.of(context, Motion.short),
      curve: Motion.effects,
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.45)
          : Colors.transparent,
      child: InkWell(
        onTap: () {
          if (selectionMode) {
            _toggleSelect(task.id);
          } else {
            _showDetailsSheet(context, task.id);
          }
        },
        onLongPress: () => _toggleSelect(task.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (selectionMode)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: Checkbox(
                  value: selected,
                  onChanged: (_) => _toggleSelect(task.id),
                ),
              ),
            MediaThumb(
              url: task.meta.thumbnail,
              width: 88,
              radius: 12,
              // Only overlay duration on actual photos so it never covers the
              // centered placeholder icon at compact thumbnail sizes.
              duration:
                  task.meta.thumbnail == null ? null : task.meta.duration,
              icon: kindIcon(task.spec),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    textDirection: contentDirection(task.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  _StatusBadge(task: task, sharing: sharing),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ],
                  if (task.status == TaskStatus.failed &&
                      task.failure != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      context.l10n.engineError(task.failure!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: scheme.error),
                    ),
                  ],
                  if (task.status == TaskStatus.running ||
                      task.status == TaskStatus.processing ||
                      task.status == TaskStatus.queued ||
                      task.status == TaskStatus.paused) ...[
                    const SizedBox(height: 8),
                    _SmoothProgress(
                      value: task.status == TaskStatus.queued
                          ? 0
                          : task.progress?.fraction,
                      muted: task.status == TaskStatus.paused ||
                          task.status == TaskStatus.queued,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            _TaskActions(task: task, compact: true),
          ]),
        ),
      ),
    );
  }

  // --------------------------------------------------------------- pieces

  Widget _progressCell(BuildContext context, DownloadTask task) {
    final l = context.l10n;
    final fmt = context.fmt;
    final scheme = Theme.of(context).colorScheme;
    final p = task.progress;
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        fontFeatures: const [FontFeature.tabularFigures()]);
    if (task.status == TaskStatus.completed) {
      final size = task.fileSize ?? p?.total ?? p?.downloaded;
      return Text(size == null ? '-' : fmt.bytes(size), style: small);
    }
    if (task.status == TaskStatus.processing) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const _SmoothProgress(value: null),
          const SizedBox(height: 5),
          Text(l.stage(task.stage),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
        ],
      );
    }
    final fraction = p?.fraction;
    final label = fraction != null
        ? [
            fmt.percent(fraction),
            if (p?.downloaded != null) fmt.bytes(p!.downloaded),
            if (p?.total != null) '/ ${fmt.bytes(p!.total)}',
          ].join(' ')
        : (p?.downloaded != null ? fmt.bytes(p!.downloaded) : '-');
    final showBar =
        task.status == TaskStatus.running || task.status == TaskStatus.paused;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showBar) ...[
          _SmoothProgress(
            value: fraction,
            muted: task.status == TaskStatus.paused,
          ),
          const SizedBox(height: 5),
        ],
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
      ],
    );
  }

  String _timeLeftText(BuildContext context, DownloadTask task) {
    final fmt = context.fmt;
    if (task.status == TaskStatus.running) {
      final eta = task.progress?.eta;
      return eta != null ? fmt.eta(eta) : '-';
    }
    if (task.status == TaskStatus.completed) {
      final done = task.finishedAt;
      return done == null ? '-' : fmt.relative(done);
    }
    return '-';
  }

  static String _compactSubtitle(BuildContext context, DownloadTask task) {
    final l = context.l10n;
    final fmt = context.fmt;
    final p = task.progress;
    switch (task.status) {
      case TaskStatus.running:
        final parts = <String>[
          if (p?.fraction != null) fmt.percent(p!.fraction!),
          if (p?.downloaded != null) fmt.bytes(p!.downloaded),
          if (p?.speed != null) fmt.speed(p!.speed),
          if (p?.eta != null) l.timeLeft(fmt.eta(p!.eta)),
        ];
        return parts.isEmpty ? l.summary(task.spec) : parts.join(' · ');
      case TaskStatus.paused:
        final parts = <String>[
          if (p?.fraction != null) fmt.percent(p!.fraction!),
          if (p?.downloaded != null) fmt.bytes(p!.downloaded),
          if (partsEmpty(p)) l.summary(task.spec),
        ];
        return parts.join(' · ');
      case TaskStatus.processing:
        return l.stage(task.stage);
      case TaskStatus.queued:
        return l.summary(task.spec);
      case TaskStatus.completed:
        final parts = <String>[
          if (task.fileSize != null) fmt.bytes(task.fileSize),
          if (task.meta.uploader != null) task.meta.uploader!,
          if (task.finishedAt != null) fmt.relative(task.finishedAt!),
        ];
        return parts.isEmpty ? l.summary(task.spec) : parts.join(' · ');
      case TaskStatus.failed:
      case TaskStatus.cancelled:
        return l.summary(task.spec);
    }
  }

  static bool partsEmpty(ProgressUpdate? p) =>
      p?.fraction == null && p?.downloaded == null;

  void _showDetailsSheet(BuildContext context, String taskId) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (context, scroll) =>
            _TaskDetails(taskId: taskId, controller: scroll),
      ),
    );
  }
}

class _SmoothProgress extends StatelessWidget {
  const _SmoothProgress({required this.value, this.muted = false});

  final double? value;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = muted ? scheme.onSurfaceVariant.withValues(alpha: 0.5) : null;
    final track = muted ? scheme.surfaceContainerHighest : null;
    if (value == null) {
      return LinearProgressIndicator(
        color: color,
        backgroundColor: track,
        // ignore: deprecated_member_use
        year2023: false,
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: value!.clamp(0.0, 1.0)),
      duration: Motion.of(context, Motion.short),
      curve: Motion.effects,
      builder: (context, v, _) => LinearProgressIndicator(
        value: v,
        color: color,
        backgroundColor: track,
        // ignore: deprecated_member_use
        year2023: false,
      ),
    );
  }
}

// ---------------------------------------------------------------- header bar

class _SpeedLimitMenu extends StatelessWidget {
  const _SpeedLimitMenu({
    required this.manager,
    required this.current,
    required this.compact,
  });

  final DownloadManager manager;
  final String? current;
  final bool compact;

  static const _presets = <String?>[null, '512K', '1M', '2M', '5M', '10M'];

  static const _bytes = {
    '512K': 512 * 1024,
    '1M': 1024 * 1024,
    '2M': 2 * 1024 * 1024,
    '5M': 5 * 1024 * 1024,
    '10M': 10 * 1024 * 1024,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final fmt = context.fmt;
    final scheme = Theme.of(context).colorScheme;
    final selected = _presets.contains(current) ? (current ?? '') : '\u0000';
    final hasLimit = current != null && current!.trim().isNotEmpty;
    final activeLabel = _bytes.containsKey(current)
        ? fmt.speed(_bytes[current])
        : current;

    return PopupMenuButton<String>(
      tooltip: l.downloadsSpeedLimit,
      initialValue: selected,
      onSelected: (v) => manager.setSpeedLimit(v.isEmpty ? null : v),
      itemBuilder: (context) => [
        for (final p in _presets)
          PopupMenuItem(
            value: p ?? '',
            child: Row(children: [
              Icon(
                (p ?? '') == selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(p == null ? l.settingsUnlimited : fmt.speed(_bytes[p])),
            ]),
          ),
      ],
      child: hasLimit && !compact
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.speed_rounded,
                    size: 18, color: scheme.onSecondaryContainer),
                const SizedBox(width: 6),
                Text(
                  activeLabel!,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ]),
            )
          : Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(
                Icons.speed_rounded,
                color: hasLimit ? scheme.primary : null,
              ),
            ),
    );
  }
}

class _RestoredBanner extends StatelessWidget {
  const _RestoredBanner({
    required this.count,
    required this.onResumeAll,
    required this.onDismiss,
  });

  final int count;
  final VoidCallback onResumeAll;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = context.l10n;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd + 4),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 10),
          child: Row(children: [
            Icon(Icons.pause_circle_outline_rounded,
                color: scheme.onSecondaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                l.downloadsRestored(count),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: onResumeAll,
              style: FilledButton.styleFrom(
                backgroundColor: scheme.surface.withValues(alpha: 0.72),
                foregroundColor: scheme.onSurface,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                visualDensity: VisualDensity.compact,
              ),
              child: Text(l.downloadsResumeAll),
            ),
            IconButton(
              tooltip: l.commonDismiss,
              onPressed: onDismiss,
              icon: Icon(Icons.close_rounded, color: scheme.onSecondaryContainer),
            ),
          ]),
        ),
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    super.key,
    required this.tasks,
    required this.seeding,
    required this.onPause,
    required this.onResume,
    required this.onRetry,
    required this.onStopSharing,
    required this.onRemove,
    required this.onDeleteFiles,
  });

  final List<DownloadTask> tasks;
  final Map<String, String> seeding;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onRetry;
  final VoidCallback onStopSharing;
  final VoidCallback onRemove;
  final VoidCallback onDeleteFiles;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    bool canPause(DownloadTask t) =>
        t.status == TaskStatus.running || t.status == TaskStatus.queued;
    bool canResume(DownloadTask t) => t.status == TaskStatus.paused;
    bool canRetry(DownloadTask t) =>
        t.status == TaskStatus.failed || t.status == TaskStatus.cancelled;
    bool sharing(DownloadTask t) =>
        t.status == TaskStatus.completed &&
        t.filePath != null &&
        seeding.containsKey(t.filePath);
    final hasDestructive = tasks.any((t) => t.filePath != null);
    final buttons = <Widget>[
      if (tasks.any(canPause))
        OutlinedButton.icon(
          onPressed: onPause,
          icon: const Icon(Icons.pause_rounded, size: 18),
          label: Text(l.queuePause),
        ),
      if (tasks.any(canResume))
        OutlinedButton.icon(
          onPressed: onResume,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(l.queueResume),
        ),
      if (tasks.any(canRetry))
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l.commonRetry),
        ),
      if (tasks.any(sharing))
        OutlinedButton.icon(
          onPressed: onStopSharing,
          icon: const Icon(Icons.stop_circle_outlined, size: 18),
          label: Text(l.libraryStopSharing),
        ),
      OutlinedButton.icon(
        onPressed: onRemove,
        icon: const Icon(Icons.playlist_remove_rounded, size: 18),
        label: Text(l.libraryRemove),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd + 4),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            for (final b in buttons) ...[
              b,
              const SizedBox(width: 8),
            ],
            if (hasDestructive) ...[
              SizedBox(
                height: 24,
                child: VerticalDivider(
                  width: 12,
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
              const SizedBox(width: 4),
              OutlinedButton.icon(
                onPressed: onDeleteFiles,
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.error,
                  side: BorderSide(color: scheme.error.withValues(alpha: 0.4)),
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(l.downloadsDeleteFiles),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.task, required this.sharing});

  final DownloadTask task;
  final bool sharing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = context.l10n;
    final (String label, IconData icon, Color bg, Color fg, Color iconColor) =
        switch (task.status) {
      TaskStatus.completed when sharing => (
          l.librarySharing,
          Icons.upload_rounded,
          scheme.tertiaryContainer,
          scheme.onTertiaryContainer,
          scheme.onTertiaryContainer,
        ),
      TaskStatus.completed => (
          l.filterDownloaded,
          Icons.check_circle_rounded,
          scheme.surfaceContainerHigh,
          scheme.onSurfaceVariant,
          scheme.primary,
        ),
      TaskStatus.running => (
          l.statusDownloading,
          Icons.downloading_rounded,
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
          scheme.onPrimaryContainer,
        ),
      TaskStatus.paused when task.pausedBySchedule => (
          l.statusScheduled,
          Icons.schedule_rounded,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
          scheme.onSecondaryContainer,
        ),
      TaskStatus.paused => (
          l.statusPaused,
          Icons.pause_rounded,
          scheme.surfaceContainerHighest,
          scheme.onSurfaceVariant,
          scheme.onSurfaceVariant,
        ),
      TaskStatus.processing => (
          l.statusFinishing,
          Icons.auto_fix_high_rounded,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer,
          scheme.onSecondaryContainer,
        ),
      TaskStatus.queued => (
          l.filterWaiting,
          Icons.schedule_rounded,
          scheme.surfaceContainerHighest,
          scheme.onSurfaceVariant,
          scheme.onSurfaceVariant,
        ),
      TaskStatus.failed => (
          l.statusFailed,
          Icons.error_outline_rounded,
          scheme.errorContainer,
          scheme.onErrorContainer,
          scheme.onErrorContainer,
        ),
      TaskStatus.cancelled => (
          l.statusCancelled,
          Icons.cancel_outlined,
          scheme.surfaceContainerHighest,
          scheme.onSurfaceVariant,
          scheme.onSurfaceVariant,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: iconColor),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context)
                .textTheme
                .labelSmall
                ?.copyWith(color: fg, fontWeight: FontWeight.w600),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- row actions

enum _RowAction {
  open,
  openFolder,
  reveal,
  again,
  copy,
  stopSharing,
  remove,
  delete
}

class _TaskActions extends ConsumerWidget {
  const _TaskActions({required this.task, this.compact = false});

  final DownloadTask task;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manager = ref.read(downloadManagerProvider.notifier);
    final aria2 = ref.watch(aria2Provider);
    final l = context.l10n;
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: aria2.seeding,
      builder: (context, seeding, _) {
        final sharing = task.status == TaskStatus.completed &&
            task.filePath != null &&
            seeding.containsKey(task.filePath);
        Widget icon(IconData icon, String tooltip, VoidCallback? onPressed) =>
            IconButton(
              tooltip: tooltip,
              onPressed: onPressed,
              visualDensity: compact ? VisualDensity.compact : null,
              iconSize: compact ? 20 : 24,
              icon: Icon(icon),
            );
        Widget primaryIcon(
                IconData icon, String tooltip, VoidCallback? onPressed) =>
            IconButton.filledTonal(
              tooltip: tooltip,
              onPressed: onPressed,
              visualDensity: compact ? VisualDensity.compact : null,
              iconSize: compact ? 18 : 22,
              icon: Icon(icon),
            );
        switch (task.status) {
          case TaskStatus.queued:
            return Row(mainAxisSize: MainAxisSize.min, children: [
              icon(Icons.close_rounded, l.commonCancel,
                  () => manager.cancel(task.id)),
            ]);
          case TaskStatus.running:
            return Row(mainAxisSize: MainAxisSize.min, children: [
              icon(Icons.pause_rounded, l.queuePause,
                  () => manager.pause(task.id)),
              icon(Icons.close_rounded, l.commonCancel,
                  () => manager.cancel(task.id)),
            ]);
          case TaskStatus.paused:
            return Row(mainAxisSize: MainAxisSize.min, children: [
              primaryIcon(Icons.play_arrow_rounded, l.queueResume,
                  () => manager.resume(task.id)),
              icon(Icons.close_rounded, l.commonCancel,
                  () => manager.cancel(task.id)),
            ]);
          case TaskStatus.processing:
            return Row(mainAxisSize: MainAxisSize.min, children: [
              icon(Icons.close_rounded, l.commonCancel,
                  () => manager.cancel(task.id)),
            ]);
          case TaskStatus.failed:
          case TaskStatus.cancelled:
            return Row(mainAxisSize: MainAxisSize.min, children: [
              primaryIcon(Icons.refresh_rounded, l.commonRetry,
                  () => manager.retry(task.id)),
              icon(Icons.close_rounded, l.libraryRemove,
                  () => DownloadsActions.removeEntry(context, ref, task)),
            ]);
          case TaskStatus.completed:
            final path = task.filePath;
            final isDir = path != null &&
                FileSystemEntity.typeSync(path) ==
                    FileSystemEntityType.directory;
            return Row(mainAxisSize: MainAxisSize.min, children: [
              if (path != null)
                primaryIcon(
                  isDir ? Icons.folder_rounded : Icons.play_arrow_rounded,
                  isDir ? l.downloadsOpenFolder : l.commonOpen,
                  () => DownloadsActions.open(context, ref, task),
                ),
              PopupMenuButton<_RowAction>(
                tooltip: l.commonMore,
                padding: EdgeInsets.zero,
                iconSize: compact ? 20 : 24,
                onSelected: (action) {
                  switch (action) {
                    case _RowAction.open:
                      DownloadsActions.open(context, ref, task);
                    case _RowAction.openFolder:
                      if (path != null) PlatformActions.openFolder(path);
                    case _RowAction.reveal:
                      if (path != null) PlatformActions.revealInFolder(path);
                    case _RowAction.again:
                      DownloadsActions.redownload(context, ref, task);
                    case _RowAction.copy:
                      DownloadsActions.copyLink(context, task);
                    case _RowAction.stopSharing:
                      if (path != null) aria2.stopSharing(path);
                    case _RowAction.remove:
                      DownloadsActions.removeEntry(context, ref, task);
                    case _RowAction.delete:
                      DownloadsActions.deleteFile(context, ref, task);
                  }
                },
                itemBuilder: (context) => [
                  if (path != null)
                    PopupMenuItem(
                      value: isDir ? _RowAction.openFolder : _RowAction.open,
                      child: ListTile(
                        leading: Icon(isDir
                            ? Icons.folder_rounded
                            : Icons.play_arrow_rounded),
                        title:
                            Text(isDir ? l.downloadsOpenFolder : l.commonOpen),
                      ),
                    ),
                  if (path != null && PlatformActions.canRevealInFolder)
                    PopupMenuItem(
                      value: _RowAction.reveal,
                      child: ListTile(
                        leading: const Icon(Icons.folder_open_rounded),
                        title: Text(l.commonShowInFolder),
                      ),
                    ),
                  PopupMenuItem(
                    value: _RowAction.again,
                    child: ListTile(
                      leading: const Icon(Icons.replay_rounded),
                      title: Text(l.commonDownloadAgain),
                    ),
                  ),
                  PopupMenuItem(
                    value: _RowAction.copy,
                    child: ListTile(
                      leading: const Icon(Icons.link_rounded),
                      title: Text(l.commonCopyLink),
                    ),
                  ),
                  if (sharing)
                    PopupMenuItem(
                      value: _RowAction.stopSharing,
                      child: ListTile(
                        leading: const Icon(Icons.stop_circle_outlined),
                        title: Text(l.libraryStopSharing),
                      ),
                    ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: _RowAction.remove,
                    child: ListTile(
                      leading: const Icon(Icons.playlist_remove_rounded),
                      title: Text(l.libraryRemove),
                    ),
                  ),
                  if (path != null)
                    PopupMenuItem(
                      value: _RowAction.delete,
                      child: ListTile(
                        leading: Icon(Icons.delete_outline_rounded,
                            color: Theme.of(context).colorScheme.error),
                        title: Text(l.libraryDeleteFile,
                            style: TextStyle(
                                color: Theme.of(context).colorScheme.error)),
                      ),
                    ),
                ],
              ),
            ]);
        }
      },
    );
  }
}

// ---------------------------------------------------------------- details

class _TaskDetails extends ConsumerStatefulWidget {
  const _TaskDetails({
    super.key,
    required this.taskId,
    this.controller,
    this.onClose,
  });

  final String taskId;
  final ScrollController? controller;
  final VoidCallback? onClose;

  @override
  ConsumerState<_TaskDetails> createState() => _TaskDetailsState();
}

class _TaskDetailsState extends ConsumerState<_TaskDetails> {
  bool _updatingEngine = false;

  bool _canTryAsFile(DownloadTask task) {
    final failure = task.failure;
    if (task.spec.kind != DownloadKind.media || failure == null) return false;
    return failure.kind == EngineErrorKind.unsupportedUrl ||
        failure.kind == EngineErrorKind.noMedia;
  }

  bool _canUpdateEngine(DownloadTask task) {
    final failure = task.failure;
    if (task.spec.kind != DownloadKind.media || failure == null) return false;
    return const {
      EngineErrorKind.botCheck,
      EngineErrorKind.formatUnavailable,
      EngineErrorKind.noMedia,
      EngineErrorKind.unexpectedOutput,
      EngineErrorKind.signInRequired,
      EngineErrorKind.unknown,
    }.contains(failure.kind);
  }

  Future<void> _updateAndRetry(DownloadTask task) async {
    setState(() => _updatingEngine = true);
    final ok = await ref.read(componentsProvider.notifier).updateYtDlp();
    if (!mounted) return;
    setState(() => _updatingEngine = false);
    if (ok) {
      ref.read(downloadManagerProvider.notifier).retry(task.id);
    } else {
      showSnack(context, context.l10n.downloadsUpdateFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = ref.watch(downloadManagerProvider);
    final task = tasks.where((t) => t.id == widget.taskId).firstOrNull;
    if (task == null) return const SizedBox(height: 120);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = context.l10n;
    final aria2 = ref.watch(aria2Provider);
    return ValueListenableBuilder<Map<String, String>>(
      valueListenable: aria2.seeding,
      builder: (context, seeding, _) {
        final sharing = task.status == TaskStatus.completed &&
            task.filePath != null &&
            seeding.containsKey(task.filePath);
        final path = task.filePath;
        final isDir = path != null &&
            FileSystemEntity.typeSync(path) == FileSystemEntityType.directory;
        final failure = task.failure;
        return ListView(
          controller: widget.controller,
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: SelectableText(task.title,
                    textDirection: contentDirection(task.title),
                    style: theme.textTheme.titleLarge),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: l.commonDismiss,
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close_rounded),
                ),
            ]),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: _StatusBadge(task: task, sharing: sharing),
            ),
            const SizedBox(height: 8),
            SelectableText(task.spec.url,
                textDirection: TextDirection.ltr,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 6),
            Text(
              [
                l.summary(task.spec),
                if (task.meta.uploader != null) task.meta.uploader!,
                if (task.fileSize != null) context.fmt.bytes(task.fileSize),
              ].join(' · '),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            if (task.spec.kind == DownloadKind.file)
              TransferDetails(taskId: task.id, path: task.filePath),
            if (failure != null) ...[
              ErrorPanel(
                message: l.engineError(failure),
                details: l.errorDetails(failure),
                onRetry: () {
                  ref.read(downloadManagerProvider.notifier).retry(task.id);
                },
                extraAction: () {
                  final actions = <Widget>[
                    if (_canUpdateEngine(task))
                      TextButton.icon(
                        onPressed: _updatingEngine
                            ? null
                            : () => _updateAndRetry(task),
                        icon: _updatingEngine
                            ? const SizedBox.square(
                                dimension: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.system_update_rounded, size: 18),
                        label: Text(_updatingEngine
                            ? l.downloadsUpdatingEngine
                            : l.downloadsUpdateAndRetry),
                        style: TextButton.styleFrom(
                            foregroundColor: scheme.onErrorContainer),
                      ),
                    if (_canTryAsFile(task))
                      TextButton.icon(
                        onPressed: () {
                          ref
                              .read(downloadManagerProvider.notifier)
                              .tryAsFile(task.id);
                          showSnack(context, l.commonAddedToQueue);
                        },
                        icon: const Icon(Icons.insert_drive_file_outlined,
                            size: 18),
                        label: Text(l.downloadsTryAsFile),
                        style: TextButton.styleFrom(
                            foregroundColor: scheme.onErrorContainer),
                      ),
                  ];
                  if (actions.isEmpty) return null;
                  return Wrap(spacing: 4, runSpacing: 4, children: actions);
                }(),
              ),
            ],
            if (path != null) ...[
              const SizedBox(height: 16),
              Text(l.queueSavedTo, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              SelectableText(path, textDirection: TextDirection.ltr),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.tonalIcon(
                  onPressed: () => DownloadsActions.open(context, ref, task),
                  icon: Icon(isDir
                      ? Icons.folder_rounded
                      : Icons.play_arrow_rounded),
                  label: Text(isDir ? l.downloadsOpenFolder : l.commonOpen),
                ),
                if (PlatformActions.canRevealInFolder)
                  OutlinedButton.icon(
                    onPressed: () => PlatformActions.revealInFolder(path),
                    icon: const Icon(Icons.folder_open_rounded),
                    label: Text(l.commonShowInFolder),
                  ),
                if (sharing)
                  OutlinedButton.icon(
                    onPressed: () => aria2.stopSharing(path),
                    icon: const Icon(Icons.stop_circle_outlined, size: 18),
                    label: Text(l.libraryStopSharing),
                  ),
              ]),
            ],
            const SizedBox(height: 20),
            Text(l.queueLog, style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                task.log.isEmpty ? l.queueNoOutput : task.log.join('\n'),
                textDirection: task.log.isEmpty ? null : TextDirection.ltr,
                style: monoStyle.copyWith(fontSize: 12, height: 1.4),
              ),
            ),
          ],
        );
      },
    );
  }
}
