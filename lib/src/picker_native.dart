import 'dart:io';
import 'channel.dart';
import 'file_io.dart' as storage;
import 'types.dart';

/// Runs the native picker and gives each result the appropriate resource owner.
Future<List<XFile>> open(Map<String, Object?> options, bool multiple) async {
  _validateFilters(options);
  final result = await fileKitInvoke<List<Object?>>('openFiles', {
    ...options,
    'multiple': multiple,
  });
  return [for (final entry in result ?? []) _decodeFile(entry!)];
}

XFile _decodeFile(Object entry) {
  if (entry is String) return _PickedFile(entry);
  final info = entry as Map;
  final mime = info['mimeType'] as String?;
  final name = info['name'] as String?;
  if (info['path'] case final String path) {
    return _PickedFile(
      path,
      mimeType: mime,
      name: name,
      macOSGrant: info['release'] == true,
    );
  }
  if (info['release'] == true) {
    return _PickedScopedFile(
      uri: info['uri'] as String,
      name: name,
      mimeType: mime,
    );
  }
  return ScopedStorageXFile(
    uri: info['uri'] as String,
    name: name,
    mimeType: mime,
    length: (info['size'] as num?)?.toInt(),
    lastModified: info['modifiedMillis'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(info['modifiedMillis'] as int),
  );
}

void _validateFilters(Map<String, Object?> options) {
  final allowed = Platform.isWindows
      ? ['extensions']
      : (Platform.isMacOS || Platform.isIOS)
      ? ['extensions', 'mimeTypes', 'uniformTypeIdentifiers']
      : ['extensions', 'mimeTypes'];
  for (final group in (options['groups'] as List).cast<Map>()) {
    final all = [
      'extensions',
      'mimeTypes',
      'uniformTypeIdentifiers',
      'webWildCards',
    ];
    bool present(String key) => (group[key] as List?)?.isNotEmpty == true;
    if (all.any(present) && !allowed.any(present)) {
      throw ArgumentError(
        'File filters on ${Platform.operatingSystem} require ${allowed.join(' or ')}.',
      );
    }
  }
}

class _PickedFile extends FileSystemXFile {
  _PickedFile(
    super.path, {
    super.mimeType,
    super.name,
    this.macOSGrant = false,
  });
  final bool macOSGrant;
  Future<void>? _release;

  @override
  Future<void> dispose() =>
      _release ??= storage.releasePaths([path], macOSGrant: macOSGrant);
}

class _PickedScopedFile extends ScopedStorageXFile {
  _PickedScopedFile({required super.uri, super.name, super.mimeType});
  Future<void>? _release;
  @override
  Future<void> dispose() async {
    await super.dispose();
    await (_release ??= storage.releasePaths([uri]));
  }
}

/// Requests native directory paths or tree URIs. Cancellation yields an empty list.
Future<List<String>> directories(
  Map<String, Object?> options,
  bool multiple,
) async {
  final result = await fileKitInvoke<List<Object?>>('getDirectoryPaths', {
    ...options,
    'multiple': multiple,
  });
  return (result ?? []).cast<String>();
}

/// Converts the native path and optional filter index into a save destination.
Future<FileSaveLocation?> saveLocation(
  Map<String, Object?> options,
  List<XTypeGroup> groups,
) async {
  _validateFilters(options);
  final result = await fileKitInvoke<Object>('getSaveLocation', options);
  if (result == null) return null;
  if (result is String) return FileSaveLocation(result);
  final map = result as Map;
  final index = map['filterIndex'] as int?;
  return FileSaveLocation(
    map['path'] as String,
    activeFilter: index != null && index >= 0 && index < groups.length
        ? groups[index]
        : null,
  );
}
