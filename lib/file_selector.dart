/// File selector API with the synchronous XFile.name used by file_selector 1.1.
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

/// A view of a modern XFile with the cross_file 0.3 calling convention.
/// Wrapping a selected file does not copy its bytes or acquire a second grant.
class XFile {
  const XFile.fromFileKitFile(this.asFileKitFile);

  final modern.XFile asFileKitFile;

  @Deprecated('Use XFile.fromFileKitFile.')
  const XFile.fromFileManageFile(modern.XFile file)
    : this.fromFileKitFile(file);

  @Deprecated('Use asFileKitFile.')
  modern.XFile get asFileManageFile => asFileKitFile;

  @Deprecated('Use XFile.fromFileKitFile.')
  const XFile.fromFilerFile(modern.XFile file) : this.fromFileKitFile(file);

  @Deprecated('Use asFileKitFile.')
  modern.XFile get asFilerFile => asFileKitFile;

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

  String get name => asFileKitFile.cachedName;
  String get path => storage.selectorPath(asFileKitFile);
  String? get mimeType => asFileKitFile.mimeType;
  Future<int> length() async =>
      await asFileKitFile.length() ??
      await openRead().fold<int>(0, (total, bytes) => total + bytes.length);
  Future<DateTime> lastModified() async =>
      await asFileKitFile.lastModified() ??
      DateTime.fromMillisecondsSinceEpoch(0);
  Future<Uint8List> readAsBytes() => asFileKitFile.readAsBytes();
  Future<String> readAsString({Encoding encoding = utf8}) =>
      asFileKitFile.readAsString(encoding: encoding);
  Stream<Uint8List> openRead([int? start, int? end]) =>
      asFileKitFile.openRead(start, end);
  Future<void> saveTo(String path) => asFileKitFile.saveTo(path);
  Future<void> dispose() => asFileKitFile.dispose();
}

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
