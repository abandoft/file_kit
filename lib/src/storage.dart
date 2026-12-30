import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'channel.dart';
import 'errors.dart';
import 'storage_stub.dart' if (dart.library.io) 'storage_io.dart' as local;

/// A named root for browsing, importing and exporting files.
///
/// Browsing accepts local paths and Android document trees. Publishing an
/// Android workspace requires an existing local directory.
class FileWorkspace {
  /// Identifies the [path] with a stable [id] and a user-facing [name].
  const FileWorkspace({
    required this.id,
    required this.name,
    required this.path,
  });

  /// Stable host identifier. Never reuse it for an unrelated project.
  final String id;

  /// The name displayed in the workspace chooser.
  final String name;

  /// The native directory path or complete Android `content://` tree URI.
  final String path;
}

/// Features exposed by the current device and host application configuration.
///
/// A supported picker can still be canceled, and a provider may deny a grant.
final class FileStorageCapabilities {
  const FileStorageCapabilities._(this._values);

  final Map<Object?, Object?> _values;

  /// A system directory picker is available.
  bool get canPickDirectory => _values['pickDirectory'] == true;

  /// The platform provides a way to retain a picked directory across launches.
  bool get canPersistDirectory => _values['persistDirectory'] == true;

  /// The host registered the opt-in Android DocumentsProvider.
  bool get canShareWorkspaces => _values['shareWorkspaces'] == true;

  /// A folder can be offered to a file manager. A handler may still be absent.
  bool get canOpenInFileManager => _values['openInFileManager'] == true;

  /// The OHOS system advertises CloudDiskManager for sync roots.
  bool get canManageCloudDisk => _values['cloudDisk'] == true;

  /// OHOS supports the public app download folder picker.
  bool get canRequestDownloadDirectory => _values['downloadDirectory'] == true;

  /// The host's shared iOS Documents folder or its HarmonyOS 26+ donation
  /// under application filesDir. The system file manager controls visibility.
  /// Null if the host or platform has no supported sharing declaration.
  String? get sharedDocumentsPath => _values['sharedDocumentsPath'] as String?;

  /// Whether the host limited the system's access to the shared folder to reads.
  bool get sharedDocumentsReadOnly =>
      _values['sharedDocumentsReadOnly'] == true;

  static FileStorageCapabilities _decode(Map<Object?, Object?> values) {
    final profile = values['ohosSharingProfile'];
    final base = values['ohosFilesDir'];
    if (profile is String && base is String && p.posix.isAbsolute(base)) {
      try {
        final json = jsonDecode(profile);
        final share = json is Map ? json['share_files'] : null;
        if (share is Map) {
          final root = share['sharingOSPath'];
          final suffix = share['sharingOSSubpath'];
          final mode = share['sharingOSPermission'];
          final scopes = share['scopes'];
          // Resolve only the application files namespace, never cache, cloud
          // or another encryption level. The OS requires an exact scope match.
          const files = '/el2/base/files';
          if (root is String &&
              RegExp(
                r'^/el2/base/files(/[a-zA-Z0-9_-]+){0,7}$',
              ).hasMatch(root) &&
              suffix is String &&
              RegExp(r'^(/[-a-zA-Z0-9_]{1,31})?$').hasMatch(suffix) &&
              (mode == 'r' || mode == 'r+w') &&
              scopes is List &&
              scopes.any(
                (s) =>
                    s is Map &&
                    s['path'] == root &&
                    (s['permission'] == 'r+w' || s['permission'] == mode),
              )) {
            return FileStorageCapabilities._({
              ...values,
              'sharedDocumentsPath': p.posix.normalize(
                '$base${root.substring(files.length)}$suffix',
              ),
              'sharedDocumentsReadOnly': mode == 'r',
            });
          }
        }
      } on FormatException {
        // A malformed optional profile must not break other capabilities.
      }
    }
    return FileStorageCapabilities._(values);
  }
}

/// Persistent directory access and explicit integration with system file UIs.
abstract final class FileKit {
  /// Queries the native backend without displaying a picker or granting access.
  static Future<FileStorageCapabilities> getStorageCapabilities() async {
    try {
      final values = await fileKitInvoke<Map<Object?, Object?>>(
        'getStorageCapabilities',
        const {},
      );
      return FileStorageCapabilities._decode(values ?? const {});
    } on MissingPluginException {
      return FileStorageCapabilities._(local.capabilities);
    }
  }

  /// Maps a saved iOS Documents path into the same folder in the current
  /// application container. Use only for paths owned by this app.
  ///
  /// Returns null for unrelated folders or paths with parent traversal.
  /// Does not move files or check that the returned path exists.
  static String? rebaseIosDocumentPath(
    String savedPath, {
    required String currentRoot,
  }) {
    final container = RegExp(
      r'/Containers/Data/Application/[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}/Documents(?=/|$)',
      caseSensitive: false,
    );
    String? documents(String path) {
      if (!p.posix.isAbsolute(path) ||
          path.contains('\x00') ||
          path.split('/').contains('..')) {
        return null;
      }
      final match = container.firstMatch(path);
      return match == null ? null : path.substring(0, match.end);
    }

    final old = documents(savedPath);
    final current = documents(currentRoot);
    if (old == null || current == null) return null;
    final path = p.posix.normalize(current + savedPath.substring(old.length));
    return p.posix.isWithin(currentRoot, path) ? path : null;
  }

  // A slow refresh must not restore a workspace after a subsequent removal.
  static Future<void> _updates = Future<void>.value();

  static Future<T> _enqueue<T>(Future<T> Function() update) {
    final next = _updates.then((_) => update());
    _updates = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// Refreshes Android shares from a complete snapshot of local workspaces.
  ///
  /// Drops missing directories, files and symbolic links, and numbers repeated
  /// display names in input order. An empty result clears all previous shares.
  /// Returns false without publishing when workspace sharing is unavailable.
  /// Use [setSharedWorkspaces] to reject unavailable directories instead.
  static Future<bool> syncSharedWorkspaces(
    Iterable<FileWorkspace> workspaces, {
    bool readOnly = false,
  }) {
    final snapshot = workspaces.toList(growable: false);
    return _enqueue(() async {
      if (!(await getStorageCapabilities()).canShareWorkspaces) return false;
      await _publish(snapshot, readOnly: readOnly, refresh: true);
      return true;
    });
  }

  /// Publishes exactly [workspaces] under one Android file manager entry.
  ///
  /// The host must register FileKitDocumentsProvider in its manifest. Passing
  /// an empty list removes all shares. Removing a share leaves files intact.
  /// [readOnly] applies to the entire published list, including existing URIs.
  /// Only share dedicated directories whose contents the user may access.
  /// Duplicate or nested roots are rejected before the current list changes.
  static Future<void> setSharedWorkspaces(
    List<FileWorkspace> workspaces, {
    bool readOnly = false,
  }) {
    final snapshot = workspaces.toList(growable: false);
    return _enqueue(
      () => _publish(snapshot, readOnly: readOnly, refresh: false),
    );
  }

  static Future<void> _publish(
    List<FileWorkspace> workspaces, {
    required bool readOnly,
    required bool refresh,
  }) async {
    final ids = <String>{};
    final names = <String>{};
    final entries = <Map<String, String>>[];
    for (final workspace in workspaces) {
      final id = _nonEmpty(workspace.id, 'id');
      if (!ids.add(id)) {
        throw ArgumentError.value(id, 'id', 'Duplicate workspace');
      }
      final name = _nonEmpty(workspace.name, 'name');
      if (name == '.' || name == '..' || RegExp(r'[/\\]').hasMatch(name)) {
        throw ArgumentError.value(name, 'name', 'Expected one directory name');
      }
      final path = _nonEmpty(workspace.path, 'path');
      if (!p.posix.isAbsolute(path) ||
          p.posix.normalize(path) == '/' ||
          path.split('/').contains('..')) {
        throw ArgumentError.value(
          path,
          'path',
          'Expected an absolute local subdirectory',
        );
      }
      var label = name;
      if (refresh) {
        if (!await local.isDirectory(p.posix.normalize(path))) continue;
        for (var n = 2; !names.add(label); n++) {
          label = '$name ($n)';
        }
      }
      entries.add({'id': id, 'name': label, 'path': path});
    }
    await invokeStorageMethod<void>('setSharedWorkspaces', {
      'workspaces': entries,
      'readOnly': readOnly,
    });
  }

  /// Reads the Android registry, including offline roots, using canonical paths.
  static Future<List<FileWorkspace>> getSharedWorkspaces() async {
    final entries = await invokeStorageMethod<List<Object?>>(
      'getSharedWorkspaces',
      const {},
    );
    return [
      for (final info in (entries ?? const []).cast<Map>())
        FileWorkspace(
          id: info['id'] as String,
          name: info['name'] as String,
          path: info['path'] as String,
        ),
    ];
  }

  /// Selects a directory and saves its access under [key] on this device.
  ///
  /// Returns a tree URI on Android, a local path on Apple platforms and OHOS,
  /// or null on cancellation. Cancellation leaves the previous selection intact.
  /// The default requests read and write access, including permission to create
  /// files in an Android document tree. No temporary grant is silently
  /// substituted for a persistent one. Use a distinct key for each selection.
  static Future<String?> pickPersistentDirectory({
    String key = 'default',
    String? initialDirectory,
    bool writable = true,
  }) async => invokeStorageMethod<String>('pickPersistentDirectory', {
    'key': _nonEmpty(key, 'key'),
    'initialDirectory': initialDirectory,
    'writable': writable,
  });

  /// Reopens the saved folder and returns its current location.
  ///
  /// Returns null for an unknown [key]. A revoked or unavailable grant throws
  /// [FileKitException] so the caller can offer to retry or pick again.
  static Future<String?> restoreDirectoryAccess({
    String key = 'default',
  }) async => invokeStorageMethod<String>('restoreDirectoryAccess', {
    'key': _nonEmpty(key, 'key'),
  });

  /// Ends active access where applicable. The saved grant can be restored.
  /// Android keeps the OS grant until [revokeDirectoryAccess] is called.
  static Future<void> releaseDirectoryAccess({String key = 'default'}) async =>
      invokeStorageMethod<void>('releaseDirectoryAccess', {
        'key': _nonEmpty(key, 'key'),
      });

  /// Forgets [key] and releases permissions owned by this registration.
  /// The directory and its files are preserved.
  static Future<void> revokeDirectoryAccess({String key = 'default'}) async =>
      invokeStorageMethod<void>('revokeDirectoryAccess', {
        'key': _nonEmpty(key, 'key'),
      });

  /// Asks OHOS for its public Download subdirectory for this application.
  ///
  /// Returns a document URI, or null on cancellation. Set [preferLocalPath]
  /// to require a writable local path for direct exports through dart:io.
  static Future<String?> requestDownloadDirectory({
    bool preferLocalPath = false,
  }) => invokeStorageMethod<String>('requestDownloadDirectory', {
    'preferLocalPath': preferLocalPath,
  });

  /// Asks the system to display a directory. Returns false when unavailable.
  ///
  /// Android accepts published paths or accessible content URIs. OHOS accepts
  /// local public document paths or their file://docs URIs. A true result
  /// means the system accepted the request, not that a user chose a file.
  static Future<bool> openInFileManager(String path) async {
    _nonEmpty(path, 'path');
    try {
      return await fileKitInvoke<bool>('openInFileManager', {'path': path}) ??
          false;
    } on MissingPluginException {
      return local.openDirectory(path);
    }
  }

  static String _nonEmpty(String value, String field) {
    if (value.trim().isEmpty || RegExp(r'[\x00-\x1f]').hasMatch(value)) {
      throw ArgumentError.value(value, field);
    }
    return value;
  }
}
