/// File and directory pickers, portable file handles, and workspace tools.
///
/// Use [openFile] to get an [XFile]. Read it while its access grant or
/// temporary copy is available, then release it.
///
/// ```dart
/// Future<String?> pickText() async {
///   final file = await openFile();
///   if (file == null) return null;
///   try {
///     return await file.readAsString();
///   } finally {
///     await file.dispose();
///   }
/// }
/// ```
///
/// Native builds also expose workspace browsing and ZIP import and export.
/// Web builds expose browser `File` and `Blob` interop. Code that needs the
/// synchronous `XFile.name` getter can import `package:file_kit/file_selector.dart`.
///
/// [中文使用指南](https://github.com/abandoft/file_kit/blob/main/README-ZH.md) ·
/// [中文更新日志](https://github.com/abandoft/file_kit/blob/main/CHANGELOG-ZH.md)
///
/// @docImport 'src/picker.dart';
/// @docImport 'src/types.dart';
library;

export 'src/errors.dart';
export 'src/storage.dart';
export 'src/picker.dart'
    show
        openFile,
        openFiles,
        getDirectoryPath,
        getDirectoryPaths,
        getSaveLocation;
export 'src/platform_exports.dart'
    if (dart.library.io) 'src/native_exports.dart'
    if (dart.library.js_interop) 'src/web_exports.dart';
export 'src/types.dart';
