import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/theme/motion.dart';
import '../../core/theme/theme.dart';
import '../../data/providers.dart';
import '../../data/settings.dart';
import '../../engine/file_probe.dart';
import '../../engine/models.dart';
import '../../l10n/l10n.dart';
import '../../shell.dart';
import '../../widgets/common.dart';
import '../queue/download_manager.dart';

/// A lightweight multi-link picker: no network lookups, just classify each
/// pasted link and queue the ones that are ticked.
Future<bool?> showBatchSheet(BuildContext context, List<String> urls) {
  if (urls.isEmpty) return Future.value(false);
  final wide = MediaQuery.sizeOf(context).width >= 720;
  if (wide) {
    return showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620, maxHeight: 680),
          child: BatchSheet(urls: urls, inDialog: true),
        ),
      ),
    );
  }
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      maxChildSize: 0.95,
      minChildSize: 0.45,
      builder: (context, scroll) =>
          BatchSheet(urls: urls, scrollController: scroll),
    ),
  );
}

class BatchSheet extends ConsumerStatefulWidget {
  const BatchSheet({
    super.key,
    required this.urls,
    this.inDialog = false,
    this.scrollController,
  });

  final List<String> urls;
  final bool inDialog;
  final ScrollController? scrollController;

  @override
  ConsumerState<BatchSheet> createState() => _BatchSheetState();
}

class _BatchSheetState extends ConsumerState<BatchSheet> {
  late final Set<int> _selected;
  late DownloadMode _mode;
  late VideoQuality _quality;
  late AudioFormat _audio;

  @override
  void initState() {
    super.initState();
    _selected = {for (var i = 0; i < widget.urls.length; i++) i};
    final s = ref.read(settingsProvider);
    _mode = s.defaultMode;
    _quality = s.defaultQuality;
    _audio = s.defaultAudioFormat;
  }

  bool _isFile(String url) => isMagnet(url) || looksLikeFile(url);

  String _fileTitle(String url) {
    if (isMagnet(url)) return magnetFile(url).name;
    final last =
        Uri.tryParse(url)?.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    final name = last == null ? null : p.basename(last);
    return (name == null || name.trim().isEmpty) ? url : name;
  }

  DownloadSpec _mediaSpec(String url, AppSettings settings) => DownloadSpec(
        url: url,
        mode: _mode,
        quality: _quality,
        audioFormat: _audio,
        connections: settings.useAria2c ? settings.connections : null,
      );

  DownloadSpec _fileSpec(String url, AppSettings settings) => DownloadSpec(
        url: url,
        kind: DownloadKind.file,
        connections: isTorrent(url) ? null : settings.connections,
      );

  void _selectAll() {
    setState(() {
      _selected.addAll([for (var i = 0; i < widget.urls.length; i++) i]);
    });
  }

  void _selectNone() {
    setState(_selected.clear);
  }

  void _download() {
    final settings = ref.read(settingsProvider);
    final items = <(DownloadSpec, MediaMeta)>[];
    final indices = _selected.toList()..sort();
    for (final i in indices) {
      final url = widget.urls[i];
      if (_isFile(url)) {
        final title = _fileTitle(url);
        final isMagnetUrl = isMagnet(url);
        items.add((
          _fileSpec(url, settings),
          isMagnetUrl
              ? MediaMeta(title: title)
              : MediaMeta(
                  title: title,
                  uploader: Uri.tryParse(url)?.host,
                ),
        ));
      } else {
        items.add((_mediaSpec(url, settings), const MediaMeta()));
      }
    }
    if (items.isEmpty) return;
    ref.read(downloadManagerProvider.notifier).enqueueAll(items);
    final tabs = ref.read(tabProvider.notifier);
    final l = context.l10n;
    showSnack(
      context,
      l.itemsAddedToQueue(items.length),
      actionLabel: l.commonView,
      onAction: () => tabs.go(AppTab.downloads),
    );
    Navigator.of(context).pop(true);
  }

  IconData _rowIcon(String url) {
    if (isMagnet(url) || isTorrent(url)) return Icons.grain_rounded;
    if (looksLikeFile(url)) return Icons.insert_drive_file_outlined;
    return _mode == DownloadMode.audio
        ? Icons.music_note_rounded
        : Icons.movie_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = context.l10n;
    final count = _selected.length;
    final allSelected = count == widget.urls.length;
    final hasMedia = widget.urls.any((u) => !_isFile(u));
    final body = <Widget>[
      Text(l.batchTitle(widget.urls.length),
          style: theme.textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text(
        l.batchHint,
        style: theme.textTheme.bodyMedium
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
          child: Text(
            l.sheetSelectedOf(count, widget.urls.length),
            style: theme.textTheme.titleSmall?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        TextButton(
          onPressed: allSelected ? null : _selectAll,
          child: Text(l.sheetSelectAll),
        ),
        TextButton(
          onPressed: count == 0 ? null : _selectNone,
          child: Text(l.sheetSelectNone),
        ),
      ]),
      const SizedBox(height: 4),
      Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 280),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: widget.urls.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              indent: 52,
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
            itemBuilder: (context, i) {
              final url = widget.urls[i];
              final isFile = _isFile(url);
              final title = isFile ? _fileTitle(url) : url;
              final host = isMagnet(url) ? null : Uri.tryParse(url)?.host;
              final subtitle = [
                _kindLabel(context, url),
                if (isFile && host != null && host.isNotEmpty) host,
              ].join(' · ');
              return CheckboxListTile(
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _selected.contains(i),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _selected.add(i);
                  } else {
                    _selected.remove(i);
                  }
                }),
                secondary: Icon(
                  _rowIcon(url),
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                title: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    title,
                    textDirection:
                        isFile ? contentDirection(title) : TextDirection.ltr,
                    maxLines: isFile ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(fontWeight: FontWeight.w500),
                  ),
                ),
                subtitle: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              );
            },
          ),
        ),
      ),
      if (hasMedia) ...[
        const SizedBox(height: 20),
        SegmentedButton<DownloadMode>(
          segments: [
            ButtonSegment(
              value: DownloadMode.video,
              icon: const Icon(Icons.movie_rounded),
              label: Text(l.sheetVideo),
            ),
            ButtonSegment(
              value: DownloadMode.audio,
              icon: const Icon(Icons.music_note_rounded),
              label: Text(l.sheetAudioOnly),
            ),
          ],
          selected: {_mode},
          onSelectionChanged: (v) => setState(() => _mode = v.first),
        ),
        const SizedBox(height: 16),
        Text(
          _mode == DownloadMode.video ? l.sheetQuality : l.sheetFormat,
          style: theme.textTheme.titleSmall,
        ),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: Motion.of(context, Motion.short),
          layoutBuilder: (current, previous) => Stack(
            alignment: AlignmentDirectional.topStart,
            children: [...previous, ?current],
          ),
          child: Wrap(
            key: ValueKey(_mode),
            spacing: 8,
            runSpacing: 8,
            children: _mode == DownloadMode.video
                ? [
                    for (final q in VideoQuality.values)
                      ChoiceChip(
                        label: Text(l.quality(q)),
                        selected: _quality == q,
                        onSelected: (_) => setState(() => _quality = q),
                      ),
                  ]
                : [
                    for (final a in AudioFormat.values)
                      ChoiceChip(
                        label: Text(l.audio(a)),
                        selected: _audio == a,
                        onSelected: (_) => setState(() => _audio = a),
                      ),
                  ],
          ),
        ),
      ],
    ];

    return Material(
      type: MaterialType.transparency,
      child: Column(children: [
        Expanded(
          child: ListView(
            controller: widget.scrollController,
            padding: EdgeInsets.fromLTRB(24, widget.inDialog ? 24 : 8, 24, 12),
            children: body,
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 12, 24, widget.inDialog ? 24 : 16),
            child: SizedBox(
              width: double.infinity,
              height: 58,
              child: FilledButton.icon(
                onPressed: count == 0 ? null : _download,
                icon: const Icon(Icons.download_rounded),
                label: Text(count == 0
                    ? l.sheetSelectSomething
                    : l.sheetDownloadItems(count)),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  String _kindLabel(BuildContext context, String url) {
    final l = context.l10n;
    if (isMagnet(url)) return l.summaryTorrent;
    if (looksLikeFile(url)) {
      return isTorrent(url) ? l.summaryTorrent : l.summaryFile;
    }
    return l.summary(_mediaSpec(url, ref.read(settingsProvider)));
  }
}
