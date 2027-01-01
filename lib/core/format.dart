/// Locale-free text helpers. Anything shown to users is formatted by
/// `Fmt` in lib/l10n/l10n.dart instead.
library;

final _urlPattern = RegExp(r'(?:https?://|magnet:\?)[^\s<>"]+',
    caseSensitive: false);

/// All http(s) URLs and magnet links in arbitrary text, deduplicated and in
/// the order they appear.
List<String> extractUrls(String? text) {
  if (text == null) return const [];
  final seen = <String>{};
  final out = <String>[];
  for (final match in _urlPattern.allMatches(text)) {
    final url = match.group(0)!;
    if (seen.add(url)) out.add(url);
  }
  return out;
}

/// Pulls the first http(s) URL or magnet link out of arbitrary text (shared
/// text often has a title in front of the link).
String? extractUrl(String? text) => extractUrls(text).firstOrNull;
