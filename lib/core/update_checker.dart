import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_info.dart';

@immutable
class AppUpdate {
  const AppUpdate({
    required this.current,
    required this.latest,
    required this.url,
  });

  final String current;
  final String latest;
  final String url;

  bool get available => compareVersions(latest, current) > 0;
}

/// Compares dotted version numbers; build metadata and pre-release suffixes
/// are ignored. Returns negative, zero or positive like [String.compareTo].
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .trim()
      .replaceFirst(RegExp(r'^v'), '')
      .split('+')
      .first
      .split('-')
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final pa = parts(a), pb = parts(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  return 0;
}

/// Parses GitHub's `releases/latest` JSON into an [AppUpdate].
AppUpdate parseLatestRelease(String body, {String? currentVersion}) {
  final json = jsonDecode(body);
  if (json is! Map) throw const FormatException('Invalid release JSON');
  final tag = (json['tag_name'] ?? json['name'] ?? '') as String;
  final url = (json['html_url'] ?? '') as String;
  if (tag.trim().isEmpty || url.trim().isEmpty) {
    throw const FormatException('Release has no tag or URL');
  }
  return AppUpdate(
    current: currentVersion ?? AppInfo.version,
    latest: tag.trim().replaceFirst(RegExp(r'^v'), ''),
    url: url.trim(),
  );
}

/// Asks GitHub for Snag's latest published release. Throws on network or API
/// errors so the caller can offer a retry.
Future<AppUpdate> checkForAppUpdate({
  http.Client? client,
  String? currentVersion,
}) async {
  final c = client ?? http.Client();
  try {
    final res = await c.get(
      Uri.parse('https://api.github.com/repos/SalehTZ/snag/releases/latest'),
      headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Snag/${currentVersion ?? AppInfo.version}',
      },
    );
    if (res.statusCode != 200) {
      throw Exception('GitHub returned HTTP ${res.statusCode}');
    }
    return parseLatestRelease(res.body, currentVersion: currentVersion);
  } finally {
    if (client == null) c.close();
  }
}
