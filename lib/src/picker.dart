import 'types.dart';
import 'picker_web.dart' if (dart.library.io) 'picker_native.dart' as native;

/// Validates the proposed filename before it reaches a platform save dialog.
String checkedSuggestedName(String name) {
  if (name.trim().isEmpty ||
      name == '.' ||
      name == '..' ||
      RegExp(r'[\x00-\x1f/\\]').hasMatch(name)) {
    throw ArgumentError.value(name, 'suggestedName', 'Expected a file name');
  }
  return name;
}

Map<String, Object?> _options(
  List<XTypeGroup> groups,
  String? initial,
  String? confirm, {
  String? name,
  bool? create,
}) {
  return {
    'groups': groups.map((group) => group.toJSON()).toList(),
    'initialDirectory': initial,
    'confirmButtonText': confirm,
    'fileName': name == null ? null : checkedSuggestedName(name),
    'canCreateDirectories': create,
  };
}

/// Opens one file with the system picker. Cancellation returns `null`.
///
/// [acceptedTypeGroups] restricts the offered types. An empty list allows
/// every type. A group with no usable filter for the platform can throw
/// [ArgumentError]. [initialDirectory] and [confirmButtonText] are hints
/// for pickers that support them.
///
/// On Android, iOS and OHOS, [preferStreaming] opens the selected URI
/// directly, avoiding a temporary copy. In a browser, call this from a user
/// gesture. Call [XFile.dispose] when finished with the returned handle.
Future<XFile?> openFile({
  List<XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? confirmButtonText,
  bool preferStreaming = false,
}) async => (await native.open(
  _options(acceptedTypeGroups, initialDirectory, confirmButtonText)
    ..['preferStreaming'] = preferStreaming,
  false,
)).firstOrNull;

/// Opens a multiple-file picker and returns an empty list on cancellation.
///
/// [acceptedTypeGroups], [initialDirectory], [confirmButtonText] and
/// [preferStreaming] work as in [openFile]. Dispose each returned file after use.
Future<List<XFile>> openFiles({
  List<XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? confirmButtonText,
  bool preferStreaming = false,
}) => native.open(
  _options(acceptedTypeGroups, initialDirectory, confirmButtonText)
    ..['preferStreaming'] = preferStreaming,
  true,
);

/// Chooses a destination for [XFile.saveTo], returning `null` on cancellation.
///
/// [suggestedName] must be one filename. Blank names, path separators, ASCII
/// characters below U+0020, `.` and `..` throw [ArgumentError]. Native pickers
/// may create a placeholder. Pass [FileSaveLocation.path] to [XFile.saveTo] to write
/// the contents. On web the result contains a download name, defaulting to
/// `download`, and the download starts when the file is saved.
///
/// Pickers use [acceptedTypeGroups], [initialDirectory], [confirmButtonText]
/// and [canCreateDirectories] where supported. [FileSaveLocation.activeFilter]
/// identifies the selected group when reported by the system.
Future<FileSaveLocation?> getSaveLocation({
  List<XTypeGroup> acceptedTypeGroups = const [],
  String? initialDirectory,
  String? suggestedName,
  String? confirmButtonText,
  bool? canCreateDirectories,
}) => native.saveLocation(
  _options(
    acceptedTypeGroups,
    initialDirectory,
    confirmButtonText,
    name: suggestedName,
    create: canCreateDirectories,
  ),
  acceptedTypeGroups,
);

/// Selects one directory and returns its location, or `null` on cancellation.
///
/// Android returns a document tree URI. Set [preferLocalPath] to request a
/// local path when the same directory is accessible through the filesystem.
/// Other native platforms return a local path. On OHOS the provider must
/// allow direct access to that path. Web returns `null`.
/// [initialDirectory], [confirmButtonText] and [canCreateDirectories] are
/// applied where supported by the picker.
Future<String?> getDirectoryPath({
  String? initialDirectory,
  String? confirmButtonText,
  bool? canCreateDirectories,
  bool preferLocalPath = false,
}) async => (await native.directories(
  _options(
    [],
    initialDirectory,
    confirmButtonText,
    create: canCreateDirectories,
  )..['preferLocalPath'] = preferLocalPath,
  false,
)).firstOrNull;

/// Selects directories and returns their locations, or an empty list on cancellation.
///
/// Android and OHOS select one directory at a time. Web returns an empty list.
/// [initialDirectory], [confirmButtonText], [canCreateDirectories] and
/// [preferLocalPath] have the same meaning as in [getDirectoryPath].
Future<List<String>> getDirectoryPaths({
  String? initialDirectory,
  String? confirmButtonText,
  bool? canCreateDirectories,
  bool preferLocalPath = false,
}) => native.directories(
  _options(
    [],
    initialDirectory,
    confirmButtonText,
    create: canCreateDirectories,
  )..['preferLocalPath'] = preferLocalPath,
  true,
);
