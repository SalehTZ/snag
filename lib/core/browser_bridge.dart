import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../data/settings.dart';
import 'app_info.dart';

/// A fresh random pairing token for the browser extension.
String newBridgeToken() {
  final rng = Random.secure();
  return List.generate(20, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
}

typedef UrlSink = FutureOr<void> Function(List<String> urls);

/// Loopback-only HTTP receiver for the "Send to Snag" browser extension.
/// Off unless enabled in Settings; every request that queues a link needs the
/// pairing token, so other local pages cannot add downloads.
class BrowserBridge {
  HttpServer? _server;
  String? _token;
  int? _port;
  UrlSink? _lastSink;
  final ValueNotifier<bool> running = ValueNotifier(false);
  final ValueNotifier<String?> error = ValueNotifier(null);

  bool get isRunning => _server != null;
  int? get port => _port;

  /// Starts or stops the listener to match [settings]. A token shorter than
  /// 16 characters is refused rather than binding an open endpoint.
  Future<void> sync(AppSettings settings, UrlSink sink) async {
    _lastSink = sink;
    final token = settings.browserBridgeToken?.trim() ?? '';
    if (!settings.browserBridgeEnabled || token.length < 16) {
      await stop();
      return;
    }
    final port = settings.browserBridgePort.clamp(1024, 65535);
    if (_server != null && _port == port && _token == token) return;
    await stop();
    await start(port: port, token: token, sink: sink);
  }

  /// Binds [port] (0 picks a free port, used by tests) on 127.0.0.1 only.
  Future<bool> start({
    required int port,
    required String token,
    required UrlSink sink,
  }) async {
    _lastSink = sink;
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

  static void _cors(HttpResponse response) {
    response.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Headers', 'content-type, x-snag-token')
      ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    _cors(response);
    if (request.method == 'OPTIONS') {
      response.statusCode = HttpStatus.noContent;
      await response.close();
      return;
    }
    if (request.method == 'GET' && request.uri.path == '/ping') {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({
        'app': AppInfo.name,
        'version': AppInfo.version,
      }));
      await response.close();
      return;
    }
    if (request.method == 'POST' && request.uri.path == '/add') {
      final supplied = request.headers.value('x-snag-token') ?? '';
      if (_token == null || supplied != _token) {
        response.statusCode = HttpStatus.unauthorized;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'error': 'bad token'}));
        await response.close();
        return;
      }
      final raw = await utf8.decoder.bind(request).join();
      if (raw.length > 64 * 1024) {
        response.statusCode = HttpStatus.requestEntityTooLarge;
        await response.close();
        return;
      }
      Object? body;
      try {
        body = jsonDecode(raw);
      } catch (_) {
        response.statusCode = HttpStatus.badRequest;
        response.write(jsonEncode({'error': 'invalid json'}));
        await response.close();
        return;
      }
      final urls = <String>[];
      if (body is Map) {
        if (body['url'] is String) urls.add(body['url'] as String);
        if (body['urls'] is List) {
          for (final u in (body['urls'] as List)) {
            if (u is String) urls.add(u);
          }
        }
      } else if (body is List) {
        for (final u in body) {
          if (u is String) urls.add(u);
        }
      }
      final accepted = <String>[];
      final seen = <String>{};
      for (final raw in urls) {
        final url = raw.trim();
        if (url.length > 4096) continue;
        final lower = url.toLowerCase();
        if (!(lower.startsWith('http://') ||
            lower.startsWith('https://') ||
            lower.startsWith('magnet:'))) {
          continue;
        }
        if (seen.add(url)) accepted.add(url);
        if (accepted.length >= 50) break;
      }
      if (accepted.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode({'error': 'no valid links'}));
        await response.close();
        return;
      }
      await _lastSink?.call(accepted);
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'accepted': accepted.length}));
      await response.close();
      return;
    }
    response.statusCode = HttpStatus.notFound;
    response.write(jsonEncode({'error': 'not found'}));
    await response.close();
  }
}
