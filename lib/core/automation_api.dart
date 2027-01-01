import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/records.dart';
import '../data/settings.dart';
import '../engine/file_probe.dart';
import '../engine/models.dart';
import 'app_info.dart';

/// Provider hooks that connect the HTTP API to Snag's live queue.
class AutomationHooks {
  const AutomationHooks({
    required this.tasks,
    required this.enqueue,
    required this.control,
    required this.controlAll,
  });

  final List<DownloadTask> Function() tasks;
  final List<String> Function(List<(DownloadSpec, MediaMeta)> items) enqueue;

  /// pause, resume, cancel, retry or remove one task id.
  final Future<void> Function(String id, String action) control;

  /// pause-all, resume-all, retry-failed or clear-finished.
  final Future<void> Function(String action) controlAll;
}

/// Loopback-only JSON API for the bundled CLI and MCP server.
/// Off by default; every `/api/*` request needs the pairing token.
class AutomationApi {
  HttpServer? _server;
  String? _token;
  int? _port;
  AutomationHooks? _hooks;
  AppSettings _settings = const AppSettings();
  final ValueNotifier<bool> running = ValueNotifier(false);
  final ValueNotifier<String?> error = ValueNotifier(null);

  bool get isRunning => _server != null;
  int? get port => _port;

  Future<void> sync(AppSettings settings, AutomationHooks hooks) async {
    _hooks = hooks;
    _settings = settings;
    final token = settings.automationToken?.trim() ?? '';
    if (!settings.automationEnabled || token.length < 16) {
      await stop();
      return;
    }
    final port = settings.automationPort.clamp(1024, 65535);
    if (_server != null && _port == port && _token == token) return;
    await stop();
    await start(port: port, token: token, hooks: hooks, settings: settings);
  }

  /// Binds [port] (0 picks a free port, used by tests) on 127.0.0.1 only.
  Future<bool> start({
    required int port,
    required String token,
    required AutomationHooks hooks,
    AppSettings settings = const AppSettings(),
  }) async {
    _hooks = hooks;
    _settings = settings;
    try {
      final server =
          await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: false);
      _server = server;
      _port = server.port;
      _token = token;
      error.value = null;
      running.value = true;
      server.listen((request) {
        _handle(request).catchError((Object e) async {
          try {
            request.response.statusCode = HttpStatus.internalServerError;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'error': '$e'}));
            await request.response.close();
          } catch (_) {}
        });
      }, onError: (Object e) {
        error.value = '$e';
      });
      return true;
    } catch (e) {
      _server = null;
      _port = null;
      _token = null;
      running.value = false;
      error.value = '$e';
      return false;
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    _port = null;
    _token = null;
    running.value = false;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
  }

  bool _authorized(HttpRequest req) {
    final token = _token;
    if (token == null) return false;
    final header = req.headers.value('x-snag-token') ??
        (req.headers.value('authorization')?.startsWith('Bearer ') == true
            ? req.headers.value('authorization')!.substring(7)
            : null);
    return header == token;
  }

  Future<void> _json(HttpResponse r, int status, Object body) async {
    r.statusCode = status;
    r.headers.contentType = ContentType.json;
    r.write(jsonEncode(body));
    await r.close();
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    if (req.method == 'GET' && req.uri.path == '/ping') {
      await _json(res, 200, {'app': AppInfo.name, 'version': AppInfo.version});
      return;
    }
    if (!req.uri.path.startsWith('/api/')) {
      await _json(res, 404, {'error': 'not found'});
      return;
    }
    if (!_authorized(req)) {
      await _json(res, 401, {'error': 'unauthorized'});
      return;
    }
    final parts = req.uri.pathSegments; // api, ...
    try {
      if (req.method == 'GET' && parts.length == 2 && parts[1] == 'downloads') {
        await _list(req, res);
      } else if (req.method == 'POST' && parts.length == 2 && parts[1] == 'downloads') {
        await _add(req, res);
      } else if (req.method == 'GET' && parts.length == 3 && parts[1] == 'downloads') {
        await _detail(parts[2], res);
      } else if (req.method == 'POST' &&
          parts.length == 4 &&
          parts[1] == 'downloads') {
        await _control(parts[2], parts[3], res);
      } else if (req.method == 'POST' &&
          parts.length == 3 &&
          parts[1] == 'actions') {
        await _bulk(parts[2], res);
      } else {
        await _json(res, 404, {'error': 'not found'});
      }
    } on FormatException catch (e) {
      await _json(res, 400, {'error': e.message});
    }
  }

  List<Map<String, Object?>> _tasks() {
    final hooks = _hooks;
    if (hooks == null) return const [];
    return [for (final t in hooks.tasks()) _summary(t)];
  }

  static Map<String, Object?> _summary(DownloadTask t) {
    final p = t.progress;
    return {
      'id': t.id,
      'title': t.title,
      'url': t.spec.url,
      'kind': t.spec.kind.name,
      'status': t.status.name,
      'pausedBySchedule': t.pausedBySchedule,
      'restored': t.restored,
      'progress': p == null
          ? null
          : {
              'fraction': p.fraction,
              'downloaded': p.downloaded,
              'total': p.total,
              'speed': p.speed,
              'eta': p.eta,
            },
      'filePath': t.filePath,
      'size': t.fileSize,
      'outputDir': t.outputDir,
      'error': t.failure?.raw ?? t.failure?.kind.name,
      'createdAt': t.createdAt.toIso8601String(),
      'finishedAt': t.finishedAt?.toIso8601String(),
    };
  }

  Future<void> _list(HttpRequest req, HttpResponse res) async {
    var items = _tasks();
    final status = req.uri.queryParameters['status']?.trim();
    if (status != null && status.isNotEmpty) {
      final wanted = status.split(',').map((s) => s.trim().toLowerCase()).toSet();
      items = items.where((t) => wanted.contains(t['status'])).toList();
    }
    final q = req.uri.queryParameters['q']?.trim().toLowerCase();
    if (q != null && q.isNotEmpty) {
      items = items
          .where((t) =>
              '${t['title']}'.toLowerCase().contains(q) ||
              '${t['url']}'.toLowerCase().contains(q))
          .toList();
    }
    await _json(res, 200, {'count': items.length, 'downloads': items});
  }

  Future<void> _detail(String id, HttpResponse res) async {
    final hooks = _hooks;
    final task =
        hooks?.tasks().where((t) => t.id == id).firstOrNull;
    if (task == null) {
      await _json(res, 404, {'error': 'download not found'});
      return;
    }
    await _json(res, 200, {
      'download': {
        ..._summary(task),
        'spec': {
          'mode': task.spec.mode.name,
          'quality': task.spec.quality.name,
          'audioFormat': task.spec.audioFormat.name,
          'formatId': task.spec.formatId,
          'templateName': task.spec.templateName,
          'connections': task.spec.connections,
        },
        'log': task.log.length > 100
            ? task.log.sublist(task.log.length - 100)
            : task.log,
      }
    });
  }

  Future<void> _add(HttpRequest req, HttpResponse res) async {
    final raw = await utf8.decoder.bind(req).join();
    if (raw.length > 64 * 1024) {
      await _json(res, 413, {'error': 'body too large'});
      return;
    }
    final body = jsonDecode(raw);
    if (body is! Map) throw const FormatException('JSON object expected');
    final urls = <String>[];
    if (body['urls'] is List) {
      for (final u in (body['urls'] as List)) {
        if (u is String) urls.add(u);
      }
    } else if (body['url'] is String) {
      urls.add(body['url'] as String);
    }
    if (urls.isEmpty) throw const FormatException('urls is required');
    if (urls.length > 50) throw const FormatException('at most 50 urls');
    final mode = _mode(body['mode']) ?? _settings.defaultMode;
    final quality = _quality(body['quality']) ?? _settings.defaultQuality;
    final audio = _audioFormat(body['audioFormat']) ?? _settings.defaultAudioFormat;
    final connections = body['connections'] is num
        ? (body['connections'] as num).toInt().clamp(1, 16)
        : null;
    final subtitles = body['subtitles'] is bool ? body['subtitles'] as bool : null;
    final seen = <String>{};
    final items = <(DownloadSpec, MediaMeta)>[];
    for (final rawUrl in urls) {
      final url = rawUrl.trim();
      if (url.isEmpty || url.length > 4096) continue;
      final lower = url.toLowerCase();
      if (!(lower.startsWith('http://') ||
          lower.startsWith('https://') ||
          lower.startsWith('magnet:'))) {
        continue;
      }
      if (!seen.add(url)) continue;
      if (isMagnet(url) || looksLikeFile(url)) {
        final isMagnetUrl = isMagnet(url);
        final title = isMagnetUrl
            ? magnetFile(url).name
            : _fileTitle(url);
        items.add((
          DownloadSpec(url: url, kind: DownloadKind.file, connections: connections),
          MediaMeta(
            title: title,
            uploader: isMagnetUrl ? null : Uri.tryParse(url)?.host,
          ),
        ));
      } else {
        items.add((
          DownloadSpec(
            url: url,
            mode: mode,
            quality: quality,
            audioFormat: audio,
            connections: connections,
            subtitles: subtitles,
          ),
          const MediaMeta(),
        ));
      }
    }
    if (items.isEmpty) throw const FormatException('no valid http(s) or magnet urls');
    final hooks = _hooks;
    final ids = hooks == null ? <String>[] : hooks.enqueue(items);
    await _json(res, 201, {'accepted': ids.length, 'ids': ids});
  }

  static String _fileTitle(String url) {
    final uri = Uri.tryParse(url);
    final last =
        uri?.pathSegments.where((s) => s.isNotEmpty).lastOrNull;
    if (last != null) {
      final decoded = Uri.decodeComponent(last);
      final base = p.basename(decoded);
      if (base.trim().isNotEmpty) return base;
    }
    return uri?.host ?? url;
  }

  static DownloadMode? _mode(Object? value) {
    if (value is! String) return null;
    return switch (value.toLowerCase()) {
      'video' => DownloadMode.video,
      'audio' => DownloadMode.audio,
      _ => null,
    };
  }

  static VideoQuality? _quality(Object? value) {
    if (value is! String) return null;
    return switch (value.toLowerCase()) {
      'best' => VideoQuality.best,
      '4k' || '2160' || '2160p' => VideoQuality.p2160,
      '1440' || '1440p' || '2k' => VideoQuality.p1440,
      '1080' || '1080p' => VideoQuality.p1080,
      '720' || '720p' => VideoQuality.p720,
      '480' || '480p' => VideoQuality.p480,
      '360' || '360p' => VideoQuality.p360,
      _ => null,
    };
  }

  static AudioFormat? _audioFormat(Object? value) {
    if (value is! String) return null;
    return switch (value.toLowerCase()) {
      'best' => AudioFormat.best,
      'mp3' => AudioFormat.mp3,
      'm4a' => AudioFormat.m4a,
      'opus' => AudioFormat.opus,
      'flac' => AudioFormat.flac,
      _ => null,
    };
  }

  static const _singleActions = {'pause', 'resume', 'cancel', 'retry', 'remove'};
  static const _bulkActions = {
    'pause-all',
    'resume-all',
    'retry-failed',
    'clear-finished',
  };

  Future<void> _control(String id, String action, HttpResponse res) async {
    if (!_singleActions.contains(action)) {
      await _json(res, 404, {'error': 'unknown action'});
      return;
    }
    final exists =
        _hooks?.tasks().any((t) => t.id == id) ?? false;
    if (!exists) {
      await _json(res, 404, {'error': 'download not found'});
      return;
    }
    await _hooks!.control(id, action);
    await _json(res, 200, {'ok': true, 'id': id, 'action': action});
  }

  Future<void> _bulk(String action, HttpResponse res) async {
    if (!_bulkActions.contains(action)) {
      await _json(res, 404, {'error': 'unknown action'});
      return;
    }
    final hooks = _hooks;
    if (hooks != null) await hooks.controlAll(action);
    await _json(res, 200, {'ok': true, 'action': action});
  }
}
