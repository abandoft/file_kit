import 'dart:io';
import 'dart:typed_data';
import 'channel.dart';
import 'x_entity.dart';

/// A local file, optionally backed by an existing dart:io [File].
class FileSystemXFile extends XFile {
  FileSystemXFile(
    super.path, {
    super.name,
    super.mimeType,
    super.length,
    super.lastModified,
  }) : _file = null;
  FileSystemXFile.fromUri(Uri uri) : this(uri.toFilePath());
  FileSystemXFile.fromFile(File file) : _file = file, super(file.path);

  final File? _file;
  File get file => _file ?? _localFile(path);

  @override
  String get uri => Uri.file(path).toString();
  @override
  Future<bool> exists() => file.exists();

  Future<XFile> writeAsBytes(Uint8List bytes) async =>
      FileSystemXFile.fromFile(await file.writeAsBytes(bytes));
}

/// A local directory. Entries retain their original dart:io handles.
class FileSystemXDirectory extends XDirectory {
  const FileSystemXDirectory(this.path) : _directory = null;
  FileSystemXDirectory.fromUri(Uri uri) : this(uri.toFilePath());
  FileSystemXDirectory.fromDirectory(Directory directory)
    : path = directory.path,
      _directory = directory;

  final String path;
  final Directory? _directory;
  Directory get directory => _directory ?? Directory(_localFile(path).path);

  @override
  String get uri => Uri.directory(path).toString();
  @override
  Future<bool> exists() => directory.exists();
  @override
  Stream<XEntity> list() async* {
    await for (final child in directory.list()) {
      if (child is File) yield FileSystemXFile.fromFile(child);
      if (child is Directory) yield FileSystemXDirectory.fromDirectory(child);
    }
  }
}

XFile memoryFile(
  Uint8List bytes,
  String? path,
  String? name,
  String? mime,
  DateTime modified,
) => XFile(
  path ?? '',
  bytes: bytes,
  name: name,
  mimeType: mime,
  lastModified: modified,
);

/// Each successful acquisition is balanced, even if callers share the same URL.
class SecurityScope {
  SecurityScope(this.uri);
  final String uri;
  Future<bool>? _acquisition;
  static final _cleanup = Finalizer<String>((uri) {
    fileKitInvoke<void>('stopSecurityScope', {'uri': uri}).ignore();
  });
  Future<bool> start() async {
    if (!Platform.isIOS && !Platform.isMacOS) {
      throw UnsupportedError('Security-scoped URLs require an Apple platform.');
    }
    final existing = _acquisition;
    if (existing != null) return existing;
    final pending = _acquisition = fileKitInvoke<bool>('startSecurityScope', {
      'uri': uri,
    }).then((v) => v == true);
    try {
      final granted = await pending;
      if (identical(_acquisition, pending)) {
        if (granted) {
          _cleanup.attach(this, uri, detach: pending);
        } else {
          _acquisition = null;
        }
      }
      return granted;
    } catch (_) {
      if (identical(_acquisition, pending)) _acquisition = null;
      rethrow;
    }
  }

  Future<void> stop() async {
    final pending = _acquisition;
    _acquisition = null;
    if (pending != null && await pending) {
      _cleanup.detach(pending);
      await fileKitInvoke<void>('stopSecurityScope', {'uri': uri});
    }
  }
}

bool documentUri(String path) =>
    path.startsWith('content:') ||
    (path.startsWith('file:') &&
        (Platform.isAndroid ||
            Platform.isIOS ||
            Platform.operatingSystem == 'ohos'));

File _localFile(String path) =>
    path.startsWith('file:') ? File.fromUri(Uri.parse(path)) : File(path);

File _backingFile(XFile source) =>
    source is FileSystemXFile ? source.file : _localFile(source.path);

String selectorPath(XFile file) => file.path;

Future<void> releaseFile(XFile file) async {
  if (file is ScopedStorageXFile) {
    await file.stopAccessingSecurityScopedResource();
  }
}

String resourceUri(String path) => documentUri(path) || path.startsWith('file:')
    ? path
    : Uri.file(path).toString();

bool _usesDocumentProvider(String path) =>
    path.startsWith('content:') ||
    path.startsWith('photokit:') ||
    (Platform.operatingSystem == 'ohos' && path.startsWith('file:'));

Future<Map<Object?, Object?>?> _documentInfo(
  String uri, {
  bool checkReadable = false,
}) => fileKitInvoke<Map<Object?, Object?>>('documentInfo', {
  'uri': uri,
  'checkReadable': checkReadable,
});

Future<String?> fileName(XFile file) async {
  final path = file.path;
  if (path.isEmpty) return null;
  if (!_usesDocumentProvider(path)) return nameFromPath(path);
  final info = await _documentInfo(path);
  return info?['name'] as String?;
}

Future<bool> exists(XEntity entity) async {
  final path = entity is XFile ? entity.path : entity.uri;
  final directory = entity is XDirectory;
  if (path.isEmpty) return false;
  if (_usesDocumentProvider(path)) {
    return (await _documentInfo(path))?['isDirectory'] == directory;
  }
  final type = await FileSystemEntity.type(_localFile(path).path);
  return type ==
      (directory ? FileSystemEntityType.directory : FileSystemEntityType.file);
}

Future<bool> canRead(XEntity entity) async {
  final path = entity is XFile ? entity.path : entity.uri;
  final directory = entity is XDirectory;
  if (_usesDocumentProvider(path)) {
    final info = await _documentInfo(path, checkReadable: true);
    return info?['isDirectory'] == directory && info?['canRead'] == true;
  }
  try {
    if (directory) {
      await Directory(_localFile(path).path).list().isEmpty;
    } else {
      final file = await _localFile(path).open();
      await file.close();
    }
    return true;
  } on FileSystemException {
    return false;
  }
}

Stream<XEntity> listDirectory(String path) async* {
  if (_usesDocumentProvider(path)) {
    final entries = await fileKitInvoke<List<Object?>>('listDirectory', {
      'uri': path,
    });
    for (final entry in entries!.cast<Map>()) {
      final uri = entry['uri'] as String;
      yield entry['isDirectory'] == true
          ? ScopedStorageXDirectory(uri: uri)
          : ScopedStorageXFile(
              uri: uri,
              name: entry['name'] as String?,
              mimeType: entry['mimeType'] as String?,
            );
    }
    return;
  }
  await for (final entry in Directory(_localFile(path).path).list()) {
    if (entry is Directory) yield ScopedStorageXDirectory.fromUri(entry.uri);
    if (entry is File) yield ScopedStorageXFile.fromUri(entry.uri);
  }
}

Future<void> releasePaths(List<String> paths, {bool macOSGrant = false}) async {
  if (Platform.isAndroid ||
      Platform.isIOS ||
      (Platform.isMacOS && macOSGrant) ||
      Platform.operatingSystem == 'ohos') {
    await fileKitInvoke<void>('releasePickedFiles', {'paths': paths});
  }
}

Future<int?> length(XFile source) async {
  final path = source.path;
  if (source is! FileSystemXFile && _usesDocumentProvider(path)) {
    final info = await _documentInfo(path);
    if (path.startsWith('photokit:') && info != null && info['size'] == null) {
      return openRead(
        source,
        0,
        null,
      ).fold<int>(0, (total, chunk) => total + chunk.length);
    }
    final size = info?['size'] as num?;
    return size != null && size >= 0 ? size.toInt() : null;
  }
  try {
    return await _backingFile(source).length();
  } on FileSystemException {
    return null;
  }
}

Future<DateTime?> modified(XFile source) async {
  final path = source.path;
  if (source is! FileSystemXFile && _usesDocumentProvider(path)) {
    final millis = (await _documentInfo(path))?['modifiedMillis'] as num?;
    return millis == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(millis.toInt());
  }
  try {
    return await _backingFile(source).lastModified();
  } on FileSystemException {
    return null;
  }
}

Future<Uint8List> read(XFile source) async {
  if (source is FileSystemXFile || !_usesDocumentProvider(source.path)) {
    return _backingFile(source).readAsBytes();
  }
  final bytes = BytesBuilder(copy: false);
  await openRead(source, 0, null).forEach(bytes.add);
  return bytes.takeBytes();
}

Stream<Uint8List> openRead(XFile source, int start, int? end) async* {
  final path = source.path;
  if (source is! FileSystemXFile && _usesDocumentProvider(path)) {
    final handle = (await fileKitInvoke<int>('openDocumentRead', {
      'uri': path,
      'start': start,
      'end': end,
    }))!;
    try {
      while (true) {
        final chunk = await fileKitInvoke<Uint8List>('readDocumentChunk', {
          'handle': handle,
        });
        if (chunk == null || chunk.isEmpty) break;
        yield chunk;
      }
    } finally {
      await fileKitInvoke<void>('closeDocumentRead', {'handle': handle});
    }
    return;
  }
  yield* _backingFile(source)
      .openRead(start, end)
      .map((chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk));
}

Future<void> save(XFile source, String destination) async {
  if (documentUri(destination)) {
    final directory = await Directory.systemTemp.createTemp('file_kit_write_');
    try {
      final staged = File('${directory.path}/data');
      // Bounded stream, including URI sources; never load a large ZIP into memory.
      final sink = staged.openWrite();
      try {
        await sink.addStream(source.openRead());
        await sink.flush();
      } finally {
        await sink.close();
      }
      await fileKitInvoke<void>('copyFile', {
        'sourcePath': staged.path,
        'destination': destination,
      });
    } finally {
      await directory.delete(recursive: true);
    }
    return;
  }
  final target = _localFile(destination);
  if (!source.isMemoryFile &&
      !(source is FileSystemXFile && source._file != null) &&
      source.path.isNotEmpty &&
      !documentUri(source.path) &&
      !source.path.startsWith('photokit:')) {
    final original = _localFile(source.path);
    if (await original.exists() &&
        await target.exists() &&
        await FileSystemEntity.identical(original.path, target.path)) {
      return;
    }
  }
  final staging = await _saveDirectory(target);
  try {
    final temporary = File('${staging.path}/data');
    final sink = temporary.openWrite();
    try {
      await sink.addStream(source.openRead());
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (await FileSystemEntity.type(target.path, followLinks: false) ==
        FileSystemEntityType.directory) {
      throw FileSystemException(
        'Cannot replace a directory with a file',
        destination,
      );
    }
    await temporary.rename(target.path);
  } finally {
    await staging.delete(recursive: true);
  }
}

Future<Directory> _saveDirectory(File target) async {
  try {
    return await target.parent.createTemp('.file_kit_save_');
  } on FileSystemException catch (error) {
    // A sandboxed macOS app may write the selected file but not its siblings.
    final code = error.osError?.errorCode;
    if (!Platform.isMacOS || (code != 1 && code != 13)) rethrow;
    final directory = await fileKitInvoke<String>('replacementDirectory', {
      'path': target.path,
    });
    if (directory == null || directory.isEmpty) rethrow;
    return Directory(directory);
  }
}
