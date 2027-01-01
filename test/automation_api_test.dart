import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:snag/core/automation_api.dart';
import 'package:snag/data/records.dart';
import 'package:snag/data/settings.dart';
import 'package:snag/engine/models.dart';

void main() {
  test('automation API requires token, lists, adds, details and controls', () async {
    final tasks = <DownloadTask>[
      DownloadTask(
        id: 'done1',
        spec: const DownloadSpec(url: 'https://example.com/a.zip', kind: DownloadKind.file),
        meta: const MediaMeta(title: 'A file'),
        createdAt: DateTime(2026, 1, 1),
        status: TaskStatus.completed,
        filePath: '/tmp/a.zip',
        fileSize: 123,
        finishedAt: DateTime(2026, 1, 1, 1),
      ),
      DownloadTask(
        id: 'run1',
        spec: const DownloadSpec(url: 'https://youtu.be/x', quality: VideoQuality.p1080),
        meta: const MediaMeta(title: 'A video'),
        createdAt: DateTime(2026, 1, 1),
        status: TaskStatus.running,
        progress: const ProgressUpdate(
            status: 'downloading', downloaded: 5, total: 10, speed: 2, eta: 3),
      ),
    ];
    final added = <(DownloadSpec, MediaMeta)>[];
    final controlled = <String>[];
    final bulk = <String>[];
    final hooks = AutomationHooks(
      tasks: () => tasks,
      enqueue: (items) {
        added.addAll(items);
        return [for (var i = 0; i < items.length; i++) 'new$i'];
      },
      control: (id, action) async => controlled.add('$id:$action'),
      controlAll: (action) async => bulk.add(action),
    );
    final api = AutomationApi();
    final ok = await api.start(
      port: 0,
      token: 'a-long-enough-token-1234567890',
      hooks: hooks,
      settings: const AppSettings(),
    );
    expect(ok, isTrue);
    addTearDown(api.stop);
    final base = 'http://127.0.0.1:${api.port}';
    const token = 'a-long-enough-token-1234567890';

    final ping = await http.get(Uri.parse('$base/ping'));
    expect(ping.statusCode, 200);
    expect(jsonDecode(ping.body)['app'], 'Snag');

    final noAuth = await http.get(Uri.parse('$base/api/downloads'));
    expect(noAuth.statusCode, 401);

    final list = await http.get(
      Uri.parse('$base/api/downloads?status=completed'),
      headers: {'x-snag-token': token},
    );
    expect(list.statusCode, 200);
    final listBody = jsonDecode(list.body) as Map<String, dynamic>;
    expect(listBody['count'], 1);
    expect((listBody['downloads'] as List).single['id'], 'done1');

    final detail = await http.get(
      Uri.parse('$base/api/downloads/run1'),
      headers: {'x-snag-token': token},
    );
    expect(detail.statusCode, 200);
    final detailBody = jsonDecode(detail.body) as Map<String, dynamic>;
    expect(detailBody['download']['progress']['fraction'], 0.5);
    expect(detailBody['download']['spec']['quality'], 'p1080');

    final missing = await http.get(
      Uri.parse('$base/api/downloads/nope'),
      headers: {'x-snag-token': token},
    );
    expect(missing.statusCode, 404);

    final add = await http.post(
      Uri.parse('$base/api/downloads'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': token,
      },
      body: jsonEncode({
        'urls': [
          'https://example.com/file.zip',
          'https://youtu.be/video',
          'magnet:?xt=urn:btih:dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c&dn=Test',
          'ftp://bad.example/x',
          'https://youtu.be/video',
        ],
        'mode': 'audio',
        'quality': '720p',
        'audioFormat': 'mp3',
        'connections': 4,
      }),
    );
    expect(add.statusCode, 201);
    final addBody = jsonDecode(add.body) as Map<String, dynamic>;
    expect(addBody['accepted'], 3);
    expect(addBody['ids'], ['new0', 'new1', 'new2']);
    expect(added, hasLength(3));
    expect(added[0].$1.kind, DownloadKind.file);
    expect(added[0].$2.title, 'file.zip');
    expect(added[1].$1.kind, DownloadKind.media);
    expect(added[1].$1.mode, DownloadMode.audio);
    expect(added[1].$1.quality, VideoQuality.p720);
    expect(added[1].$1.audioFormat, AudioFormat.mp3);
    expect(added[1].$1.connections, 4);
    expect(added[2].$1.kind, DownloadKind.file);
    expect(added[2].$2.title, 'Test');

    final empty = await http.post(
      Uri.parse('$base/api/downloads'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': token,
      },
      body: jsonEncode({'urls': ['not-a-link']}),
    );
    expect(empty.statusCode, 400);

    final badJson = await http.post(
      Uri.parse('$base/api/downloads'),
      headers: {'x-snag-token': token},
      body: '{not json',
    );
    expect(badJson.statusCode, 400);

    final pause = await http.post(
      Uri.parse('$base/api/downloads/run1/pause'),
      headers: {'x-snag-token': token},
    );
    expect(pause.statusCode, 200);
    expect(controlled, ['run1:pause']);

    final unknownAction = await http.post(
      Uri.parse('$base/api/downloads/run1/explode'),
      headers: {'x-snag-token': token},
    );
    expect(unknownAction.statusCode, 404);

    final unknownId = await http.post(
      Uri.parse('$base/api/downloads/nope/pause'),
      headers: {'x-snag-token': token},
    );
    expect(unknownId.statusCode, 404);

    final bulkRes = await http.post(
      Uri.parse('$base/api/actions/pause-all'),
      headers: {'x-snag-token': token},
    );
    expect(bulkRes.statusCode, 200);
    expect(bulk, ['pause-all']);

    final badBulk = await http.post(
      Uri.parse('$base/api/actions/explode'),
      headers: {'x-snag-token': token},
    );
    expect(badBulk.statusCode, 404);
  });
}
