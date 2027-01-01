import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:snag/data/settings.dart';
import 'package:snag/engine/args_builder.dart';
import 'package:snag/engine/aria2.dart';
import 'package:snag/engine/binary_manager.dart';
import 'package:snag/engine/desktop_engine.dart';
import 'package:snag/engine/models.dart';
import 'package:snag/engine/ytdlp_engine.dart';

class _Engine extends YtDlpEngine {
  @override
  bool get allowsBrowserCookies => false;
  @override
  Future<ToolPaths> toolPaths(AppSettings settings) async => const ToolPaths();
  @override
  Future<String> defaultDownloadDir() async => '/tmp';
  @override
  Future<String> runToString(List<String> args, AppSettings settings) async => '';
  @override
  Stream<String> runLines(List<String> a, AppSettings s, String id) =>
      const Stream.empty();
  @override
  Future<void> cancel(String taskId) async {}
  @override
  Future<void> startAria2(List<String> args, AppSettings settings) async {}
  @override
  Future<String?> version(AppSettings settings) async => null;
  @override
  Future<UpdateResult> update(AppSettings settings) async =>
      const UpdateResult(changed: false);
}

void main() {
  test('a cancel clicked before aria2 assigns a gid is not lost', () async {
    final calls = <String>[];
    final addStarted = Completer<void>();
    final addReply = Completer<http.Response>();
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final method = body['method'] as String;
      calls.add(method);
      switch (method) {
        case 'aria2.addUri':
          addStarted.complete();
          return addReply.future;
        case 'aria2.tellStatus':
          return http.Response(
              jsonEncode({'id': 'snag', 'result': {'status': 'active'}}), 200);
        default:
          return http.Response(jsonEncode({'id': 'snag', 'result': 'OK'}), 200);
      }
    });
    final aria2 = Aria2(_Engine(), client: client);
    Object? error;
    final sub = aria2
        .download(
          spec: const DownloadSpec(url: 'https://x.test/a.zip', kind: DownloadKind.file),
          settings: const AppSettings(),
          outputDir: '/d',
          taskId: 't1',
        )
        .listen((_) {}, onError: (Object e) => error = e);

    await addStarted.future;
    await aria2.cancel('t1');
    addReply.complete(http.Response(
        jsonEncode({'id': 'snag', 'result': 'gid1'}), 200));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await sub.cancel();

    expect(error, isA<CancelledException>());
    expect(calls, contains('aria2.forceRemove'));
    expect(calls, isNot(contains('aria2.tellStatus')));
  });

  test('DesktopEngine keeps a cancel clicked before a task starts', () async {
    if (!Platform.isLinux) return;
    final dir = Directory.systemTemp.createTempSync('snag-engine');
    addTearDown(() => dir.deleteSync(recursive: true));
    final bin = Directory(p.join(dir.path, 'bin'))..createSync();
    final binaries = BinaryManager(binDirectory: bin);
    final dummy = File(await binaries.managedPath(Component.ytDlp))
      ..writeAsStringSync('#!/bin/sh\nexit 0\n');
    expect(dummy.existsSync(), isTrue);
    final engine = DesktopEngine(binaries);
    await engine.cancel('t1');
    final stream = engine.runLines(const [], const AppSettings(), 't1');
    await expectLater(stream, emitsError(isA<CancelledException>()));
  });
}
