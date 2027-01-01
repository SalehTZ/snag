import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:snag/core/update_checker.dart';

void main() {
  test('compareVersions handles tags, prefixes and build metadata', () {
    expect(compareVersions('v0.4.1', '0.4.0'), greaterThan(0));
    expect(compareVersions('0.4.0+4', '0.4.0'), 0);
    expect(compareVersions('1.0', '1.0.0'), 0);
    expect(compareVersions('0.3.9', '0.4.0'), lessThan(0));
    expect(compareVersions('0.4.0', '0.4.0'), 0);
  });

  test('parseLatestRelease reads tag and URL', () {
    final update = parseLatestRelease(
      jsonEncode({
        'tag_name': 'v0.5.0',
        'html_url': 'https://github.com/SalehTZ/snag/releases/tag/v0.5.0',
      }),
      currentVersion: '0.4.0',
    );
    expect(update.latest, '0.5.0');
    expect(update.current, '0.4.0');
    expect(update.available, isTrue);
    expect(update.url, endsWith('/v0.5.0'));

    final same = parseLatestRelease(
      jsonEncode({'tag_name': '0.4.0', 'html_url': 'https://example.com'}),
      currentVersion: '0.4.0',
    );
    expect(same.available, isFalse);
  });

  test('checkForAppUpdate queries the GitHub release API', () async {
    late http.Request seen;
    final client = MockClient((req) async {
      seen = req;
      return http.Response(
        jsonEncode({
          'tag_name': 'v0.4.1',
          'html_url': 'https://github.com/SalehTZ/snag/releases/tag/v0.4.1',
        }),
        200,
      );
    });
    final update = await checkForAppUpdate(client: client, currentVersion: '0.4.0');
    expect(update.available, isTrue);
    expect(seen.url.path, '/repos/SalehTZ/snag/releases/latest');
    expect(seen.headers['Accept'], 'application/vnd.github+json');
    expect(seen.headers['User-Agent'], contains('Snag/0.4.0'));
  });

  test('checkForAppUpdate throws on API errors so the UI can retry', () async {
    final client = MockClient((_) async => http.Response('rate limited', 403));
    await expectLater(
        checkForAppUpdate(client: client), throwsA(isA<Exception>()));
  });
}
