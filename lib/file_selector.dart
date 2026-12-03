/// File picker compatibility API for callers that use `file_selector` 1.1.
///
/// This entry point keeps the synchronous [XFile.name] getter. Use
/// [XFile.asFileKitFile] to pass the same file to the main `file_kit.dart` API.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'src/file_io.dart'
    if (dart.library.js_interop) 'src/file_web.dart'
    as storage;
import 'src/picker.dart' as picker;
import 'src/types.dart' as modern;
import 'src/x_entity.dart' show FileStorageDetails;

export 'src/errors.dart';
export 'src/types.dart' show FileSaveLocation, XTypeGroup;

/// A file handle with the synchronous metadata getters used by `cross_file` 0.3.
///
/// Wrapping a selected file shares its data and lifetime with [asFileKitFile].
class XFile {
  /// Exposes an existing file through the compatibility API without copying data.
  const XFile.fromFileKitFile(this.asFileKitFile);

  /// The original handle, with asynchronous metadata and the same access grant.
  final modern.XFile asFileKitFile;

  /// Legacy spelling of [XFile.fromFileKitFile] for file_manage callers.
  @Deprecated('Use XFile.fromFileKitFile.')
  const XFile.fromFileManageFile(modern.XFile file)
    : this.fromFileKitFile(file);

  /// Legacy spelling of [asFileKitFile] for file_manage callers.
  @Deprecated('Use asFileKitFile.')
  modern.XFile get asFileManageFile => asFileKitFile;

  /// Legacy spelling of [XFile.fromFileKitFile] for filer callers.
  @Deprecated('Use XFile.fromFileKitFile.')
  const XFile.fromFilerFile(modern.XFile file) : this.fromFileKitFile(file);

  /// Legacy spelling of [asFileKitFile] for filer callers.
  @Deprecated('Use asFileKitFile.')
  modern.XFile get asFilerFile => asFileKitFile;

  /// Wraps [path] and optional metadata already supplied by the caller.
  ///
  /// When [bytes] is supplied, reads use that buffer.
  XFile(
    String path, {
    String? mimeType,
    String? name,
    int? length,
    Uint8List? bytes,
    DateTime? lastModified,
  }) : this.fromFileKitFile(
         modern.XFile(
           path,
           mimeType: mimeType,
           name: name,
           length: length,
           bytes: bytes,
           lastModified: lastModified,
         ),
       );

  /// Creates a readable file from [bytes]. [name] suggests a browser download name.
  ///
  /// The buffer determines the byte count even when [length] is provided.
  XFile.fromData(
    Uint8List bytes, {
    String? mimeType,
    String? path,
    String? name,
    int? length,
    DateTime? lastModified,
  }) : this.fromFileKitFile(
         modern.XFile.fromData(
           bytes,
           mimeType: mimeType,
           path: path,
           name: name,
           length: length,
           lastModified: lastModified,
         ),
       );

  /// The supplied name or path basename. An unnamed Blob has an empty name.
  String get name => asFileKitFile.cachedName;

  /// The file path, document URI or browser preview URL.
  ///
  /// A browser preview URL can outlive this wrapper. Call [dispose] once all
  /// widgets using the URL have finished with it.
  String get path => storage.selectorPath(asFileKitFile);

  /// The MIME type when supplied by the picker or constructor.
  String? get mimeType => asFileKitFile.mimeType;

  /// Returns the byte count, reading the entire stream if size metadata is missing.
  Future<int> length() async =>
      await asFileKitFile.length() ??
      await openRead().fold<int>(0, (total, bytes) => total + bytes.length);

  /// Returns the modification time, using the Unix epoch when it is unknown.
  Future<DateTime> lastModified() async =>
      await asFileKitFile.lastModified() ??
      DateTime.fromMillisecondsSinceEpoch(0);

  /// Reads the entire file into memory.
  Future<Uint8List> readAsBytes() => asFileKitFile.readAsBytes();

  /// Reads and decodes the entire file using [encoding], which defaults to UTF-8.
  Future<String> readAsString({Encoding encoding = utf8}) =>
      asFileKitFile.readAsString(encoding: encoding);

  /// Streams bytes from [start] inclusive to [end] exclusive, stopping at EOF.
  /// Omitting the offsets streams the entire file.
  Stream<Uint8List> openRead([int? start, int? end]) =>
      asFileKitFile.openRead(start, end);

  /// Copies the contents to [path] or downloads them under that name on web.
  Future<void> saveTo(String path) => asFileKitFile.saveTo(path);

  /// Releases the temporary file, browser URL or grant held by [asFileKitFile].
  Future<void> dispose() => asFileKitFile.dispose();
}

/// Opens one file, returning a compatibility handle or `null` on cancellation.
///
/// [acceptedTypeGroups] filters the file types. [initialDirectory] and
/// [confirmButtonText] apply where the picker supports them. Release the
/// returned file with [XFile.dispose] after reading or previewing it.
Future<XFile?> openFile({
  List<modern.XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? confirmButtonText,
}) async {
  final file = await picker.openFile(
    acceptedTypeGroups: acceptedTypeGroups,
    initialDirectory: initialDirectory,
    confirmButtonText: confirmButtonText,
  );
  return file == null ? null : XFile.fromFileKitFile(file);
}

/// Opens a multiple-file picker with the same filter and UI options as [openFile].
///
/// Cancellation returns an empty list. Dispose each selected handle after use.
Future<List<XFile>> openFiles({
  List<modern.XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? confirmButtonText,
}) async {
  final files = await picker.openFiles(
    acceptedTypeGroups: acceptedTypeGroups,
    initialDirectory: initialDirectory,
    confirmButtonText: confirmButtonText,
  );
  return files.map(XFile.fromFileKitFile).toList();
}

/// Chooses where to save a file, or returns `null` on native picker cancellation.
///
/// Supply [suggestedName] as a filename. On web, omitting it yields an empty
/// path so [XFile.saveTo] can use the source file's name. The system applies
/// the filter, initial directory, button label and directory creation option
/// where supported.
Future<modern.FileSaveLocation?> getSaveLocation({
  List<modern.XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? suggestedName,
  String? confirmButtonText,
  bool? canCreateDirectories,
}) {
  // An empty web destination lets XFile.saveTo use the file's own name.
  if (kIsWeb && suggestedName == null) {
    return Future.value(const modern.FileSaveLocation(''));
  }
  return picker.getSaveLocation(
    acceptedTypeGroups: acceptedTypeGroups,
    initialDirectory: initialDirectory,
    suggestedName: suggestedName,
    confirmButtonText: confirmButtonText,
    canCreateDirectories: canCreateDirectories,
  );
}

/// Selects one directory. Cancellation and web return `null`.
///
/// On Android this entry point prefers an accessible local path and otherwise
/// returns a document tree URI. The native picker applies [initialDirectory],
/// [confirmButtonText] and [canCreateDirectories] where supported.
Future<String?> getDirectoryPath({
  String? initialDirectory,
  String? confirmButtonText,
  bool? canCreateDirectories,
}) => picker.getDirectoryPath(
  initialDirectory: initialDirectory,
  confirmButtonText: confirmButtonText,
  canCreateDirectories: canCreateDirectories,
  preferLocalPath: true,
);

/// Selects multiple directories with the same location rules as [getDirectoryPath].
///
/// Android and OHOS return at most one directory. Cancellation and web return an
/// empty list. The nullable element type preserves the original signature.
Future<List<String?>> getDirectoryPaths({
  String? initialDirectory,
  String? confirmButtonText,
  bool? canCreateDirectories,
}) async => List<String?>.of(
  await picker.getDirectoryPaths(
    preferLocalPath: true,
    initialDirectory: initialDirectory,
    confirmButtonText: confirmButtonText,
    canCreateDirectories: canCreateDirectories,
  ),
);
