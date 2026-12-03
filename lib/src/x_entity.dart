import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'file_io.dart' if (dart.library.js_interop) 'file_web.dart' as storage;

/// A file or directory addressed by a path or an authorized platform URI.
abstract interface class XEntity {
  String get uri;
  Future<bool> exists();
}

/// A selected file or in-memory data. [openRead] reads a range without
/// requiring callers to load the whole file.
class XFile implements XEntity {
  factory XFile.fileSystem({required String path}) =>
      storage.FileSystemXFile(path);
  factory XFile.scopedStorage({required String uri}) = ScopedStorageXFile;

  XFile(
    this.path, {
    this.mimeType,
    String? name,
    int? length,
    Uint8List? bytes,
    DateTime? lastModified,
  }) : _name = name,
       _bytes = bytes,
       _length = length,
       _modified = lastModified ?? (bytes == null ? null : DateTime.now());
  factory XFile.fromData(
    Uint8List bytes, {
    String? mimeType,
    String? path,
    String? name,
    int? length,
    DateTime? lastModified,
  }) => storage.memoryFile(
    bytes,
    path,
    name,
    mimeType,
    lastModified ?? DateTime.now(),
  );
  final String path;
  final String? mimeType;
  final String? _name;
  final Uint8List? _bytes;
  final int? _length;
  final DateTime? _modified;
  @override
  String get uri => storage.resourceUri(path);

  @override
  String toString() => uri;

  @override
  Future<bool> exists() async => isMemoryFile || await storage.exists(this);

  /// The file name, if supplied by the file system or document provider.
  Future<String?> name() async => _name ?? await storage.fileName(this);

  /// The size in bytes, or null when the provider has no size metadata.
  Future<int?> length() async =>
      _bytes?.length ?? _length ?? await storage.length(this);
  Future<DateTime?> lastModified() async =>
      _modified ?? await storage.modified(this);
  Future<Uint8List> readAsBytes() async => _bytes ?? await storage.read(this);
  Future<String> readAsString({Encoding encoding = utf8}) =>
      encoding.decodeStream(openRead());

  /// Reads bytes from [start] (inclusive) to [end] (exclusive), stopping at EOF.
  Stream<Uint8List> openRead([int? start, int? end]) async* {
    var offset = start ?? 0;
    if (offset < 0 || (end != null && end < offset)) {
      throw RangeError('Invalid byte range [$offset, $end)');
    }
    if (end == offset) return;
    final bytes = _bytes;
    if (bytes != null) {
      final limit = math.min(end ?? bytes.length, bytes.length);
      while (offset < limit) {
        final next = (offset + 1024 * 1024).clamp(offset, limit);
        yield Uint8List.sublistView(bytes, offset, next);
        offset = next;
      }
    } else {
      yield* storage.openRead(this, offset, end);
    }
  }

  /// Writes to a local path or document URI, or downloads under this name on web.
  Future<void> saveTo(String destination) => storage.save(this, destination);

  /// Releases the temporary copy, browser URL or access grant owned by this file.
  Future<void> dispose() => storage.releaseFile(this);
}

// Storage and the synchronous file_selector adapter use these without I/O.
extension FileStorageDetails on XFile {
  bool get isMemoryFile => _bytes != null;
  String get cachedName =>
      _name ?? (path.startsWith('blob:') ? '' : nameFromPath(path));
}

String nameFromPath(String path) {
  if (path.startsWith('content:') || path.startsWith('file:')) {
    return Uri.parse(path).pathSegments.lastOrNull ?? '';
  }
  return path.isEmpty ? '' : p.basename(path);
}

class ScopedStorageXFile extends XFile {
  ScopedStorageXFile({
    required String uri,
    String? name,
    super.mimeType,
    super.length,
    super.lastModified,
  }) : super(uri, name: name);
  ScopedStorageXFile.fromUri(Uri uri) : this(uri: uri.toString());

  @override
  String get uri => path;

  /// Opens an asset that the user has authorized in the Apple Photos library.
  factory ScopedStorageXFile.photoKit({required String localIdentifier}) {
    if (localIdentifier.isEmpty) throw ArgumentError.value(localIdentifier);
    return ScopedStorageXFile(
      uri: Uri(scheme: 'photokit', pathSegments: [localIdentifier]).toString(),
    );
  }

  Future<bool> canRead() => storage.canRead(this);

  late final _access = storage.SecurityScope(uri);

  /// Acquires access to an Apple security-scoped file URL until stopped or disposed.
  Future<bool> startAccessingSecurityScopedResource() => _access.start();

  /// Releases the access acquired by this file.
  Future<void> stopAccessingSecurityScopedResource() => _access.stop();
}

abstract class XDirectory implements XEntity {
  const XDirectory();
  factory XDirectory.fileSystem({required String path}) =>
      storage.FileSystemXDirectory(path);
  factory XDirectory.scopedStorage({required String uri}) =
      ScopedStorageXDirectory;

  Stream<XEntity> list();
  @override
  String toString() => uri;
}

class ScopedStorageXDirectory extends XDirectory {
  const ScopedStorageXDirectory({required this.uri});
  ScopedStorageXDirectory.fromUri(Uri uri) : this(uri: uri.toString());

  @override
  final String uri;
  @override
  Future<bool> exists() => storage.exists(this);
  @override
  Stream<XEntity> list() => storage.listDirectory(uri);
  Future<bool> canRead() => storage.canRead(this);

  static final _scopes = Expando<storage.SecurityScope>();

  /// Acquires access to an Apple security-scoped folder URL until stopped or disposed.
  Future<bool> startAccessingSecurityScopedResource() =>
      (_scopes[this] ??= storage.SecurityScope(uri)).start();
  Future<void> stopAccessingSecurityScopedResource() async =>
      _scopes[this]?.stop();
  Future<void> dispose() => stopAccessingSecurityScopedResource();
}
