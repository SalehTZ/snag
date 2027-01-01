import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/settings.dart';
import 'file_probe.dart';
import 'models.dart';
import 'output_parser.dart';
import 'ytdlp_engine.dart';

/// Plain file downloads through aria2: one aria2c per app run, driven over
/// JSON-RPC on localhost so pause, resume and progress are structured
/// answers instead of scraped console lines.
class Aria2 {
  Aria2(this._engine, {http.Client? client})
      : _client = client ?? http.Client();

  final YtDlpEngine _engine;
  final http.Client _client;
  Future<Uri>? _endpoint;
  String _secret = '';
  final _gids = <String, String>{};
  final _cancelled = <String>{};
  final _pauseRequested = <String>{};
  final _probes = <String, String>{};
  final _seeding = ValueNotifier(const <String, String>{});

  /// Finished torrents still uploading: their gids, by result path.
  ValueListenable<Map<String, String>> get seeding => _seeding;

  @visibleForTesting
  static Duration pollInterval = const Duration(seconds: 1);

  /// How often Snag checks whether aria2 is done sharing.
  @visibleForTesting
  static Duration sharingInterval = const Duration(seconds: 10);

  Stream<EngineEvent> download({
    required DownloadSpec spec,
    required AppSettings settings,
    required String outputDir,
    required String taskId,
  }) async* {
    if (_cancelled.remove(taskId)) throw const CancelledException();
    final connections = spec.connections ?? settings.connections;
    var gid = await _add(settings, spec.url, {
      'dir': outputDir,
      'split': '$connections',
      'max-connection-per-server': '$connections',
      'min-split-size': '1M',
      // Torrents only; aria2 also stops once the share ratio reaches 1.0.
      'seed-time': '${settings.seedHours * 60}',
      if (settings.rateLimit?.trim().isNotEmpty ?? false)
        'max-download-limit': settings.rateLimit!.trim(),
      ..._proxy(settings),
      if (spec.files case final files?) 'select-file': files.join(','),
    });
    _gids[taskId] = gid;
    if (_cancelled.remove(taskId)) {
      await _tryCall(settings, 'aria2.forceRemove', [gid]);
      throw const CancelledException();
    }
    if (_pauseRequested.remove(taskId)) {
      await _tryCall(settings, 'aria2.forcePause', [gid]);
    }

    String? path;
    var files = const <String>[];
    try {
      while (true) {
        final s = await _call(settings, 'aria2.tellStatus', [
          gid,
          ['status', 'totalLength', 'completedLength', 'downloadSpeed',
           'errorCode', 'errorMessage', 'dir', 'files', 'bittorrent',
           'followedBy', 'seeder'],
        ]) as Map<String, dynamic>;
        final found = resultPath(s);
        if (found != null && found != path) {
          path = found;
          files = filePaths(s);
          // The server's or torrent's own name wins over the link's.
          yield MetaEvent(MediaMeta(title: p.basename(found)));
        }
        switch (s['status']) {
          case 'active' when s['seeder'] == 'true' && path != null:
            // Downloaded and now sharing: done for the queue, and aria2
            // keeps uploading until seed-time or the ratio runs out.
            _seeding.value = {..._seeding.value, path: gid};
            unawaited(_watchSharing());
            yield FileEvent(path);
            return;
          case 'active' || 'waiting':
            final progress = progressFrom(s);
            unawaited(_engine.trackFile(taskId,
                title: path == null ? null : p.basename(path),
                fraction: progress.fraction));
            yield ProgressEvent(progress);
          case 'complete':
            // A magnet's metadata, or a .torrent fetched over HTTP, hands
            // over to the real download under a new gid.
            final next = (s['followedBy'] as List?)?.firstOrNull;
            if (next == null) {
              yield FileEvent(path ?? '');
              return;
            }
            unawaited(_tryCall(settings, 'aria2.removeDownloadResult', [gid]));
            gid = _gids[taskId] = '$next';
          case 'error':
            throw failure(s['errorCode'], s['errorMessage']);
          case 'removed':
            for (final f in files) {
              await _deleteQuietly(f);
            }
            if (path != null) await _deleteQuietly('$path.aria2');
            throw const CancelledException();
          // 'paused': nothing moves; keep asking until resumed.
        }
        await Future<void>.delayed(pollInterval);
      }
    } finally {
      _gids.remove(taskId);
      _pauseRequested.remove(taskId);
      _cancelled.remove(taskId);
      unawaited(_engine.untrackFile(taskId));
      if (!_seeding.value.containsValue(gid)) {
        unawaited(_tryCall(settings, 'aria2.removeDownloadResult', [gid]));
      }
    }
  }

  /// The files inside a torrent or magnet, for picking some of them.
  /// aria2 fetches the metadata and pauses before downloading anything;
  /// [stopFiles] abandons the wait.
  Future<List<TorrentFile>> torrentFiles(
      String url, AppSettings settings) async {
    final dir = await _metadataDir();
    // A torrent aria2 is handed whole has its file list at once.
    final whole = url.startsWith('file:') || await _savedMetadata(url) != null;
    var gid = await _add(settings, url, {
      'dir': dir,
      if (whole) 'pause': 'true' else 'pause-metadata': 'true',
      // Kept for the real download, see _savedMetadata.
      'bt-save-metadata': 'true',
      'follow-torrent': 'mem',
      ..._proxy(settings),
    });
    _probes[url] = gid;
    try {
      if (whole) {
        final files = await _call(settings, 'aria2.getFiles', [gid]);
        return torrentFilesFrom(files as List, dir);
      }
      while (_probes[url] == gid) {
        final s = await _call(settings, 'aria2.tellStatus', [
          gid,
          ['status', 'followedBy', 'errorCode', 'errorMessage'],
        ]) as Map<String, dynamic>;
        switch (s['status']) {
          case 'error':
            throw failure(s['errorCode'], s['errorMessage']);
          case 'removed':
            throw const CancelledException();
          case 'complete':
            final next = (s['followedBy'] as List?)?.firstOrNull;
            if (next == null) {
              throw EngineException(EngineErrorKind.unknown,
                  raw: 'not a torrent');
            }
            unawaited(_tryCall(settings, 'aria2.removeDownloadResult', [gid]));
            gid = _probes[url] = '$next';
            final files = await _call(settings, 'aria2.getFiles', [gid]);
            return torrentFilesFrom(files as List, dir);
        }
        await Future<void>.delayed(pollInterval);
      }
      throw const CancelledException();
    } finally {
      if (_probes[url] == gid) _probes.remove(url);
      await _dropProbe(settings, gid);
    }
  }

  /// Stops [torrentFiles] for [url], if it is still waiting.
  Future<void> stopFiles(String url, AppSettings settings) async {
    final gid = _probes.remove(url);
    if (gid != null) await _dropProbe(settings, gid);
  }

  /// Removes a probe and waits until aria2 lets go of its info hash, or the
  /// real download of the same torrent would be refused as a duplicate.
  Future<void> _dropProbe(AppSettings settings, String gid) async {
    await _tryCall(settings, 'aria2.forceRemove', [gid]);
    for (var i = 0; i < 20; i++) {
      try {
        final s = await _call(settings, 'aria2.tellStatus', [gid, ['status']])
            as Map<String, dynamic>;
        if (s['status'] != 'active' && s['status'] != 'paused' &&
            s['status'] != 'waiting') {
          break;
        }
      } catch (_) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _tryCall(settings, 'aria2.removeDownloadResult', [gid]);
  }

  /// Adds [url] to aria2 and returns its gid. A .torrent Snag keeps on disk,
  /// or a magnet's saved metadata, goes in by content: aria2 can't open
  /// file:// links, and a magnet need not ask peers for its metadata twice.
  Future<String> _add(
      AppSettings settings, String url, Map<String, String> options) async {
    final saved = await _savedMetadata(url);
    final torrent = url.startsWith('file:')
        ? await _readTorrent(url)
        : saved == null
            ? null
            : base64Encode(saved);
    return await (torrent != null
        ? _call(settings, 'aria2.addTorrent',
            [torrent, const <String>[], options])
        : _call(settings, 'aria2.addUri', [
            [url],
            options
          ])) as String;
  }

  static Future<String> _metadataDir() => getTemporaryDirectory().then(
      (d) => p.join(d.path, 'torrents'),
      onError: (_) => p.join(Directory.systemTemp.path, 'snag-torrents'));

  /// The .torrent aria2 saved while [torrentFiles] read a magnet.
  static Future<List<int>?> _savedMetadata(String url) async {
    final hash = btihHex(url);
    if (hash == null) return null;
    try {
      return await File(p.join(await _metadataDir(), '$hash.torrent'))
          .readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static Map<String, String> _proxy(AppSettings settings) {
    final proxy = settings.proxy?.trim() ?? '';
    return proxy.startsWith('http') ? {'all-proxy': proxy} : const {};
  }

  /// Stops uploading [path], e.g. before it is deleted; the files stay.
  Future<void> stopSharing(String path) async {
    final gid = _seeding.value[path];
    if (gid == null) return;
    _seeding.value = {..._seeding.value}..remove(path);
    final endpoint = _endpoint;
    if (endpoint == null) return;
    try {
      await _post(await endpoint, 'aria2.forceRemove', [gid]);
    } catch (_) {} // Already done sharing.
  }

  /// Stops every torrent that is still uploading.
  Future<void> stopAllSharing() =>
      Future.wait([for (final path in _seeding.value.keys) stopSharing(path)]);

  bool _watching = false;

  /// Drops torrents from [seeding] once aria2 is done with them, after
  /// seed-time or the share ratio runs out.
  Future<void> _watchSharing() async {
    if (_watching) return;
    _watching = true;
    try {
      while (_seeding.value.isNotEmpty) {
        await Future<void>.delayed(sharingInterval);
        final endpoint = _endpoint;
        for (final MapEntry(key: path, value: gid)
            in _seeding.value.entries.toList()) {
          try {
            final s = await _post(await endpoint!, 'aria2.tellStatus', [
              gid,
              ['status'],
            ]) as Map<String, dynamic>;
            if (s['status'] == 'active') continue;
            unawaited(_post(await endpoint, 'aria2.removeDownloadResult', [gid])
                .catchError((_) => null));
          } catch (_) {} // aria2 is gone, and the torrent with it.
          if (_seeding.value[path] == gid) {
            _seeding.value = {..._seeding.value}..remove(path);
          }
        }
      }
    } finally {
      _watching = false;
    }
  }

  /// What aria2 knows now about a download, for its details sheet: by
  /// [taskId] while it downloads, by [path] while it shares. Null once
  /// aria2 has let go of it; never starts aria2.
  Future<TransferStats?> stats({String? taskId, String? path}) async {
    final gid = _gids[taskId] ?? _seeding.value[path];
    final endpoint = _endpoint;
    if (gid == null || endpoint == null) return null;
    try {
      final uri = await endpoint;
      final s = await _post(uri, 'aria2.tellStatus', [
        gid,
        ['totalLength', 'completedLength', 'uploadLength', 'downloadSpeed',
         'uploadSpeed', 'connections', 'numSeeders', 'bitfield', 'numPieces',
         'pieceLength', 'infoHash', 'bittorrent', 'files', 'dir'],
      ]) as Map<String, dynamic>;
      final links = await _post(uri,
          s['infoHash'] == null ? 'aria2.getServers' : 'aria2.getPeers',
          [gid]) as List;
      return transferStatsFrom(s, links);
    } catch (_) {
      return null; // Done or removed between two polls.
    }
  }

  /// Applies a new speed limit to downloads already in progress; future
  /// downloads pick it up from the settings. Null or empty means unlimited.
  Future<void> setSpeedLimit(String? limit) async {
    final endpoint = _endpoint;
    if (endpoint == null) return;
    final value = (limit == null || limit.trim().isEmpty) ? '0' : limit.trim();
    final gids = <String>{..._gids.values, ..._seeding.value.values};
    final uri = await endpoint;
    for (final gid in gids) {
      try {
        await _post(uri, 'aria2.changeOption', [
          gid,
          {'max-download-limit': value},
        ]);
      } catch (_) {}
    }
  }

  Future<void> pause(String taskId) async {
    if (!_gids.containsKey(taskId)) {
      _pauseRequested.add(taskId);
      return;
    }
    await _onGid(taskId, 'aria2.forcePause');
  }

  Future<void> resume(String taskId) async {
    _pauseRequested.remove(taskId);
    await _onGid(taskId, 'aria2.unpause');
  }

  Future<void> cancel(String taskId) async {
    // Not added yet: download() removes it as soon as it has a gid.
    if (!_gids.containsKey(taskId)) {
      _cancelled.add(taskId);
      return;
    }
    await _onGid(taskId, 'aria2.forceRemove');
  }

  Future<void> _onGid(String taskId, String method) async {
    final gid = _gids[taskId];
    final endpoint = _endpoint;
    if (gid == null || endpoint == null) return;
    await _post(await endpoint, method, [gid]);
  }

  // ------------------------------------------------------------ rpc

  Future<Object?> _call(
      AppSettings settings, String method, List<Object?> params) async {
    final endpoint = _endpoint ??= _start(settings);
    try {
      return await _post(await endpoint, method, params);
    } on SocketException {
      // aria2c is gone (killed, crashed): start a fresh one next time.
      if (identical(_endpoint, endpoint)) _endpoint = null;
      throw EngineException(EngineErrorKind.engineStart, raw: 'aria2 stopped');
    }
  }

  Future<void> _tryCall(
      AppSettings settings, String method, List<Object?> params) async {
    try {
      await _call(settings, method, params);
    } catch (_) {}
  }

  Future<Object?> _post(Uri uri, String method, List<Object?> params) async {
    final res = await _client.post(
      uri,
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'jsonrpc': '2.0',
        'id': 'snag',
        'method': method,
        'params': ['token:$_secret', ...params],
      }),
    );
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final error = body['error'];
    if (error is Map) {
      throw EngineException(EngineErrorKind.unknown,
          raw: '${error['message']}', details: '$method: ${res.body}');
    }
    return body['result'];
  }

  Future<Uri> _start(AppSettings settings) async {
    Object? lastError;
    // The kernel can hand the chosen port to another process between our
    // bind/close and aria2c binding it; retry with a fresh port.
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        return await _startOnce(settings);
      } catch (e) {
        lastError = e;
        _endpoint = null;
      }
    }
    throw lastError is EngineException
        ? lastError
        : EngineException(EngineErrorKind.engineStart, raw: '$lastError');
  }

  Future<Uri> _startOnce(AppSettings settings) async {
    try {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = socket.port;
      await socket.close();
      final rng = Random.secure();
      _secret = List.generate(16, (_) => rng.nextInt(256).toRadixString(16))
          .join();
      final cookies = settings.cookiesFile?.trim() ?? '';
      final state = await getApplicationSupportDirectory()
          .then<String?>((d) => d.path, onError: (_) => null);
      await _engine.startAria2([
        '--enable-rpc',
        '--rpc-listen-all=false',
        '--rpc-listen-port=$port',
        '--rpc-secret=$_secret',
        // Dies with Snag, whichever way Snag ends.
        '--stop-with-process=$pid',
        '--continue=true',
        '--auto-file-renaming=true',
        '--file-allocation=none',
        '--max-concurrent-downloads=16',
        '--console-log-level=warn',
        '--summary-interval=0',
        // Torrents: seed-time is set per download from Settings; keep the
        // DHT between runs for magnets.
        if (state != null) '--dht-file-path=${p.join(state, 'dht.dat')}',
        // shortcut: cookies are read once per aria2 run; a changed cookie
        // file applies after a restart of Snag.
        if (cookies.isNotEmpty) '--load-cookies=$cookies',
      ], settings);
      final uri = Uri.parse('http://127.0.0.1:$port/jsonrpc');
      for (var i = 0; i < 50; i++) {
        try {
          await _post(uri, 'aria2.getVersion', const []);
          return uri;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        } on http.ClientException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      throw EngineException(EngineErrorKind.engineStart,
          raw: 'aria2 did not answer on port $port');
    } catch (_) {
      _endpoint = null;
      rethrow;
    }
  }

  static Future<String> _readTorrent(String url) async {
    try {
      return base64Encode(await File.fromUri(Uri.parse(url)).readAsBytes());
    } on FileSystemException catch (e) {
      throw EngineException(EngineErrorKind.fileGone, details: '$e');
    }
  }

  static Future<void> _deleteQuietly(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }
}

/// Where a download lands: the file, or a multi-file torrent's folder.
/// Null until aria2 knows (a magnet still fetching its metadata).
String? resultPath(Map<String, dynamic> s) {
  final paths = filePaths(s);
  if (paths.isEmpty) return null;
  final name = ((s['bittorrent'] as Map?)?['info'] as Map?)?['name'];
  if (paths.length > 1 && name is String && name.isNotEmpty) {
    return p.join('${s['dir']}', name);
  }
  return paths.first;
}

/// The real files of a download, without aria2's metadata placeholders.
List<String> filePaths(Map<String, dynamic> s) => [
      for (final f in (s['files'] as List?) ?? const [])
        if ('${(f as Map)['path']}' case final path
            when path.isNotEmpty && !path.startsWith('[METADATA]'))
          path,
    ];

/// One file inside a torrent; [index] is what aria2's select-file takes.
typedef TorrentFile = ({int index, String path, int size});

/// An `aria2.getFiles` answer for a torrent saved under [dir], with paths
/// inside the torrent's own folder.
List<TorrentFile> torrentFilesFrom(List<Object?> files, String dir) {
  final paths = [
    for (final f in files) p.relative('${(f as Map)['path']}', from: dir)
  ];
  // A multi-file torrent keeps everything in one folder named after it.
  final strip = paths.length > 1;
  return [
    for (final (i, f) in files.indexed)
      (
        index: int.parse('${(f as Map)['index']}'),
        path: strip ? p.joinAll(p.split(paths[i]).skip(1)) : paths[i],
        size: int.tryParse('${f['length']}') ?? 0,
      ),
  ];
}

/// One `aria2.tellStatus` answer as Snag's progress.
ProgressUpdate progressFrom(Map<String, dynamic> s) {
  final total = int.tryParse('${s['totalLength']}') ?? 0;
  final done = int.tryParse('${s['completedLength']}') ?? 0;
  final speed = int.tryParse('${s['downloadSpeed']}') ?? 0;
  return ProgressUpdate(
    status: 'downloading',
    downloaded: done,
    // aria2 says 0 until the server has told it the size.
    total: total > 0 ? total : null,
    speed: speed > 0 ? speed.toDouble() : null,
    eta: total > 0 && speed > 0 ? (total - done) / speed : null,
  );
}

/// One peer of a torrent, or one connection of a plain download.
typedef TransferLink = ({String label, int down, int up, double? progress});

/// A live look inside one aria2 download.
@immutable
class TransferStats {
  const TransferStats({
    required this.total,
    required this.done,
    required this.uploaded,
    required this.down,
    required this.up,
    required this.connections,
    required this.pieces,
    required this.pieceLength,
    required this.links,
    this.seeders,
    this.infoHash,
    this.created,
    this.comment,
    this.files = const [],
  });

  final int total, done, uploaded, down, up, connections, pieceLength;

  /// Which pieces aria2 has, in order.
  final List<bool> pieces;

  /// Fastest first.
  final List<TransferLink> links;

  // Torrents only.
  final int? seeders;
  final String? infoHash;
  final DateTime? created;
  final String? comment;
  final List<({String path, int length, int done})> files;

  bool get isTorrent => infoHash != null;
  double? get ratio => done > 0 ? uploaded / done : null;
}

/// `aria2.tellStatus` plus `getPeers` (torrents) or `getServers` (the rest).
TransferStats transferStatsFrom(Map<String, dynamic> s, List<Object?> links) {
  int n(Object? v) => int.tryParse('$v') ?? 0;
  final pieceCount = n(s['numPieces']);
  final bt = s['bittorrent'] as Map?;
  final comment = '${bt?['comment'] ?? ''}'.trim();
  final dir = '${s['dir']}';
  return TransferStats(
    total: n(s['totalLength']),
    done: n(s['completedLength']),
    uploaded: n(s['uploadLength']),
    down: n(s['downloadSpeed']),
    up: n(s['uploadSpeed']),
    connections: n(s['connections']),
    pieces: bitfield(s['bitfield'] as String?, pieceCount),
    pieceLength: n(s['pieceLength']),
    seeders: s['infoHash'] == null ? null : n(s['numSeeders']),
    infoHash: s['infoHash'] as String?,
    created: bt?['creationDate'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(n(bt!['creationDate']) * 1000),
    comment: comment.isEmpty ? null : comment,
    files: [
      if (bt != null)
        for (final f in (s['files'] as List?) ?? const [])
          if ((f as Map)['selected'] != 'false')
            (
              path: p.relative('${f['path']}', from: dir),
              length: n(f['length']),
              done: n(f['completedLength']),
            ),
    ],
    links: [
      for (final l in links.cast<Map>())
        if (l['servers'] case final List servers)
          // getServers: one entry per open connection, grouped by file.
          for (final c in servers.cast<Map>())
            (
              label: Uri.tryParse('${c['currentUri']}')?.host ?? '',
              down: n(c['downloadSpeed']),
              up: 0,
              progress: null,
            )
        else
          (
            label: '${l['ip']}',
            down: n(l['downloadSpeed']),
            up: n(l['uploadSpeed']),
            progress: pieceCount == 0
                ? null
                : bitfield(l['bitfield'] as String?, pieceCount)
                        .where((b) => b)
                        .length /
                    pieceCount,
          ),
    ]..sort((a, b) => (b.down + b.up).compareTo(a.down + a.up)),
  );
}

/// aria2's hex bitfield as one flag per piece; the high bit is piece 0.
List<bool> bitfield(String? hex, int count) {
  final bits = <bool>[];
  for (final c in (hex ?? '').split('')) {
    final v = int.tryParse(c, radix: 16) ?? 0;
    for (var b = 3; b >= 0; b--) {
      bits.add(v >> b & 1 == 1);
    }
  }
  return List.generate(count, (i) => i < bits.length && bits[i]);
}

/// The 40-char lowercase hex info hash of a magnet's `xt=urn:btih:...`,
/// accepting both hex and RFC 4648 base32 representations.
String? btihHex(String? magnet) {
  if (magnet == null || !isMagnet(magnet)) return null;
  final values = Uri.tryParse(magnet)?.queryParametersAll['xt'] ?? const [];
  for (final value in values) {
    final lower = value.toLowerCase();
    if (!lower.startsWith('urn:btih:')) continue;
    final hash = value.substring('urn:btih:'.length).trim();
    if (hash.length == 40 && RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(hash)) {
      return hash.toLowerCase();
    }
    if (hash.length == 32) {
      final decoded = decodeBase32(hash);
      if (decoded != null) return decoded;
    }
  }
  return null;
}

/// Decodes RFC 4648 base32 (case-insensitive, optional padding) to lowercase
/// hex bytes. Null when the text isn't valid base32.
String? decodeBase32(String input) {
  final clean = input.toUpperCase().replaceAll('=', '');
  if (clean.isEmpty) return null;
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var buffer = 0;
  var bits = 0;
  final bytes = <int>[];
  for (final char in clean.split('')) {
    final v = alphabet.indexOf(char);
    if (v < 0) return null;
    buffer = (buffer << 5) | v;
    bits += 5;
    if (bits >= 8) {
      bits -= 8;
      bytes.add((buffer >> bits) & 0xff);
    }
  }
  if (bytes.isEmpty) return null;
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// aria2's exit codes (see its manual, "EXIT STATUS") in Snag's terms.
EngineException failure(Object? code, Object? message) {
  final kind = switch (int.tryParse('$code')) {
    2 || 5 || 6 || 19 => EngineErrorKind.network,
    3 || 4 || 24 => EngineErrorKind.fileGone,
    9 || 15 || 16 || 17 => EngineErrorKind.folderNotWritable,
    _ => EngineErrorKind.unknown,
  };
  return EngineException(kind,
      raw: message == null ? null : '$message',
      details: 'aria2 error $code: $message');
}
