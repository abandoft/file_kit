import 'dart:io';
import 'package:path/path.dart' as p;

/// Fallback for desktop plugins that only implement the picker channel.
Map<String, bool> get capabilities => {
  'pickDirectory': Platform.isLinux || Platform.isWindows,
  'openInFileManager': Platform.isLinux || Platform.isWindows,
};

/// Excludes links, missing roots and files from a refreshed workspace list.
Future<bool> isDirectory(String path) async =>
    await FileSystemEntity.type(path, followLinks: false) ==
    FileSystemEntityType.directory;

/// Opens a verified local directory without invoking a shell.
Future<bool> openDirectory(String path) async {
  if ((!Platform.isLinux && !Platform.isWindows) ||
      !p.isAbsolute(path) ||
      !await Directory(path).exists()) {
    return false;
  }
  try {
    await Process.start(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [
      p.normalize(path),
    ], mode: ProcessStartMode.detached);
    return true;
  } on ProcessException {
    return false;
  }
}
