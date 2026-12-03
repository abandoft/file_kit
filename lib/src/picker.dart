import 'types.dart';
import 'picker_web.dart' if (dart.library.io) 'picker_native.dart' as native;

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

/// Opens the system file picker. Returns null when the user cancels.
/// On Android, iOS and OHOS, [preferStreaming] reads the selected URI without a local copy.
/// Call [XFile.dispose] after reading the selected file.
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

/// Selects one or more files. [preferStreaming] has the same meaning as in [openFile].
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

/// Chooses a destination for [XFile.saveTo]. Some systems create the file here.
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

/// Returns a directory path, an Android document tree URI, or null.
/// On Android, [preferLocalPath] returns a local path when the selected
/// directory's contents are also visible through the filesystem.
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

/// Selects directories where the system picker supports it. On web returns [].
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
