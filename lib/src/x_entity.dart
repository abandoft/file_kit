import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'file_io.dart' if (dart.library.js_interop) 'file_web.dart' as storage;

/// A file or directory addressed by a path or an authorized platform URI.
abstract interface class XEntity {
  /// The URI identifying this resource, such as a file URI or a provider URI.
  String get uri;

  /// Whether the current handle can find a resource of the expected kind.
  ///
  /// A provider may hide a resource when its access grant expires.
  Future<bool> exists();
}

/// A file backed by a path, document provider, browser Blob or bytes.
///
/// Use [openRead] for large files. Metadata such as [name] and [length] is
/// asynchronous because it may come from a provider. Release picker-owned
/// resources with [dispose] when reading or saving is complete.
class XFile implements XEntity {
  /// Wraps a native filesystem [path]. Use [XFile.scopedStorage] for a document URI.
  factory XFile.fileSystem({required String path}) =>
      storage.FileSystemXFile(path);

  /// Wraps an existing [uri] using the access the application already has.
  ///
  /// Common sources are Android document URIs, Apple security-scoped file
  /// URLs and browser object URLs.
  factory XFile.scopedStorage({required String uri}) = ScopedStorageXFile;

  /// Opens a handle for [path], optionally supplying known metadata.
  ///
  /// If [bytes] is supplied, reads use those bytes and [length] comes from
  /// the buffer. Creating the handle performs no file I/O.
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

  /// Creates a file from [bytes], ready to read or pass to [saveTo].
  ///
  /// [name] suggests a download filename and [mimeType] describes the data.
  /// The byte count comes from the buffer. The optional [length] is accepted
  /// for compatibility. [lastModified] defaults to the time of creation.
  /// Native handles use [path] as an optional label. Browsers create an
  /// object URL on demand.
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

  /// A native path, provider URI or browser URL, depending on the source.
  /// An in-memory file on a native platform can have an empty path.
  final String path;

  /// The MIME type supplied at creation or by the picker, when known.
  final String? mimeType;
  final String? _name;
  final Uint8List? _bytes;
  final int? _length;
  final DateTime? _modified;

  /// The file URI for a native path, or the URI supplied by its provider.
  @override
  String get uri => storage.resourceUri(path);

  /// Returns [uri] for display or logging.
  @override
  String toString() => uri;

  /// Whether the file exists or its in-memory bytes are available.
  @override
  Future<bool> exists() async => isMemoryFile || await storage.exists(this);

  /// The file name, if supplied by the file system or document provider.
  Future<String?> name() async => _name ?? await storage.fileName(this);

  /// The size in bytes, or null when the provider has no size metadata.
  Future<int?> length() async =>
      _bytes?.length ?? _length ?? await storage.length(this);

  /// Returns the modification time, or `null` if the source has no timestamp.
  Future<DateTime?> lastModified() async =>
      _modified ?? await storage.modified(this);

  /// Reads the entire file into memory. Use [openRead] to process it in chunks.
  Future<Uint8List> readAsBytes() async => _bytes ?? await storage.read(this);

  /// Decodes the complete file using [encoding], which defaults to UTF-8.
  Future<String> readAsString({Encoding encoding = utf8}) =>
      encoding.decodeStream(openRead());

  /// Reads bytes from [start] (inclusive) to [end] (exclusive), stopping at EOF.
  ///
  /// Omit [start] to begin at byte zero or [end] to read to EOF. Equal
  /// offsets produce an empty stream. A negative start or an end before the
  /// start produces a [RangeError] on the stream.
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
  ///
  /// Pass the unmodified path returned by the save picker as [destination].
  /// In a browser an empty destination uses the file's name, or `download`
  /// when no name is available.
  Future<void> saveTo(String destination) => storage.save(this, destination);

  /// Releases the temporary copy, browser URL or access grant owned by this file.
  ///
  /// Finish pending reads and saves first. An ordinary local file remains on disk.
  Future<void> dispose() => storage.releaseFile(this);
}

/// Metadata available to the storage backends and selector adapter without I/O.
extension FileStorageDetails on XFile {
  /// Whether a native file was constructed with an in-memory byte buffer.
  bool get isMemoryFile => _bytes != null;

  /// The supplied display name or a lexical basename for the synchronous API.
  String get cachedName =>
      _name ?? (path.startsWith('blob:') ? '' : nameFromPath(path));
}

/// Extracts the final component of a provider URI or native path for display.
String nameFromPath(String path) {
  if (path.startsWith('content:') || path.startsWith('file:')) {
    return Uri.parse(path).pathSegments.lastOrNull ?? '';
  }
  return path.isEmpty ? '' : p.basename(path);
}

/// A file accessed through a document provider, an Apple grant or a browser URL.
///
/// Keep its URI intact when passing it between file operations.
class ScopedStorageXFile extends XFile {
  /// Wraps [uri] with any display name, MIME type, length or timestamp already known.
  ScopedStorageXFile({
    required String uri,
    String? name,
    super.mimeType,
    super.length,
    super.lastModified,
  }) : super(uri, name: name);

  /// Wraps [uri] without changing its scheme or escaping.
  ScopedStorageXFile.fromUri(Uri uri) : this(uri: uri.toString());

  /// The original provider URI or browser URL.
  @override
  String get uri => path;

  /// Wraps an Apple Photos asset identified by its PhotoKit [localIdentifier].
  ///
  /// The app needs Photos library access to read the original asset on iOS
  /// or macOS. Set `NSPhotoLibraryUsageDescription` in the app's `Info.plist`
  /// before requesting access. An empty identifier throws [ArgumentError].
  factory ScopedStorageXFile.photoKit({required String localIdentifier}) {
    if (localIdentifier.isEmpty) throw ArgumentError.value(localIdentifier);
    return ScopedStorageXFile(
      uri: Uri(scheme: 'photokit', pathSegments: [localIdentifier]).toString(),
    );
  }

  /// Checks whether the current grant or URL permits reading the file.
  Future<bool> canRead() => storage.canRead(this);

  late final _access = storage.SecurityScope(uri);

  /// Acquires access to an Apple security-scoped file URL until stopped or disposed.
  ///
  /// Returns whether access was granted. Repeated calls on this handle share
  /// the acquisition. Other platforms throw [UnsupportedError].
  Future<bool> startAccessingSecurityScopedResource() => _access.start();

  /// Releases the access acquired by this file.
  Future<void> stopAccessingSecurityScopedResource() => _access.stop();
}

/// A directory whose immediate children can be enumerated with [list].
abstract class XDirectory implements XEntity {
  /// Base constructor for directory implementations.
  const XDirectory();

  /// Wraps a directory at a native filesystem [path].
  factory XDirectory.fileSystem({required String path}) =>
      storage.FileSystemXDirectory(path);

  /// Wraps a directory [uri], such as an Android document tree granted by a picker.
  factory XDirectory.scopedStorage({required String uri}) =
      ScopedStorageXDirectory;

  /// Streams immediate children as files or directories. Call [list] again on a
  /// child directory to descend into it. Filesystem enumeration is native-only.
  Stream<XEntity> list();

  /// Returns [uri] for display or logging.
  @override
  String toString() => uri;
}

/// A directory whose contents are accessed through a platform grant or provider.
class ScopedStorageXDirectory extends XDirectory {
  /// Wraps a directory [uri] already available to the app.
  const ScopedStorageXDirectory({required this.uri});

  /// Wraps [uri] while preserving the full provider address.
  ScopedStorageXDirectory.fromUri(Uri uri) : this(uri: uri.toString());

  /// The directory URI supplied by the provider.
  @override
  final String uri;

  /// Whether the provider can find this directory with the current access.
  @override
  Future<bool> exists() => storage.exists(this);

  /// Lists immediate files and subdirectories using their original provider URIs.
  @override
  Stream<XEntity> list() => storage.listDirectory(uri);

  /// Checks whether this directory can be read with the current grant.
  Future<bool> canRead() => storage.canRead(this);

  static final _scopes = Expando<storage.SecurityScope>();

  /// Acquires access to an Apple security-scoped folder URL until stopped or disposed.
  ///
  /// Returns whether access was granted. Repeated calls share the same grant
  /// for this handle. Other platforms throw [UnsupportedError].
  Future<bool> startAccessingSecurityScopedResource() =>
      (_scopes[this] ??= storage.SecurityScope(uri)).start();

  /// Balances an acquisition made by [startAccessingSecurityScopedResource].
  Future<void> stopAccessingSecurityScopedResource() async =>
      _scopes[this]?.stop();

  /// Releases any Apple security scope acquired by this directory handle.
  Future<void> dispose() => stopAccessingSecurityScopedResource();
}
