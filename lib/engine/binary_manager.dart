import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum Component {
  ytDlp('yt-dlp'),
  ffmpeg('ffmpeg'),
  deno('Deno'),
  aria2c('aria2');

  const Component(this.label);

  /// Product name; never translated.
  final String label;
}

enum InstallStage { starting, downloading, unpacking, updating }

enum ComponentSource { managed, system, custom, missing }

class ComponentStatus {
  const ComponentStatus(this.component, this.source, {this.path, this.version});
  final Component component;
  final ComponentSource source;
  final String? path;
  final String? version;

  bool get available => source != ComponentSource.missing;
}

/// Download progress for a component install: 0..1, or null if unknown.
typedef InstallProgress = void Function(double? fraction, InstallStage stage);

/// Thrown when a downloaded helper binary doesn't match its official SHA-256.
class ChecksumException implements Exception {
  const ChecksumException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Finds, downloads and updates the desktop helper binaries. Everything lives
/// in `<app support>/bin`, so nothing touches system directories.
class BinaryManager {
  BinaryManager({http.Client? client, Directory? binDirectory})
      : _client = client ?? http.Client(),
        _binDir = binDirectory;

  final http.Client _client;
  Directory? _binDir;

  static String get _exe => Platform.isWindows ? '.exe' : '';
  static const _headers = {
    'User-Agent': 'Snag',
    'Accept': 'application/vnd.github+json',
  };

  Future<Directory> binDir() async {
    if (_binDir != null) return _binDir!;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'bin'));
    await dir.create(recursive: true);
    return _binDir = dir;
  }

  Future<String> managedPath(Component c) async {
    final dir = (await binDir()).path;
    return switch (c) {
      Component.ytDlp => p.join(dir, 'yt-dlp$_exe'),
      Component.ffmpeg => p.join(dir, 'ffmpeg$_exe'),
      Component.deno => p.join(dir, 'deno$_exe'),
      Component.aria2c => p.join(dir, 'aria2c$_exe'),
    };
  }

  /// Resolution order: user override, then Snag-managed copy, then PATH.
  Future<ComponentStatus> resolve(Component c, {String? override}) async {
    if (override != null && override.trim().isNotEmpty) {
      final exists = await File(override).exists();
      return ComponentStatus(
          c, exists ? ComponentSource.custom : ComponentSource.missing,
          path: exists ? override : null);
    }
    final managed = await managedPath(c);
    if (await File(managed).exists()) {
      return ComponentStatus(c, ComponentSource.managed, path: managed);
    }
    final system = await _which(switch (c) {
      Component.ytDlp => 'yt-dlp',
      Component.ffmpeg => 'ffmpeg',
      Component.deno => 'deno',
      Component.aria2c => 'aria2c',
    });
    if (system != null) {
      return ComponentStatus(c, ComponentSource.system, path: system);
    }
    return ComponentStatus(c, ComponentSource.missing);
  }

  Future<ComponentStatus> withVersion(ComponentStatus s) async {
    if (s.path == null) return s;
    final realArgs =
        s.component == Component.ffmpeg ? ['-version'] : ['--version'];
    try {
      final r = await Process.run(s.path!, realArgs)
          .timeout(const Duration(seconds: 15));
      final first = '${r.stdout}'.trim().split('\n').first;
      final version = switch (s.component) {
        Component.ytDlp => first,
        Component.ffmpeg =>
          RegExp(r'ffmpeg version (\S+)').firstMatch(first)?.group(1) ?? first,
        Component.deno =>
          RegExp(r'deno (\S+)').firstMatch(first)?.group(1) ?? first,
        Component.aria2c =>
          RegExp(r'aria2 version (\S+)').firstMatch(first)?.group(1) ?? first,
      };
      return ComponentStatus(s.component, s.source,
          path: s.path, version: version);
    } catch (_) {
      return s;
    }
  }

  // ---------------------------------------------------------------- install

  Future<void> install(Component c,
      {InstallProgress? onProgress, bool nightly = false}) async {
    switch (c) {
      case Component.ytDlp:
        final asset = _ytDlpAsset();
        final sumsUri = Uri.parse(nightly
            ? 'https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/latest/download/SHA2-256SUMS'
            : 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS');
        final sums = parseSha256Sums(await _getText(sumsUri));
        final expected = sums[asset];
        if (expected == null) {
          throw Exception('Official SHA2-256SUMS has no entry for $asset');
        }
        final base = nightly
            ? 'https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/latest/download'
            : 'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
        final target = await managedPath(c);
        await _download(Uri.parse('$base/$asset'), target, expected, onProgress);
        await _makeExecutable(target);
      case Component.deno:
        final asset = _denoAsset();
        final info = await _githubAsset('denoland/deno', asset);
        final archive = p.join((await binDir()).path, 'deno.zip');
        await _download(Uri.parse(info.url), archive, info.sha256, onProgress);
        await _extractPicking(archive, {'deno$_exe'}, onProgress);
      case Component.ffmpeg:
        await _installFfmpeg(onProgress);
      case Component.aria2c:
        final archive = p.join((await binDir()).path, 'aria2.zip');
        if (Platform.isWindows) {
          const url =
              'https://github.com/aria2/aria2/releases/download/release-1.37.0/'
              'aria2-1.37.0-win-64bit-build1.zip';
          // aria2 1.37.0 predates GitHub's asset digest field; pinned release.
          const sha =
              '67d015301eef0b612191212d564c5bb0a14b5b9c4796b76454276a4d28d9b288';
          await _download(Uri.parse(url), archive, sha, onProgress);
        } else if (Platform.isLinux) {
          final arch = Abi.current() == Abi.linuxArm64 ? 'aarch64' : 'x86_64';
          final asset = 'aria2-$arch-linux-musl_static.zip';
          final info = await _githubAsset('abcfy2/aria2-static-build', asset);
          await _download(Uri.parse(info.url), archive, info.sha256, onProgress);
        } else {
          throw UnsupportedError(
              'There is no ready-made aria2 for macOS. Install it with Homebrew '
              '(brew install aria2) and Snag will find it.');
        }
        await _extractPicking(archive, {'aria2c$_exe'}, onProgress);
    }
  }

  Future<void> _installFfmpeg(InstallProgress? onProgress) async {
    if (Platform.isMacOS) {
      final arm = Abi.current() == Abi.macosArm64;
      final asset = arm ? 'ffmpeg-macos-arm64.tar.gz' : 'ffmpeg-macos-x64.tar.gz';
      final info = await _githubAsset('vanloctech/ffmpeg-macos', asset);
      final archive = p.join((await binDir()).path, asset);
      await _download(Uri.parse(info.url), archive, info.sha256, onProgress);
      await _extractPicking(archive, {'ffmpeg', 'ffprobe'}, onProgress);
      return;
    }
    final asset = switch (Abi.current()) {
      Abi.linuxArm64 => 'ffmpeg-master-latest-linuxarm64-gpl.tar.xz',
      Abi.windowsArm64 => 'ffmpeg-master-latest-winarm64-gpl.zip',
      _ when Platform.isWindows => 'ffmpeg-master-latest-win64-gpl.zip',
      _ => 'ffmpeg-master-latest-linux64-gpl.tar.xz',
    };
    final info =
        await _githubAsset('yt-dlp/FFmpeg-Builds', asset, tag: 'latest');
    final archive = p.join((await binDir()).path, asset);
    await _download(Uri.parse(info.url), archive, info.sha256, onProgress);
    await _extractPicking(archive, {'ffmpeg$_exe', 'ffprobe$_exe'}, onProgress);
  }

  /// yt-dlp can update itself in place when it is the standalone binary.
  Future<String> updateYtDlp(String path, {bool nightly = false}) async {
    final r = await Process.run(
      path,
      ['--update-to', nightly ? 'nightly' : 'stable'],
      environment: _utf8Env,
    ).timeout(const Duration(minutes: 3));
    final out = '${r.stdout}\n${r.stderr}'.trim();
    if (r.exitCode != 0) throw Exception(out);
    final line = out
        .split('\n')
        .lastWhere((l) => l.trim().isNotEmpty, orElse: () => out);
    return line.trim();
  }

  static const _utf8Env = {'PYTHONIOENCODING': 'utf-8', 'PYTHONUTF8': '1'};

  // ---------------------------------------------------------------- helpers

  String _ytDlpAsset() => switch (Abi.current()) {
        Abi.windowsX64 || Abi.windowsArm64 => 'yt-dlp.exe',
        Abi.windowsIA32 => 'yt-dlp_x86.exe',
        Abi.macosArm64 || Abi.macosX64 => 'yt-dlp_macos',
        Abi.linuxArm64 => 'yt-dlp_linux_aarch64',
        Abi.linuxArm => 'yt-dlp_linux_armv7l',
        _ => 'yt-dlp_linux',
      };

  String _denoAsset() {
    final target = switch (Abi.current()) {
      Abi.windowsX64 || Abi.windowsArm64 => 'x86_64-pc-windows-msvc',
      Abi.macosArm64 => 'aarch64-apple-darwin',
      Abi.macosX64 => 'x86_64-apple-darwin',
      Abi.linuxArm64 => 'aarch64-unknown-linux-gnu',
      _ => 'x86_64-unknown-linux-gnu',
    };
    return 'deno-$target.zip';
  }

  /// A GitHub release asset's download URL plus its official SHA-256 digest.
  Future<({String url, String sha256})> _githubAsset(
      String repo, String asset, {String? tag}) async {
    final api = tag == null
        ? 'https://api.github.com/repos/$repo/releases/latest'
        : 'https://api.github.com/repos/$repo/releases/tags/$tag';
    final body = await _getText(Uri.parse(api));
    final json = jsonDecode(body);
    final assets = (json is Map ? json['assets'] : null) as List?;
    if (assets == null) throw Exception('No release assets for $repo');
    for (final a in assets) {
      if (a is! Map || a['name'] != asset) continue;
      final digest = a['digest'] as String?;
      final url = a['browser_download_url'] as String?;
      if (digest == null || !digest.startsWith('sha256:') || url == null) {
        break;
      }
      return (url: url, sha256: digest.substring('sha256:'.length));
    }
    throw Exception('No official SHA-256 digest for $repo/$asset');
  }

  Future<String> _getText(Uri uri) async {
    final res = await _client.get(uri, headers: _headers);
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode} for $uri', uri: uri);
    }
    return res.body;
  }

  Future<void> _download(Uri uri, String target, String expectedSha256,
      InstallProgress? onProgress) async {
    final tmp = File('$target.part');
    var done = false;
    IOSink? sink;
    try {
      final response = await _client.send(http.Request('GET', uri));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode} for $uri', uri: uri);
      }
      final total = response.contentLength;
      var received = 0;
      final digestSink = _DigestSink();
      final hash = sha256.startChunkedConversion(digestSink);
      sink = tmp.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        hash.add(chunk);
        received += chunk.length;
        onProgress?.call(total != null && total > 0 ? received / total : null,
            InstallStage.downloading);
      }
      await sink.close();
      sink = null;
      hash.close();
      final actual = digestSink.value.toString().toLowerCase();
      final expected = expectedSha256.trim().toLowerCase();
      if (actual != expected) {
        throw ChecksumException(
            'SHA-256 mismatch for ${p.basename(target)}: '
            'expected $expected, got $actual');
      }
      final dest = File(target);
      if (await dest.exists()) await dest.delete();
      await tmp.rename(target);
      done = true;
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (!done) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
      }
    }
  }

  /// Extracts [archivePath] in a background isolate, keeping only files whose
  /// basename is in [wanted] (placed flat in the bin dir), deleting the rest.
  /// Entries with traversal paths are rejected rather than trusted.
  Future<void> _extractPicking(String archivePath, Set<String> wanted,
      InstallProgress? onProgress) async {
    onProgress?.call(null, InstallStage.unpacking);
    final dir = (await binDir()).path;
    try {
      await Isolate.run(
          () => _extractWantedSync(archivePath, wanted.toList(), dir));
      for (final name in wanted) {
        await _makeExecutable(p.join(dir, name));
      }
    } finally {
      await _tryDelete(File(archivePath));
    }
  }

  Future<void> _makeExecutable(String path) async {
    if (Platform.isWindows) return;
    await Process.run('chmod', ['+x', path]);
    if (Platform.isMacOS) {
      // Downloaded binaries get quarantined by Gatekeeper.
      await Process.run('xattr', ['-d', 'com.apple.quarantine', path]);
    }
  }

  Future<void> _tryDelete(FileSystemEntity e) async {
    try {
      if (await e.exists()) await e.delete(recursive: true);
    } catch (_) {}
  }

  static Future<String?> _which(String name) async {
    final paths = (Platform.environment['PATH'] ?? '')
        .split(Platform.isWindows ? ';' : ':')
        .where((d) => d.isNotEmpty)
        .toList();
    // GUI apps on macOS/Linux often start with a minimal PATH.
    if (!Platform.isWindows) {
      paths.addAll([
        '/usr/local/bin',
        '/usr/bin',
        '/opt/homebrew/bin',
        '${Platform.environment['HOME']}/.local/bin',
        '${Platform.environment['HOME']}/.deno/bin',
      ]);
    }
    for (final dir in paths) {
      final candidate = p.join(dir, '$name$_exe');
      if (await File(candidate).exists()) return candidate;
    }
    return null;
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Parses lines like `<64-hex>  filename` from a SHA sums file.
Map<String, String> parseSha256Sums(String text) {
  final out = <String, String>{};
  final pattern = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+?)\s*$');
  for (final line in const LineSplitter().convert(text)) {
    final match = pattern.firstMatch(line.trim());
    if (match != null) {
      out[match.group(2)!] = match.group(1)!.toLowerCase();
    }
  }
  return out;
}

/// Copies only [wantedList] basenames from [archivePath] into [dir].
/// Runs synchronously inside an isolate; refusals leave no files behind.
void _extractWantedSync(
    String archivePath, List<String> wantedList, String dir) {
  final lower = archivePath.toLowerCase();
  final input = InputFileStream(archivePath);
  Archive archive;
  if (lower.endsWith('.zip')) {
    archive = ZipDecoder().decodeStream(input);
  } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
    archive = TarDecoder()
        .decodeStream(const GZipDecoder().decodeLazy(input, verify: true));
  } else if (lower.endsWith('.tar.xz')) {
    archive =
        TarDecoder().decodeStream(XZDecoder().decodeLazy(input, verify: true));
  } else {
    throw Exception('Unsupported archive: ${p.basename(archivePath)}');
  }
  final wanted = wantedList.toSet();
  final found = <String>{};
  Directory(dir).createSync(recursive: true);
  try {
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final name = entry.name.replaceAll('\\', '/');
      // Never honour a path outside the archive root.
      if (name.startsWith('/') || name.split('/').contains('..')) continue;
      final base = p.basename(name);
      if (!wanted.contains(base) || found.contains(base)) continue;
      final bytes = entry.content;
      File(p.join(dir, base)).writeAsBytesSync(bytes, flush: true);
      found.add(base);
    }
    final missing = wanted.difference(found);
    if (missing.isNotEmpty) {
      throw Exception('Archive did not contain ${missing.join(', ')}');
    }
  } finally {
    try {
      input.closeSync();
    } catch (_) {}
  }
}
