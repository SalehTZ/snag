import 'dart:io';

/// Size of a finished file, or the sum of files inside a multi-file torrent
/// folder. Null when the path is gone.
Future<int?> pathSize(String path) async {
  final type = await FileSystemEntity.type(path);
  if (type == FileSystemEntityType.file) return File(path).length();
  if (type != FileSystemEntityType.directory) return null;
  var total = 0;
  await for (final entity in Directory(path).list(recursive: true)) {
    if (entity is File) total += await entity.length();
  }
  return total;
}

/// Removes a file or a whole torrent folder. Returns false if [path] does not
/// exist (nothing to remove), true when it was deleted.
Future<bool> deletePath(String path) async {
  final type = await FileSystemEntity.type(path);
  switch (type) {
    case FileSystemEntityType.file:
      await File(path).delete();
      return true;
    case FileSystemEntityType.directory:
      await Directory(path).delete(recursive: true);
      return true;
    case FileSystemEntityType.link:
      await Link(path).delete();
      return true;
    case FileSystemEntityType.notFound:
    case FileSystemEntityType.pipe:
    case FileSystemEntityType.unixDomainSock:
      return false;
  }
  return false;
}
