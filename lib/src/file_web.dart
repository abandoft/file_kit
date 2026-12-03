import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:web/web.dart' as web;
import 'x_entity.dart';

class FileSystemXFile extends XFile {
  FileSystemXFile(
    super.path, {
    super.name,
    super.mimeType,
    super.length,
    super.lastModified,
  });
  FileSystemXFile.fromUri(Uri uri) : super(uri.toFilePath());

  @override
  String get uri => Uri.file(path).toString();
  Future<XFile> writeAsBytes(Uint8List bytes) =>
      Future.error(UnsupportedError('Use XFile.saveTo to download a file.'));
}

class FileSystemXDirectory extends XDirectory {
  const FileSystemXDirectory(this.path);
  FileSystemXDirectory.fromUri(Uri uri) : this(uri.toFilePath());
  final String path;

  @override
  String get uri => Uri.directory(path).toString();
  @override
  Future<bool> exists() async => false;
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

class SecurityScope {
  SecurityScope(String uri);
  Future<bool> start() => Future.error(
    UnsupportedError('Security-scoped URLs require an Apple platform.'),
  );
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
  /// Set [autoRevokeObjectUrl] to false when another browser component owns
  /// the URL lifetime. An explicit [dispose] always releases the URL.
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
  final web.Blob blob;
  final String? _filename;
  bool _autoRevoke;
  String? _url;
  bool _disposed = false;
  @override
  String get path {
    if (_disposed && _url == null) throw StateError('File has been disposed');
    return _url ??= _ownBlob(this, blob, _autoRevoke);
  }

  @override
  Future<String?> name() async => _filename;
  @override
  Future<bool> exists() async => !_disposed;
  @override
  Future<bool> canRead() => exists();
  @override
  Future<void> dispose() async {
    _disposed = true;
    _releaseBlob(this, _url);
  }
}

// The legacy API lets a widget keep just the URL, e.g. Image.network(file.path).
// The browser retains it until explicit disposal or the document is unloaded.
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

extension WebFileAccess on XFile {
  /// Returns the browser object without copying a selected file into Dart memory.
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

Future<void> releaseFile(XFile file) async {
  _borrowedBlobs[file] = null;
}

web.File? _asFile(web.Blob? blob) =>
    blob != null && blob.isA<web.File>() ? blob as web.File : null;
const _readableSchemes = {'blob', 'data', 'http', 'https'};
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

Future<String?> fileName(XFile file) async => (await _knownFile(file))?.name;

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

Future<bool> canRead(XEntity entity) => exists(entity);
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

Future<Uint8List> read(XFile source) async =>
    (await (await source.getBlob()).arrayBuffer().toDart).toDart.asUint8List();
Future<int> length(XFile source) async => (await source.getBlob()).size;
Future<DateTime?> modified(XFile source) async {
  final millis = (await _knownFile(source))?.lastModified;
  return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
}

Stream<Uint8List> openRead(XFile source, int start, int? end) async* {
  final blob = await source.getBlob();
  final stop = math.min(end ?? blob.size, blob.size);
  for (var offset = start; offset < stop; offset += 1024 * 1024) {
    final limit = (offset + 1024 * 1024).clamp(0, stop);
    yield (await blob.slice(offset, limit).arrayBuffer().toDart).toDart
        .asUint8List();
  }
}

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
