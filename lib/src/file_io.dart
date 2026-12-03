import 'dart:io';
import 'dart:typed_data';
import 'channel.dart';
import 'x_entity.dart';

/// A native filesystem file with access to its underlying `dart:io` [File].
///
/// On web, this type only represents a path. Open browser files with the picker.
class FileSystemXFile extends XFile {
  /// Wraps a local path with optional metadata already known to the caller.
  FileSystemXFile(
    super.path, {
    super.name,
    super.mimeType,
    super.length,
    super.lastModified,
  }) : _file = null;

  /// Wraps a file URI using its platform-specific filesystem path.
  FileSystemXFile.fromUri(Uri uri) : this(uri.toFilePath());

  /// Uses the supplied [file] object for subsequent reads and writes.
  FileSystemXFile.fromFile(File file) : _file = file, super(file.path);

  final File? _file;

  /// The original [File] when supplied, or a handle constructed for [path].
  File get file => _file ?? _localFile(path);

  /// The URI representation of the filesystem path.
  @override
  String get uri => Uri.file(path).toString();

  /// Whether the backing [file] exists.
  @override
  Future<bool> exists() => file.exists();

  /// Creates or overwrites the backing file with [bytes].
  ///
  /// Returns a handle to the written file whose metadata reflects the write.
  /// On web this throws [UnsupportedError]. Use [XFile.saveTo] for downloads.
  Future<XFile> writeAsBytes(Uint8List bytes) async =>
      FileSystemXFile.fromFile(await file.writeAsBytes(bytes));
}

/// A local directory. Entries retain their original `dart:io` handles.
///
/// On web, [exists] returns false and [list] emits [UnsupportedError].
class FileSystemXDirectory extends XDirectory {
  /// Wraps the local directory at [path].
  const FileSystemXDirectory(this.path) : _directory = null;

  /// Wraps a file URI referring to a directory.
  FileSystemXDirectory.fromUri(Uri uri) : this(uri.toFilePath());

  /// Uses [directory] and the child objects returned by its listing.
  FileSystemXDirectory.fromDirectory(Directory directory)
    : path = directory.path,
      _directory = directory;

  /// The filesystem path of the directory.
  final String path;
  final Directory? _directory;

  /// The original [Directory] when supplied, or a handle constructed for [path].
  Directory get directory => _directory ?? Directory(_localFile(path).path);

  /// The directory URI corresponding to [path].
  @override
  String get uri => Uri.directory(path).toString();

  /// Whether the backing [directory] exists.
  @override
  Future<bool> exists() => directory.exists();

  /// Streams immediate files and directories using their original native handles.
  /// Uses the default link handling of [Directory.list].
  @override
  Stream<XEntity> list() async* {
    await for (final child in directory.list()) {
      if (child is File) yield FileSystemXFile.fromFile(child);
      if (child is Directory) yield FileSystemXDirectory.fromDirectory(child);
    }
  }
}

/// Keeps [bytes] as the readable source and attaches any supplied native metadata.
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
  /// Tracks access separately for this handle even if another uses the same URI.
  SecurityScope(this.uri);

  /// The Apple file URL used for both acquisition and release.
  final String uri;
  Future<bool>? _acquisition;
  static final _cleanup = Finalizer<String>((uri) {
    fileKitInvoke<void>('stopSecurityScope', {'uri': uri}).ignore();
  });

  /// Shares concurrent requests and records a release only if the grant succeeds.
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

  /// Balances the current acquisition, waiting for an in-flight start if needed.
  Future<void> stop() async {
    final pending = _acquisition;
    _acquisition = null;
    if (pending != null && await pending) {
      _cleanup.detach(pending);
      await fileKitInvoke<void>('stopSecurityScope', {'uri': uri});
    }
  }
}

/// Whether writes to [path] need the mobile platform's document-copy operation.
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

/// The original native path or provider URI exposed by the legacy selector API.
String selectorPath(XFile file) => file.path;

/// Releases an Apple access scope if this particular handle acquired one.
Future<void> releaseFile(XFile file) async {
  if (file is ScopedStorageXFile) {
    await file.stopAccessingSecurityScopedResource();
  }
}

/// Preserves document and file URIs and represents native paths as file URIs.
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

/// Resolves a provider display name or the basename of a filesystem path.
Future<String?> fileName(XFile file) async {
  final path = file.path;
  if (path.isEmpty) return null;
  if (!_usesDocumentProvider(path)) return nameFromPath(path);
  final info = await _documentInfo(path);
  return info?['name'] as String?;
}

/// Checks the provider or filesystem for the same entity kind as the handle.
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

/// Probes a provider grant or tries to open the local file or list the directory.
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

/// Lists immediate children of a scoped directory while retaining provider URIs.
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

/// Returns picker-owned paths or grants to the native backend for cleanup.
Future<void> releasePaths(List<String> paths, {bool macOSGrant = false}) async {
  if (Platform.isAndroid ||
      Platform.isIOS ||
      (Platform.isMacOS && macOSGrant) ||
      Platform.operatingSystem == 'ohos') {
    await fileKitInvoke<void>('releasePickedFiles', {'paths': paths});
  }
}

/// Reads the source size, counting PhotoKit bytes if its metadata omits the size.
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

/// Returns the provider timestamp or filesystem modification time, when available.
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

/// Reads a backing file or collects the complete document stream into memory.
Future<Uint8List> read(XFile source) async {
  if (source is FileSystemXFile || !_usesDocumentProvider(source.path)) {
    return _backingFile(source).readAsBytes();
  }
  final bytes = BytesBuilder(copy: false);
  await openRead(source, 0, null).forEach(bytes.add);
  return bytes.takeBytes();
}

/// Streams the requested range and closes any provider reader on cancellation.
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

/// Stages [source] before replacing a local file or copying it to a document URI.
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
