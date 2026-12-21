import 'dart:convert';

import 'package:path/path.dart' as p;

import 'channel.dart';
import 'errors.dart';
import 'storage.dart';

/// An OHOS sync root registered by the current application.
final class CloudDiskRoot {
  const CloudDiskRoot._(
    this.path,
    this.displayNameResId,
    this.alias,
    this.active,
  );

  /// Absolute local sync folder path.
  final String path;

  /// String resource ID provided by the host application.
  final int displayNameResId;

  /// User-defined alias, or an empty string for the resource name.
  final String alias;

  /// Whether the sync root is active.
  final bool active;
}

/// Optional OHOS CloudDiskManager integration for apps providing a sync service.
///
/// Check [FileStorageCapabilities.canManageCloudDisk] first. The host is
/// responsible for obtaining access and syncing data. These operations only
/// manage the operating system's registration of sync folders.
abstract final class OhosCloudDisk {
  /// Lists the current app's registered roots, including inactive folders.
  static Future<List<CloudDiskRoot>> getSyncFolders() async {
    final result = await _run('list');
    return [
      for (final item
          in (result['roots'] as List).cast<Map<Object?, Object?>>())
        CloudDiskRoot._(
          item['path'] as String,
          item['displayNameResId'] as int,
          item['alias'] as String,
          item['active'] as bool,
        ),
    ];
  }

  /// Registers an authorized directory. The system validates its eligibility.
  static Future<void> registerSyncFolder({
    required String path,
    required int displayNameResId,
    String alias = '',
    bool active = true,
  }) async {
    RangeError.checkValueInInterval(
      displayNameResId,
      1,
      0xffffffff,
      'displayNameResId',
    );
    await _run(
      'register',
      path: path,
      id: displayNameResId,
      alias: alias,
      active: active,
    );
  }

  /// Activates an existing sync root.
  static Future<void> activateSyncFolder(String path) async {
    await _run('activate', path: path);
  }

  /// Deactivates an existing sync root without unregistering it.
  static Future<void> deactivateSyncFolder(String path) async {
    await _run('deactivate', path: path);
  }

  /// Changes the displayed alias. Pass an empty string to clear it.
  static Future<void> updateCustomAlias(String path, String alias) async {
    await _run('rename', path: path, alias: alias);
  }

  /// Removes a sync root registration. Finish syncing and preserve any
  /// placeholder-backed data before requesting removal.
  static Future<void> unregisterSyncFolder(String path) async {
    await _run('unregister', path: path);
  }

  static Future<Map<Object?, Object?>> _run(
    String operation, {
    String path = '',
    int id = 0,
    String alias = '',
    bool active = false,
  }) async {
    if (operation != 'list' &&
        (!p.posix.isAbsolute(path) ||
            p.posix.normalize(path) == '/' ||
            path.split('/').contains('..') ||
            path.contains('\x00'))) {
      throw ArgumentError.value(
        path,
        'path',
        'Expected an absolute local directory',
      );
    }
    if (alias.isNotEmpty &&
        (alias.trim().isEmpty ||
            alias == '.' ||
            alias == '..' ||
            utf8.encode(alias).length > 255 ||
            RegExp(r'[\x00-\x1f\\/*?<>|:"]').hasMatch(alias))) {
      throw ArgumentError.value(
        alias,
        'alias',
        'Invalid OHOS sync folder name',
      );
    }
    final result =
        await invokeStorageMethod<Map<Object?, Object?>>('ohosCloudDisk', {
          'operation': operation,
          'path': path,
          'displayNameResId': id,
          'alias': alias,
          'active': active,
        });
    if (result == null || result['code'] != 0) {
      throw FileKitException(
        operation,
        result?['code'] == 801 ? 'UNSUPPORTED' : 'CLOUD_DISK',
        'OHOS sync folder operation failed.',
        details: result?['code'],
      );
    }
    return result;
  }
}
