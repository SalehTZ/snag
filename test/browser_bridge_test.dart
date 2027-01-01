import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:snag/core/browser_bridge.dart';

void main() {
  test('browser bridge pings, enforces the token, filters and forwards urls',
      () async {
    final bridge = BrowserBridge();
    final received = <List<String>>[];
    final ok = await bridge.start(
      port: 0,
      token: 'a-long-enough-token-1234567890',
      sink: (urls) => received.add(urls),
    );
    expect(ok, isTrue);
    addTearDown(bridge.stop);
    final base = 'http://127.0.0.1:${bridge.port}';

    final ping = await http.get(Uri.parse('$base/ping'));
    expect(ping.statusCode, 200);
    expect(jsonDecode(ping.body)['app'], 'Snag');
    expect(ping.headers['access-control-allow-origin'], '*');

    final bad = await http.post(
      Uri.parse('$base/add'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': 'wrong',
      },
      body: jsonEncode({'urls': ['https://example.com/a']}),
    );
    expect(bad.statusCode, 401);
    expect(received, isEmpty);

    final good = await http.post(
      Uri.parse('$base/add'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': 'a-long-enough-token-1234567890',
      },
      body: jsonEncode({
        'urls': [
          'https://example.com/a.zip',
          'https://example.com/a.zip',
          'magnet:?xt=urn:btih:abc',
          'javascript:alert(1)',
          'file:///etc/passwd',
          'not a url',
        ],
      }),
    );
    expect(good.statusCode, 200);
    expect(jsonDecode(good.body)['accepted'], 2);
    expect(received.single, [
      'https://example.com/a.zip',
      'magnet:?xt=urn:btih:abc',
    ]);

    final none = await http.post(
      Uri.parse('$base/add'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': 'a-long-enough-token-1234567890',
      },
      body: jsonEncode({'urls': ['file:///etc/passwd']}),
    );
    expect(none.statusCode, 400);

    final badJson = await http.post(
      Uri.parse('$base/add'),
      headers: {
        'content-type': 'application/json',
        'x-snag-token': 'a-long-enough-token-1234567890',
      },
      body: '{not json',
    );
    expect(badJson.statusCode, 400);

    final options = await http.Request('OPTIONS', Uri.parse('$base/add'))
        .send()
        .then((r) => r.statusCode);
    expect(options, 204);
  });

  test('tokens generated for pairing are long and unique', () {
    final a = newBridgeToken();
    final b = newBridgeToken();
    expect(a.length, 40);
    expect(b.length, 40);
    expect(a, isNot(b));
  });
}
