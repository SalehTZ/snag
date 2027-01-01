import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:snag/engine/binary_manager.dart';

String _hexOf(List<int> bytes) => sha256.convert(bytes).toString();

String _ytDlpAsset() => switch (Abi.current()) {
      Abi.windowsX64 || Abi.windowsArm64 => 'yt-dlp.exe',
      Abi.windowsIA32 => 'yt-dlp_x86.exe',
      Abi.macosArm64 || Abi.macosX64 => 'yt-dlp_macos',
      Abi.linuxArm64 => 'yt-dlp_linux_aarch64',
      Abi.linuxArm => 'yt-dlp_linux_armv7l',
      _ => 'yt-dlp_linux',
    };

void main() {
  group('checksum helpers', () {
    test('parseSha256Sums reads names and lowercase hashes', () {
      final sums = parseSha256Sums(
          '${'A' * 64}  yt-dlp\n${'b' * 64} *yt-dlp_linux\njunk\n');
      expect(sums['yt-dlp'], 'a' * 64);
      expect(sums['yt-dlp_linux'], 'b' * 64);
      expect(sums, hasLength(2));
    });
  });

  group('BinaryManager verification', () {
    late Directory dir;
    late Directory bin;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('snag-bin');
      bin = Directory(p.join(dir.path, 'bin'))..createSync();
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('installs a verified yt-dlp and removes the .part file', () async {
      final asset = _ytDlpAsset();
      final payload = utf8.encode('fake yt-dlp payload');
      final hash = _hexOf(payload);
      final urls = <String>[];
      final client = MockClient((req) async {
        urls.add(req.url.toString());
        if (req.url.toString().endsWith('/SHA2-256SUMS')) {
          return http.Response('$hash  $asset\n', 200);
        }
        if (req.url.toString().endsWith('/$asset')) {
          return http.Response.bytes(payload, 200);
        }
        return http.Response('not found', 404);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      await bins.install(Component.ytDlp);
      final target = await bins.managedPath(Component.ytDlp);
      expect(File(target).readAsBytesSync(), payload);
      expect(File('$target.part').existsSync(), isFalse);
      expect(urls, contains(endsWith('/yt-dlp/releases/latest/download/SHA2-256SUMS')));
      expect(urls, contains(endsWith('/yt-dlp/releases/latest/download/$asset')));
    });

    test('nightly install fetches the nightly sums and binary', () async {
      final asset = _ytDlpAsset();
      final payload = utf8.encode('nightly payload');
      final hash = _hexOf(payload);
      final urls = <String>[];
      final client = MockClient((req) async {
        urls.add(req.url.toString());
        if (req.url.toString().endsWith('/SHA2-256SUMS')) {
          return http.Response('$hash  $asset\n', 200);
        }
        if (req.url.toString().endsWith('/$asset')) {
          return http.Response.bytes(payload, 200);
        }
        return http.Response('not found', 404);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      await bins.install(Component.ytDlp, nightly: true);
      expect(urls, contains(endsWith(
          '/yt-dlp-nightly-builds/releases/latest/download/SHA2-256SUMS')));
      expect(urls, contains(endsWith(
          '/yt-dlp-nightly-builds/releases/latest/download/$asset')));
      expect(File(await bins.managedPath(Component.ytDlp)).readAsBytesSync(),
          payload);
    });

    test('a mismatched hash fails closed and cleans up .part', () async {
      final asset = _ytDlpAsset();
      final client = MockClient((req) async {
        if (req.url.toString().endsWith('/SHA2-256SUMS')) {
          return http.Response('${'0' * 64}  $asset\n', 200);
        }
        return http.Response.bytes(utf8.encode('tampered'), 200);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      final target = await bins.managedPath(Component.ytDlp);
      await expectLater(
          bins.install(Component.ytDlp), throwsA(isA<ChecksumException>()));
      expect(File(target).existsSync(), isFalse);
      expect(File('$target.part').existsSync(), isFalse);
    });

    test('missing official checksum metadata fails closed', () async {
      final client = MockClient((req) async {
        if (req.url.toString().endsWith('/SHA2-256SUMS')) {
          return http.Response('', 200);
        }
        return http.Response.bytes(utf8.encode('payload'), 200);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      final target = await bins.managedPath(Component.ytDlp);
      await expectLater(bins.install(Component.ytDlp), throwsA(anything));
      expect(File(target).existsSync(), isFalse);
      expect(File('$target.part').existsSync(), isFalse);
    });

    test('archive extraction rejects traversal entries (zip-slip)', () async {
      if (!Platform.isLinux) return;
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('../aria2c', utf8.encode('evil')));
      final zip = ZipEncoder().encode(archive);
      final hash = _hexOf(zip);
      final client = MockClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'aria2-x86_64-linux-musl_static.zip',
                    'digest': 'sha256:$hash',
                    'browser_download_url':
                        'https://dl.test/aria2-x86_64-linux-musl_static.zip',
                  }
                ]
              }),
              200);
        }
        return http.Response.bytes(zip, 200);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      await expectLater(
          bins.install(Component.aria2c), throwsA(isA<Exception>()));
      expect(File(p.join(bin.path, 'aria2c')).existsSync(), isFalse);
      expect(File(p.join(dir.path, 'aria2c')).existsSync(), isFalse);
    });

    test('archive extraction keeps wanted binaries from nested paths',
        () async {
      if (!Platform.isLinux) return;
      final payload = utf8.encode('aria2 binary');
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('aria2-1.37.0/aria2c', payload))
        ..addFile(ArchiveFile.bytes('aria2-1.37.0/aria2c.html', utf8.encode('docs')));
      final zip = ZipEncoder().encode(archive);
      final hash = _hexOf(zip);
      final client = MockClient((req) async {
        if (req.url.host == 'api.github.com') {
          return http.Response(
              jsonEncode({
                'assets': [
                  {
                    'name': 'aria2-x86_64-linux-musl_static.zip',
                    'digest': 'sha256:$hash',
                    'browser_download_url':
                        'https://dl.test/aria2-x86_64-linux-musl_static.zip',
                  }
                ]
              }),
              200);
        }
        return http.Response.bytes(zip, 200);
      });
      final bins = BinaryManager(client: client, binDirectory: bin);
      await bins.install(Component.aria2c);
      expect(File(p.join(bin.path, 'aria2c')).readAsBytesSync(), payload);
      expect(File(p.join(bin.path, 'aria2c.html')).existsSync(), isFalse);
    });
  });
}
