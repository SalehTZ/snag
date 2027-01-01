import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Desktop single-instance guard: the second launch asks the running window
/// to come forward and exits, so two processes never share the queue, ports
/// or tray icon.
class SingleInstance {
  SingleInstance._();
  static final instance = SingleInstance._();

  RandomAccessFile? _lock;
  ServerSocket? _server;
  Future<void> Function()? _onShow;
  bool _pendingShow = false;

  bool get isPrimary => _lock != null;
  int? get port => _server?.port;

  Future<bool> acquire() async {
    if (!(Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      return true;
    }
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final lockFile = File(p.join(dir.path, 'single-instance.lock'));
    final raf = await lockFile.open(mode: FileMode.write);
    try {
      await raf.lock(FileLock.exclusive);
    } on FileSystemException {
      await raf.close();
      await _notifyExisting(dir);
      return false;
    }
    _lock = raf;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    final portFile = File(p.join(dir.path, 'single-instance.port'));
    await portFile.writeAsString('${server.port}', flush: true);
    server.listen((socket) {
      socket.listen((data) {
        if (String.fromCharCodes(data).trim() == 'show') {
          _handleShow();
        }
      }, onDone: socket.destroy, onError: (_) => socket.destroy());
    });
    return true;
  }

  Future<void> _notifyExisting(Directory dir) async {
    final portFile = File(p.join(dir.path, 'single-instance.port'));
    for (var i = 0; i < 20; i++) {
      try {
        final port = int.parse((await portFile.readAsString()).trim());
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          port,
          timeout: const Duration(milliseconds: 500),
        );
        socket.write('show\n');
        await socket.flush();
        await socket.close();
        return;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }

  void setShowHandler(Future<void> Function() handler) {
    _onShow = handler;
    if (_pendingShow) {
      _pendingShow = false;
      unawaited(handler());
    }
  }

  void _handleShow() {
    final cb = _onShow;
    if (cb == null) {
      _pendingShow = true;
      return;
    }
    unawaited(cb());
  }
}
