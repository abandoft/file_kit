import 'dart:io';

import 'package:path/path.dart' as p;
import 'types.dart';
import 'archive_import.dart' show checkedProjectTarget, safeZipPath;
import 'channel.dart';
import 'workspace_paths.dart';

/// A child's display name, path relative to the workspace and readable resource.
typedef WorkspaceChild = ({String name, String relativePath, XEntity resource});

/// Whether a workspace is addressed by an Android content-provider URI.
bool isDocumentTree(String path) => path.startsWith('content://');

/// Lists the immediate visible children of [relative] in a local or document-tree root.
Future<List<WorkspaceChild>> workspaceChildren(
  String root,
  String relative,
) async {
  if (isDocumentTree(root)) {
    final tree = DocumentTree(root);
    final parent = await tree.directory(relative);
    return tree.children(parent, relative);
  }
  final dir = Directory(checkedProjectTarget(root, relative));
  final result = <WorkspaceChild>[];
  await for (final item in dir.list(followLinks: false)) {
    final name = p.basename(item.path);
    if (isImportStagingName(name) || item is Link) continue;
    if (item is! File && item is! Directory) continue;
    result.add((
      name: name,
      relativePath: p.posix.join(relative, name),
      resource: item is Directory
          ? XDirectory.fileSystem(path: item.path)
          : XFile.fileSystem(path: item.path),
    ));
  }
  return result;
}

/// Resolves workspace paths through Android document IDs, caching listings for a walk.
class DocumentTree {
  /// Creates a resolver for one picker-granted tree.
  DocumentTree(this.root);

  /// The original tree URI used as the base for directory lookups.
  final String root;
  final _listings = <String, Map<String, Map>>{};

  Future<Map<String, Map>> _entries(String parent) async {
    if (_listings[parent] case final cached?) return cached;
    final rows = await fileKitInvoke<List<Object?>>('listDirectory', {
      'uri': parent,
    });
    if (rows == null) {
      throw FileSystemException('Cannot read document directory', parent);
    }
    final entries = <String, Map>{};
    for (final row in rows.cast<Map>()) {
      final name = row['name'] as String;
      if (isImportStagingName(name)) continue;
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\')) {
        throw FileSystemException('Invalid document name', name);
      }
      if (entries.containsKey(name)) {
        throw FileSystemException('Ambiguous document name', name);
      }
      entries[name] = row;
    }
    return _listings[parent] = entries;
  }

  /// Resolves a workspace-relative directory path to its opaque provider URI.
  Future<String> directory(String relative) async {
    var uri = root;
    if (relative.isEmpty) return uri;
    for (final name in safeZipPath(relative).split('/')) {
      final entry = (await _entries(uri))[name];
      if (entry == null || entry['isDirectory'] != true) {
        throw FileSystemException('Directory unavailable', relative);
      }
      uri = entry['uri'] as String;
    }
    return uri;
  }

  /// Lists [parent] by URI and attaches child paths beneath [relative].
  Future<List<WorkspaceChild>> children(String parent, String relative) async {
    final entries = await _entries(parent);
    return [
      for (final pair in entries.entries)
        (
          name: pair.key,
          relativePath: p.posix.join(relative, pair.key),
          resource: pair.value['isDirectory'] == true
              ? XDirectory.scopedStorage(uri: pair.value['uri'] as String)
              : ScopedStorageXFile(
                  uri: pair.value['uri'] as String,
                  name: pair.key,
                  mimeType: pair.value['mimeType'] as String?,
                ),
        ),
    ];
  }

  /// Traverses children below [relative], detecting repeated directory URIs.
  Stream<WorkspaceChild> walk(
    String relative, {
    required bool recursive,
  }) async* {
    final start = await directory(relative);
    final visited = <String>{start};
    final pending = [(start, relative)];
    while (pending.isNotEmpty) {
      final (parent, path) = pending.removeLast();
      for (final child in await children(parent, path)) {
        yield child;
        if (recursive && child.resource is XDirectory) {
          if (!visited.add(child.resource.uri)) {
            throw FileSystemException(
              'Cyclic document tree',
              child.relativePath,
            );
          }
          pending.add((child.resource.uri, child.relativePath));
        }
      }
    }
  }

  /// Creates a named child under the workspace-relative [parent] directory.
  Future<void> createFolder(String parent, String name) async {
    await fileKitInvoke<String>('createDocumentFolder', {
      'uri': await directory(parent),
      'name': name,
    });
  }

  /// Returns existing files in [paths] and fails if a directory blocks a destination.
  Future<List<String>> conflicts(String target, Iterable<String> paths) async {
    final destination = await directory(target);
    final collisions = <String>[];
    for (final path in paths) {
      var parent = destination;
      final parts = safeZipPath(path).split('/');
      for (var i = 0; i < parts.length; i++) {
        final name = parts[i];
        if (isImportStagingName(name)) {
          throw FileSystemException('Reserved directory', name);
        }
        final entry = (await _entries(parent))[name];
        if (entry == null) break;
        if (i == parts.length - 1) {
          if (entry['isDirectory'] == true) {
            throw FileSystemException('Destination is a directory', path);
          }
          collisions.add(path);
        } else if (entry['isDirectory'] != true) {
          throw FileSystemException('A file blocks a directory', name);
        }
        parent = entry['uri'] as String;
      }
    }
    return collisions;
  }

  /// Installs files from a local staging directory, honoring the confirmed overwrites.
  Future<int> install(
    String target,
    Directory stage,
    Set<String> confirmed,
  ) async {
    final uri = await directory(target);
    return (await fileKitInvoke<int>('installDocumentFiles', {
      'uri': uri,
      'staging': stage.path,
      'confirmed': confirmed.toList(),
    }))!;
  }
}
