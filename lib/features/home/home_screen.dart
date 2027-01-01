import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/app_info.dart';
import '../../core/format.dart';
import '../../core/platform_actions.dart';
import '../../core/theme/motion.dart';
import '../../core/theme/theme.dart';
import '../../data/providers.dart';
import '../../engine/file_probe.dart';
import '../../engine/models.dart';
import '../../engine/ytdlp_engine.dart';
import '../../l10n/l10n.dart';
import '../../shell.dart';
import '../../widgets/common.dart';
import '../../widgets/shapes.dart';
import '../download_sheet/batch_sheet.dart';
import '../download_sheet/download_sheet.dart';
import '../download_sheet/file_sheet.dart';
import '../queue/download_manager.dart';
import '../settings/support_card.dart';
import '../setup/components_controller.dart';
import 'recent_strip.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _fetching = false;
  bool _dragging = false;
  EngineException? _error;
  String? _clipboardUrl;
  String? _dismissedClipboard;
  int _request = 0;
  String? _lookupId;
  bool _updatingEngine = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(() => setState(() {}));
    _checkClipboard();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeIncoming());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkClipboard();
  }

  Future<void> _checkClipboard() async {
    if (!ref.read(settingsProvider).autoPaste) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final url = extractUrl(data?.text);
      if (!mounted) return;
      setState(() => _clipboardUrl =
          url != null && url != _dismissedClipboard && url != _controller.text
              ? url
              : null);
    } catch (_) {}
  }

  void _consumeIncoming() {
    final urls = ref.read(incomingUrlProvider);
    if (urls.isEmpty) return;
    ref.read(incomingUrlProvider.notifier).consume();
    // A .torrent opened with Snag, copied out by the platform side.
    if (urls.length == 1 && urls.first.startsWith('file:')) {
      _openTorrentFile(Uri.parse(urls.first).toFilePath());
      return;
    }
    _controller.text = urls.join('\n');
    _fetch();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    final urls = extractUrls(text);
    final value = urls.isEmpty ? text : urls.join('\n');
    if (value == null || value.isEmpty) {
      if (mounted) showSnack(context, context.l10n.homeClipboardEmpty);
      return;
    }
    _controller.text = value;
    setState(() => _clipboardUrl = null);
  }

  String? get _url {
    final text = _controller.text.trim();
    if (text.isEmpty) return null;
    return extractUrl(text) ?? (text.contains('.') ? 'https://$text' : null);
  }

  Future<void> _fetch() async {
    final pasted = extractUrls(_controller.text);
    if (pasted.length > 1) return _openBatch(pasted);
    final url = _url;
    if (url == null) {
      setState(() => _error = EngineException(EngineErrorKind.invalidLink));
      return;
    }
    // Get the keyboard out of the way of the sheet and the nav bar.
    _focus.unfocus();
    final request = ++_request;
    final lookupId = 'lookup-$request';
    _lookupId = lookupId;
    setState(() {
      _fetching = true;
      _error = null;
    });
    final settings = ref.read(settingsProvider);
    try {
      // A magnet, or a link to a .zip or .apk: skip the seconds yt-dlp
      // spends saying no.
      final file = isMagnet(url)
          ? magnetFile(url)
          : looksLikeFile(url)
              ? await probeFile(url, proxy: settings.proxy)
              : null;
      if (!mounted || request != _request) return;
      if (file != null) return await _offer(url, showFileSheet(context, file));

      final MediaInfo info;
      try {
        info = await ref
            .read(engineProvider)
            .fetchInfo(url, settings, requestId: lookupId);
      } on EngineException catch (e) {
        if (e.kind != EngineErrorKind.unsupportedUrl &&
            e.kind != EngineErrorKind.noMedia) {
          rethrow;
        }
        // Not a media page; maybe a plain file. If not, yt-dlp's answer stands.
        final file =
            await probeFile(url, proxy: settings.proxy).catchError((_) => null);
        if (file == null) rethrow;
        if (!mounted || request != _request) return;
        return await _offer(url, showFileSheet(context, file));
      }
      if (!mounted || request != _request) return;
      await _offer(url, showDownloadSheet(context, info));
    } on CancelledException {
      return;
    } catch (e) {
      if (!mounted || request != _request) return;
      setState(() {
        _fetching = false;
        _lookupId = null;
        _error = e is EngineException
            ? e
            : EngineException(EngineErrorKind.unknown, raw: '$e');
      });
    }
  }

  /// Shows [sheet] and clears the box once something was queued from it.
  Future<void> _offer(String url, Future<bool?> sheet) async {
    setState(() {
      _fetching = false;
      _lookupId = null;
    });
    final queued = await sheet;
    if (queued == true && mounted) {
      _controller.clear();
      _dismissedClipboard = url;
      setState(() => _clipboardUrl = null);
    }
  }

  Future<void> _openBatch(List<String> urls) async {
    _focus.unfocus();
    final request = ++_request;
    setState(() {
      _fetching = false;
      _lookupId = null;
      _error = null;
    });
    final queued = await showBatchSheet(context, urls);
    if (queued == true && mounted && request == _request) {
      _controller.clear();
      _dismissedClipboard = urls.first;
      setState(() {
        _clipboardUrl = null;
        _error = null;
      });
    }
  }

  void _cancelFetch() {
    _request++;
    final lookup = _lookupId;
    _lookupId = null;
    if (lookup != null) {
      unawaited(ref.read(engineProvider).cancel(lookup).catchError((_) {}));
    }
    setState(() => _fetching = false);
  }

  String? _fileNameFromUrl(String url) {
    final last = Uri.tryParse(url)
        ?.pathSegments
        .where((s) => s.isNotEmpty)
        .lastOrNull;
    if (last == null || last.trim().isEmpty) return null;
    return p.basename(Uri.decodeComponent(last));
  }

  void _enqueueQuick(String url, MediaMeta meta, DownloadSpec spec) {
    _focus.unfocus();
    ref.read(downloadManagerProvider.notifier).enqueue(spec, meta);
    _controller.clear();
    _dismissedClipboard = url;
    setState(() {
      _clipboardUrl = null;
      _error = null;
    });
    showSnack(context, context.l10n.commonAddedToQueue,
        actionLabel: context.l10n.commonView,
        onAction: () => ref.read(tabProvider.notifier).go(AppTab.downloads));
  }

  /// Skip the options sheet: queue straight away with the user's defaults.
  void _quickDownload() {
    final pasted = extractUrls(_controller.text);
    if (pasted.length > 1) {
      _openBatch(pasted);
      return;
    }
    final url = _url;
    if (url == null) {
      _fetch();
      return;
    }
    final s = ref.read(settingsProvider);
    if (isMagnet(url)) {
      final file = magnetFile(url);
      return _enqueueQuick(
        url,
        MediaMeta(title: file.name),
        DownloadSpec(url: url, kind: DownloadKind.file),
      );
    }
    if (looksLikeFile(url)) {
      final name = _fileNameFromUrl(url) ?? url;
      return _enqueueQuick(
        url,
        MediaMeta(title: name, uploader: Uri.tryParse(url)?.host),
        DownloadSpec(url: url, kind: DownloadKind.file),
      );
    }
    _enqueueQuick(
      url,
      const MediaMeta(),
      DownloadSpec(
        url: url,
        mode: s.defaultMode,
        quality: s.defaultQuality,
        audioFormat: s.defaultAudioFormat,
      ),
    );
  }

  bool _canUpdateEngine(EngineException e) => const {
        EngineErrorKind.botCheck,
        EngineErrorKind.formatUnavailable,
        EngineErrorKind.noMedia,
        EngineErrorKind.unexpectedOutput,
        EngineErrorKind.signInRequired,
        EngineErrorKind.unknown,
      }.contains(e.kind);

  Future<void> _updateEngineAndRetry() async {
    setState(() => _updatingEngine = true);
    final ok = await ref.read(componentsProvider.notifier).updateYtDlp();
    if (!mounted) return;
    setState(() => _updatingEngine = false);
    if (ok) {
      await _fetch();
    } else if (mounted) {
      showSnack(context, context.l10n.downloadsUpdateFailed);
    }
  }

  Future<void> _pickTorrent() async {
    final picked = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: const ['torrent']);
    if (picked == null) return;
    await _openTorrent(picked.name, await picked.readAsBytes());
  }

  Future<void> _openTorrentFile(String path) async {
    try {
      await _openTorrent(p.basename(path), await File(path).readAsBytes());
    } on FileSystemException {
      if (mounted) showSnack(context, context.l10n.homeNotTorrent);
    }
  }

  Future<void> _openTorrent(String name, List<int> bytes) async {
    final file = await keepTorrent(name, bytes);
    if (!mounted) return;
    if (file == null) {
      showSnack(context, context.l10n.homeNotTorrent);
      return;
    }
    await showFileSheet(context, file);
  }

  void _onDrop(DropDoneDetails details) {
    setState(() => _dragging = false);
    final torrent = details.files
        .where((f) => f.path.toLowerCase().endsWith('.torrent'))
        .firstOrNull;
    if (torrent != null) {
      _openTorrentFile(torrent.path);
      return;
    }
    final text = details.rawText ??
        details.files.map((f) => f.path).join(' ');
    final urls = extractUrls(text);
    if (urls.isEmpty) {
      showSnack(context, context.l10n.homeDropNotLink);
      return;
    }
    _controller.text = urls.join('\n');
    _fetch();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(incomingUrlProvider, (_, next) {
      if (next.isNotEmpty) _consumeIncoming();
    });

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = context.l10n;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 600;
    final hasText = _controller.text.trim().isNotEmpty;
    final downloads = ref.watch(completedDownloadsProvider).length;
    final askForSupport = shouldAskForSupport(
        downloads: downloads,
        askedAt: ref.watch(settingsProvider.select((s) => s.supportAskedAt)));

    final content = ReadableWidth(
      maxWidth: 720,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: compact ? 40 : 88),
            _Wordmark(compact: compact, meaning: l.brandMeaning),
            const SizedBox(height: 12),
            Text(
              l.homeSubtitle,
              style: theme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurfaceVariant, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 32),
            _UrlField(
              controller: _controller,
              focusNode: _focus,
              enabled: !_fetching,
              onSubmit: _fetch,
              onPaste: _paste,
              onClear: () {
                _controller.clear();
                setState(() => _error = null);
              },
            ),
            _ClipboardSuggestion(
              url: _clipboardUrl,
              onUse: () {
                _controller.text = _clipboardUrl!;
                setState(() => _clipboardUrl = null);
                _fetch();
              },
              onDismiss: () => setState(() {
                _dismissedClipboard = _clipboardUrl;
                _clipboardUrl = null;
              }),
            ),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(
                child: _SnagButton(
                  fetching: _fetching,
                  enabled: hasText,
                  onPressed: _fetching ? _cancelFetch : _fetch,
                ),
              ),
              const SizedBox(width: 12),
              Tooltip(
                message: l.homeQuickDownload,
                child: SizedBox.square(
                  dimension: 64,
                  child: IconButton.filledTonal(
                    onPressed: hasText && !_fetching ? _quickDownload : null,
                    icon: const Icon(Icons.bolt_rounded, size: 28),
                    style: IconButton.styleFrom(
                      shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusLg - 8)),
                    ),
                  ),
                ),
              ),
            ]),
            AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.spatial,
              child: _error == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: ErrorPanel(
                        message: l.engineError(_error!),
                        details: l.errorDetails(_error!),
                        onRetry: _fetch,
                        extraAction: _canUpdateEngine(_error!)
                            ? TextButton.icon(
                                onPressed: _updatingEngine
                                    ? null
                                    : _updateEngineAndRetry,
                                icon: _updatingEngine
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2))
                                    : const Icon(Icons.system_update_rounded,
                                        size: 18),
                                label: Text(_updatingEngine
                                    ? l.downloadsUpdatingEngine
                                    : l.downloadsUpdateAndRetry),
                                style: TextButton.styleFrom(
                                    foregroundColor:
                                        Theme.of(context).colorScheme
                                            .onErrorContainer),
                              )
                            : null,
                      ),
                    ),
            ),
            AnimatedSize(
              duration: Motion.of(context, Motion.medium),
              curve: Motion.spatial,
              child: !askForSupport
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: SupportCard(
                        onClose: () => ref
                            .read(settingsProvider.notifier)
                            .update((s) =>
                                s.copyWith(supportAskedAt: downloads)),
                      ),
                    ),
            ),
            const SizedBox(height: 40),
            const RecentStrip(),
            const SizedBox(height: 24),
            Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: _fetching ? null : _pickTorrent,
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: Text(l.homeOpenTorrent),
                  ),
                  TextButton.icon(
                    onPressed: () =>
                        PlatformActions.openLink(AppInfo.supportedSitesUrl),
                    icon: const Icon(Icons.public_rounded, size: 18),
                    label: Text(l.homeSupportedSites),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );

    final page = Scaffold(
      body: SafeArea(child: SingleChildScrollView(child: content)),
    );

    if (!isDesktop) return page;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _onDrop,
      child: Stack(children: [
        page,
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _dragging ? 1 : 0,
            duration: Motion.of(context, Motion.short),
            child: Container(
              color: scheme.primaryContainer.withValues(alpha: 0.92),
              alignment: Alignment.center,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ShapeIcon(
                  icon: Icons.add_link_rounded,
                  color: scheme.primary,
                  iconColor: scheme.onPrimary,
                ),
                const SizedBox(height: 24),
                Text(l.homeDropTitle,
                    style: theme.textTheme.headlineMedium
                        ?.copyWith(color: scheme.onPrimaryContainer)),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}

class _UrlField extends StatelessWidget {
  const _UrlField({
    required this.controller,
    required this.focusNode,
    required this.enabled,
    required this.onSubmit,
    required this.onPaste,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final VoidCallback onSubmit;
  final VoidCallback onPaste;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasText = controller.text.isNotEmpty;
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      autofocus: isDesktop,
      minLines: 1,
      maxLines: 3,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.go,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) => onSubmit(),
      // Links are always left-to-right, even in an RTL UI.
      textDirection: TextDirection.ltr,
      style: theme.textTheme.titleMedium,
      decoration: InputDecoration(
        hintText: 'https://...',
        hintTextDirection: TextDirection.ltr,
        prefixIcon: const Padding(
          padding: EdgeInsetsDirectional.only(start: 20, end: 8),
          child: Icon(Icons.link_rounded),
        ),
        suffixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: hasText
              ? IconButton(
                  tooltip: context.l10n.commonClear,
                  onPressed: enabled ? onClear : null,
                  icon: const Icon(Icons.close_rounded),
                )
              : TextButton.icon(
                  onPressed: enabled ? onPaste : null,
                  icon: const Icon(Icons.content_paste_rounded, size: 18),
                  label: Text(context.l10n.homePaste),
                ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      ),
    );
  }
}

class _ClipboardSuggestion extends StatelessWidget {
  const _ClipboardSuggestion({
    required this.url,
    required this.onUse,
    required this.onDismiss,
  });

  final String? url;
  final VoidCallback onUse;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedSize(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.spatial,
      alignment: Alignment.topLeft,
      child: url == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Material(
                color: scheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  onTap: onUse,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 4, 8),
                    child: Row(children: [
                      Icon(Icons.content_paste_go_rounded,
                          color: scheme.onTertiaryContainer, size: 20),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(context.l10n.homeClipboardTitle,
                                style: theme.textTheme.labelLarge?.copyWith(
                                    color: scheme.onTertiaryContainer)),
                            Text(
                              url!,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onTertiaryContainer),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: context.l10n.commonDismiss,
                        onPressed: onDismiss,
                        icon: Icon(Icons.close_rounded,
                            color: scheme.onTertiaryContainer),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
    );
  }
}

/// The hero button. Morphs into a loader while fetching (and then acts as
/// a cancel button).
class _SnagButton extends StatelessWidget {
  const _SnagButton({
    required this.fetching,
    required this.enabled,
    required this.onPressed,
  });

  final bool fetching;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedContainer(
      duration: Motion.of(context, Motion.medium),
      curve: Motion.spatial,
      height: 64,
      child: FilledButton(
        onPressed: enabled || fetching ? onPressed : null,
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
              borderRadius:
                  BorderRadius.circular(fetching ? AppTheme.radiusMd : 100)),
          textStyle: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.short),
          child: fetching
              ? Row(
                  key: const ValueKey('loading'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MorphingLoader(size: 26, color: scheme.onPrimary),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Text(context.l10n.homeLookingUp,
                          textAlign: TextAlign.center),
                    ),
                  ],
                )
              : Row(
                  key: const ValueKey('idle'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.south_rounded),
                    const SizedBox(width: 10),
                    Text(context.l10n.homeSnagButton),
                  ],
                ),
        ),
      ),
    );
  }
}

/// "Snag." is a name and never translated. Next to it, a small gloss says
/// what the word means in the user's language (empty in English).
class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.compact, required this.meaning});
  final bool compact;
  final String meaning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final display =
        compact ? theme.textTheme.displayMedium : theme.textTheme.displayLarge;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 16,
      runSpacing: 8,
      children: [
        Text.rich(
          TextSpan(children: [
            const TextSpan(text: AppInfo.name),
            TextSpan(text: '.', style: TextStyle(color: scheme.primary)),
          ]),
          textDirection: TextDirection.ltr,
          // The brand is always set in its Latin display face, in any UI.
          style: display?.copyWith(
            color: scheme.onSurface,
            fontFamily: AppTheme.latinFont,
            fontWeight: FontWeight.w800,
            letterSpacing: compact ? -1.2 : -1.5,
            height: 1.0,
          ),
        ),
        if (meaning.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: compact ? 8 : 12),
            child: Tooltip(
              message: '${AppInfo.name} = $meaning',
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  meaning,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

