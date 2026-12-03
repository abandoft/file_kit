import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'x_entity.dart';

/// A filesystem path representation on the web. Use [WebXFile] for browser files.
class FileSystemXFile extends XFile {
  /// Records a path and optional metadata without granting browser file access.
  FileSystemXFile(
    super.path, {
    super.name,
    super.mimeType,
    super.length,
    super.lastModified,
  });

  /// Records the filesystem path represented by a file URI.
  FileSystemXFile.fromUri(Uri uri) : super(uri.toFilePath());

  /// The file URI represented by [path].
  @override
  String get uri => Uri.file(path).toString();

  /// Completes with [UnsupportedError] on web. Use [XFile.saveTo] for downloads.
  Future<XFile> writeAsBytes(Uint8List bytes) =>
      Future.error(UnsupportedError('Use XFile.saveTo to download a file.'));
}

/// A local directory path representation on the web. Browsers cannot enumerate it.
class FileSystemXDirectory extends XDirectory {
  /// Records the directory [path].
  const FileSystemXDirectory(this.path);

  /// Records the directory path represented by a file URI.
  FileSystemXDirectory.fromUri(Uri uri) : this(uri.toFilePath());

  /// The filesystem path supplied by the caller.
  final String path;

  /// The directory URI represented by [path].
  @override
  String get uri => Uri.directory(path).toString();

  /// Always returns `false` for a browser filesystem path.
  @override
  Future<bool> exists() async => false;

  /// Emits [UnsupportedError] because the browser cannot list local paths.
  @override
  Stream<XEntity> list() => listDirectory(path);
}

final _blobs = <String, web.Blob>{};
final _borrowedBlobs = Expando<Future<web.Blob>>();
final _urls = Finalizer<({String url, bool revoke})>((entry) {
  _blobs.remove(entry.url);
  if (entry.revoke) web.URL.revokeObjectURL(entry.url);
});
String _ownBlob(XFile owner, web.Blob blob, bool autoRevoke) {
  final url = web.URL.createObjectURL(blob);
  _blobs[url] = blob;
  _urls.attach(owner, (url: url, revoke: autoRevoke), detach: owner);
  return url;
}

void _releaseBlob(XFile owner, String? url) {
  if (url == null || _blobs.remove(url) == null) return;
  _urls.detach(owner);
  web.URL.revokeObjectURL(url);
}

/// Browser counterpart of the Apple-only scope used by shared resource handles.
class SecurityScope {
  /// Accepts the resource URI used by the shared scope interface.
  SecurityScope(String uri);

  /// Completes with [UnsupportedError] because Apple grants are native-only.
  Future<bool> start() => Future.error(
    UnsupportedError('Security-scoped URLs require an Apple platform.'),
  );

  /// Completes immediately because this backend acquires no Apple grants.
  Future<void> stop() async {}
}

web.Blob _makeBlob(
  Uint8List bytes,
  String? name,
  String? mime,
  DateTime modified,
) => name == null
    ? web.Blob(
        [bytes.toJS].toJS,
        web.BlobPropertyBag(type: mime ?? 'application/octet-stream'),
      )
    : web.File(
        [bytes.toJS].toJS,
        name,
        web.FilePropertyBag(
          type: mime ?? 'application/octet-stream',
          lastModified: modified.millisecondsSinceEpoch,
        ),
      );

/// Creates a browser Blob for [bytes] or a browser File if [name] is supplied.
XFile memoryFile(
  Uint8List bytes,
  String? path,
  String? name,
  String? mime,
  DateTime modified,
) => WebXFile._(
  _makeBlob(bytes, name, mime, modified),
  name,
  mime,
  modified,
  true,
);

/// Wraps a browser Blob or File, including drag-and-drop and clipboard files.
class WebXFile extends ScopedStorageXFile {
  /// Wraps [blob] directly, preserving the name and timestamp of a browser File.
  ///
  /// Reading the Blob does not allocate an object URL. If [path] is used,
  /// the URL is normally revoked on garbage collection. Set [autoRevokeObjectUrl]
  /// to false when another component needs the URL to outlive this handle.
  /// Calling [dispose] explicitly always revokes a URL created by this handle.
  factory WebXFile.fromBlob(web.Blob blob, {bool autoRevokeObjectUrl = true}) {
    final file = _asFile(blob);
    return WebXFile._(
      blob,
      file?.name,
      blob.type,
      file == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(file.lastModified),
      autoRevokeObjectUrl,
    );
  }
  WebXFile._(
    this.blob,
    this._filename,
    String? mime,
    DateTime? modified,
    this._autoRevoke,
  ) : super(
        uri: '',
        name: _filename,
        mimeType: mime,
        length: blob.size,
        lastModified: modified,
      );

  /// The original browser object, including any metadata on a browser File.
  final web.Blob blob;
  final String? _filename;
  bool _autoRevoke;
  String? _url;
  bool _disposed = false;

  /// A lazily created object URL suitable for a browser preview until [dispose].
  @override
  String get path {
    if (_disposed && _url == null) throw StateError('File has been disposed');
    return _url ??= _ownBlob(this, blob, _autoRevoke);
  }

  /// The name of a browser File, or `null` for an anonymous Blob.
  @override
  Future<String?> name() async => _filename;

  /// Whether this handle is still available for reading.
  @override
  Future<bool> exists() async => !_disposed;

  /// Whether reads through this handle are still available.
  @override
  Future<bool> canRead() => exists();

  /// Marks this handle as released and revokes any object URL it created.
  @override
  Future<void> dispose() async {
    _disposed = true;
    _releaseBlob(this, _url);
  }
}

/// Keeps a legacy preview URL available to widgets that only retain the string.
/// Explicit disposal or unloading the document releases the URL.
String selectorPath(XFile file) {
  if (file is WebXFile && file._autoRevoke) {
    file._autoRevoke = false;
    final url = file._url;
    if (url != null && !file._disposed) {
      _urls.detach(file);
      _urls.attach(file, (url: url, revoke: false), detach: file);
    }
  }
  return file.path;
}

/// Browser Blob access for file pickers, drag-and-drop and clipboard data.
extension WebFileAccess on XFile {
  /// Returns the original Blob for a [WebXFile] or resolves the file's URL.
  ///
  /// A resolved external object URL keeps its Blob available through this
  /// handle until disposal. Fetching a URL can fail if the browser denies
  /// access or its owner has already revoked it.
  ///
  /// Pass the Blob directly to a browser API such as `FormData`.
  ///
  /// ```dart
  /// Future<web.FormData> attachmentForm(XFile file) async {
  ///   return web.FormData()..append('attachment', await file.getBlob());
  /// }
  /// ```
  Future<web.Blob> getBlob() async {
    final file = this;
    if (file is WebXFile) {
      if (file._disposed) throw StateError('File has been disposed');
      return file.blob;
    }
    if (file.isMemoryFile) {
      return _makeBlob(
        await file.readAsBytes(),
        await file.name(),
        file.mimeType,
        await file.lastModified() ?? DateTime.now(),
      );
    }
    if (!file.path.startsWith('blob:')) return _blob(file.path);
    final cached = _borrowedBlobs[file];
    if (cached != null) return cached;
    // The URL can be revoked by its owner. Keep the Blob this handle resolved.
    final pending = _borrowedBlobs[file] = _blob(file.path);
    try {
      return await pending;
    } catch (_) {
      if (identical(_borrowedBlobs[file], pending)) _borrowedBlobs[file] = null;
      rethrow;
    }
  }
}

/// Drops this handle's resolved Blob while leaving externally owned URLs intact.
Future<void> releaseFile(XFile file) async {
  _borrowedBlobs[file] = null;
}

web.File? _asFile(web.Blob? blob) =>
    blob != null && blob.isA<web.File>() ? blob as web.File : null;
const _readableSchemes = {'blob', 'data', 'http', 'https'};

/// Browser paths already carry the URL to expose as the resource URI.
String resourceUri(String path) => path;
Future<web.File?> _knownFile(XFile file) async {
  if (file is WebXFile) return _asFile(file.blob);
  if (!file.path.startsWith('blob:')) return null;
  try {
    return _asFile(await file.getBlob());
  } catch (_) {
    return null;
  }
}

/// Reads a browser File's name when that metadata is available on the Blob.
Future<String?> fileName(XFile file) async => (await _knownFile(file))?.name;

/// Checks browser URL access or an already resolved Blob. Local directories
/// cannot be inspected from the page.
Future<bool> exists(XEntity entity) async {
  if (entity is! XFile) return false;
  final path = entity.path;
  // Files exposed by the web picker are Blob URLs. A local filesystem path
  // must never be interpreted as a request to the application's web server.
  if (!_readableSchemes.contains(Uri.tryParse(path)?.scheme)) {
    return false;
  }
  try {
    if (path.startsWith('blob:')) {
      await entity.getBlob();
      return true;
    }
    return (await web.window.fetch(path.toJS).toDart).ok;
  } catch (_) {
    return false;
  }
}

/// Whether this handle resolves to a browser-readable resource.
Future<bool> canRead(XEntity entity) => exists(entity);

/// Reports that local directories cannot be enumerated through a browser path.
Stream<XEntity> listDirectory(String path) => Stream.error(
  UnsupportedError('The web picker cannot enumerate filesystem directories.'),
);
Future<web.Blob> _blob(String path) async {
  final file = _blobs[path];
  if (file != null) return file;
  if (!_readableSchemes.contains(Uri.tryParse(path)?.scheme)) {
    throw UnsupportedError(
      'Browsers need a Blob, data, or HTTP URL to read a file.',
    );
  }
  final response = await web.window.fetch(path.toJS).toDart;
  if (!response.ok) throw StateError('Cannot read file: ${response.status}');
  return response.blob().toDart;
}

/// Reads all Blob bytes into a Dart-accessible buffer.
Future<Uint8List> read(XFile source) async =>
    (await (await source.getBlob()).arrayBuffer().toDart).toDart.asUint8List();

/// The byte count provided by the underlying Blob.
Future<int> length(XFile source) async => (await source.getBlob()).size;

/// Reads a browser File's modification time when present.
Future<DateTime?> modified(XFile source) async {
  final millis = (await _knownFile(source))?.lastModified;
  return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
}

/// Reads bounded Blob slices to avoid buffering the entire file for a range.
Stream<Uint8List> openRead(XFile source, int start, int? end) async* {
  final blob = await source.getBlob();
  final stop = math.min(end ?? blob.size, blob.size);
  for (var offset = start; offset < stop; offset += 1024 * 1024) {
    final limit = (offset + 1024 * 1024).clamp(0, stop);
    yield (await blob.slice(offset, limit).arrayBuffer().toDart).toDart
        .asUint8List();
  }
}

/// Starts a browser download and releases its temporary URL after the click.
Future<void> save(XFile source, String destination) async {
  final blob = await source.getBlob();
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = destination.isEmpty
        ? (await source.name() ?? 'download')
        : destination;
  try {
    web.document.body!.append(anchor);
    anchor.click();
  } finally {
    anchor.remove();
    // Keep the blob alive until the browser has accepted the download.
    Future<void>.delayed(
      const Duration(minutes: 1),
      () => web.URL.revokeObjectURL(url),
    );
  }
}
