import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'types.dart';
import 'archive_import.dart';
import 'workspace_paths.dart';
import 'workspace_tree.dart';

class FileWorkspace {
  const FileWorkspace({
    required this.id,
    required this.name,
    required this.path,
  });
  final String id;
  final String name;
  final String path;
}

typedef FileOperationRunner =
    Future<T> Function<T>(Future<T> Function() operation);

/// App-independent UI session. The host may integrate its own operation lock and
/// persist project metadata via onChanged; the plugin knows no database/auth types.
class FileManagerSession {
  FileManagerSession({
    required this.roots,
    this.onChanged,
    this.runner,
    this.isBusy,
    this.displayRoot = '/',
  });
  final List<FileWorkspace> roots;
  final Future<void> Function(FileWorkspace root)? onChanged;
  final FileOperationRunner? runner;
  final bool Function()? isBusy;

  /// Prefix used in the browser, for example `/` or `res://`.
  final String displayRoot;
  String displayPath(String relativePath) =>
      relativePath.isEmpty || displayRoot.isEmpty || displayRoot.endsWith('/')
      ? '$displayRoot$relativePath'
      : '$displayRoot/$relativePath';
  bool _running = false;
  bool get busy => _running || (isBusy?.call() ?? false);
  Future<T> runOperation<T>(Future<T> Function() action) async {
    if (busy) throw StateError('Another file operation is running');
    _running = true;
    try {
      return runner == null ? await action() : await runner!(action);
    } finally {
      _running = false;
    }
  }

  Future<void> changed(FileWorkspace root) async => onChanged?.call(root);

  /// Creates one child directory and notifies the host after it is on disk.
  Future<void> createDirectory(
    FileWorkspace root, {
    required String parentRelativePath,
    required String name,
  }) => runOperation(() async {
    final child = name.trim();
    if (child.contains('/') || child.contains('\\')) {
      throw const FormatException('Enter one folder name');
    }
    safeZipPath(child);
    if (isImportStagingName(child)) {
      throw FormatException('Reserved folder name: $child');
    }
    if (isDocumentTree(root.path)) {
      await DocumentTree(root.path).createFolder(parentRelativePath, child);
      await changed(root);
      return;
    }
    final parent = checkedProjectTarget(root.path, parentRelativePath);
    final destination = checkedProjectTarget(parent, safeZipPath(child));
    if (await FileSystemEntity.type(destination, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw FileSystemException('Folder already exists', destination);
    }
    await Directory(destination).create();
    await changed(root);
  });

  Future<List<WorkspaceDirectoryEntry>> listProjectDirectories(
    FileWorkspace root, {
    String parentRelativePath = '',
    bool recursive = true,
  }) async {
    if (isDocumentTree(root.path)) {
      final tree = DocumentTree(root.path);
      final result = <WorkspaceDirectoryEntry>[];
      await for (final child in tree.walk(
        parentRelativePath,
        recursive: recursive,
      )) {
        if (child.resource is XDirectory) {
          result.add(
            WorkspaceDirectoryEntry.document(
              child.name,
              child.relativePath,
              child.resource as XDirectory,
            ),
          );
        }
      }
      result.sort((a, b) => a.relativePath.compareTo(b.relativePath));
      return [
        WorkspaceDirectoryEntry.document(
          parentRelativePath.isEmpty
              ? root.name
              : p.posix.basename(parentRelativePath),
          parentRelativePath,
          XDirectory.scopedStorage(
            uri: await tree.directory(parentRelativePath),
          ),
        ),
        ...result,
      ];
    }
    final canonical = checkedProjectTarget(root.path, '');
    final directory = Directory(
      checkedProjectTarget(canonical, parentRelativePath),
    );
    final result = [
      WorkspaceDirectoryEntry(
        name: p.basename(directory.path),
        relativePath: parentRelativePath,
        directory: directory,
      ),
    ];
    await for (final entity in directory.list(
      recursive: recursive,
      followLinks: false,
    )) {
      if (entity is! Directory || _private(entity.path, canonical)) continue;
      result.add(
        WorkspaceDirectoryEntry(
          name: p.basename(entity.path),
          relativePath: _relative(entity.path, canonical),
          directory: entity,
        ),
      );
    }
    final children = result.skip(1).toList()
      ..sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return [result.first, ...children];
  }

  Future<List<WorkspaceFileEntry>> listProjectFiles(
    FileWorkspace root, {
    required String relativePath,
  }) async {
    final result = <WorkspaceFileEntry>[];
    if (isDocumentTree(root.path)) {
      await for (final child in DocumentTree(
        root.path,
      ).walk(relativePath, recursive: true)) {
        if (child.resource case final XFile file) {
          result.add(
            WorkspaceFileEntry.document(child.name, child.relativePath, file),
          );
        }
      }
      return result..sort((a, b) => a.relativePath.compareTo(b.relativePath));
    }
    final canonical = checkedProjectTarget(root.path, '');
    await for (final entity in Directory(
      checkedProjectTarget(root.path, relativePath),
    ).list(recursive: true, followLinks: false)) {
      if (entity is! File || _private(entity.path, canonical)) continue;
      result.add(
        WorkspaceFileEntry(
          name: p.basename(entity.path),
          relativePath: _relative(entity.path, canonical),
          file: entity,
        ),
      );
    }
    return result..sort((a, b) => a.relativePath.compareTo(b.relativePath));
  }

  Future<File> createProjectDirectoryArchive(
    FileWorkspace root, {
    required String relativePath,
  }) => exportDirectory(
    root.path,
    relativePath,
    relativePath.isEmpty ? root.name : p.posix.basename(relativePath),
  );
}

String _relative(String path, String root) =>
    p.split(p.relative(path, from: root)).join('/');
bool _private(String path, String root) =>
    _relative(path, root).split('/').any(isImportStagingName);

Future<File> exportDirectory(
  String root,
  String relativePath,
  String? name,
) async {
  if (isDocumentTree(root)) {
    final stage = await Directory.systemTemp.createTemp(
      'file_kit_tree_export_',
    );
    try {
      await for (final child in DocumentTree(
        root,
      ).walk(relativePath, recursive: true)) {
        final subpath = relativePath.isEmpty
            ? child.relativePath
            : child.relativePath.substring(relativePath.length + 1);
        final dest = checkedProjectTarget(stage.path, safeZipPath(subpath));
        if (child.resource case final XFile file) {
          await File(dest).parent.create(recursive: true);
          await file.saveTo(dest);
        } else {
          await Directory(dest).create(recursive: true);
        }
      }
      return await exportDirectory(stage.path, '', name);
    } finally {
      await stage.delete(recursive: true);
    }
  }
  return Isolate.run(() async {
    final canonical = checkedProjectTarget(root, '');
    final directory = Directory(checkedProjectTarget(canonical, relativePath));
    final staging = await Directory.systemTemp.createTemp(
      'file_kit_export_',
    );
    final archive = File(p.join(staging.path, 'export.zip'));
    final encoder = ZipFileEncoder();
    try {
      encoder.create(archive.path);
      final prefix = name == null
          ? null
          : safeZipPath(name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_'));
      if (prefix != null) encoder.addArchiveFile(ArchiveFile.directory(prefix));
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (_private(entity.path, canonical) || entity is Link) continue;
        final path = checkedProjectTarget(
          canonical,
          _relative(entity.path, canonical),
        );
        final relativeName = safeZipPath(_relative(path, directory.path));
        final entryName = prefix == null
            ? relativeName
            : '$prefix/$relativeName';
        if (entity is File) {
          await encoder.addFile(File(path), entryName);
        } else if (entity is Directory) {
          encoder.addArchiveFile(ArchiveFile.directory(entryName));
        }
        // Symlinks are never followed or included.
      }
      await encoder.close();
      return archive;
    } catch (_) {
      try {
        await encoder.close();
      } catch (_) {}
      await staging.delete(recursive: true);
      rethrow;
    }
  });
}

Future<List<String>> workspaceImportNames(List<XFile> files) async {
  final names = [
    for (final file in files) safeZipPath(await file.name() ?? ''),
  ];
  if (names.any((name) => name.contains('/')) ||
      names.map((e) => e.toLowerCase()).toSet().length != names.length) {
    throw const FormatException('Duplicate or invalid file names');
  }
  return names;
}

/// Transactional multi-file import. Never replaces a directory or follows a link.
Future<int> importFilesIntoWorkspace({
  required String root,
  required String target,
  required List<XFile> files,
  required Set<String> confirmedConflicts,
}) async {
  final names = await workspaceImportNames(files);
  final paths = {for (final name in names) name: name};
  final conflicts = await resourceImportConflicts(
    projectPath: root,
    targetRelativePath: target,
    paths: paths,
  );
  if (conflicts.any((name) => !confirmedConflicts.contains(name))) {
    throw StateError('Confirm overwrite again');
  }
  if (isDocumentTree(root)) {
    final stage = await Directory.systemTemp.createTemp(
      'file_kit_tree_import_',
    );
    try {
      for (var i = 0; i < files.length; i++) {
        await files[i].saveTo(checkedProjectTarget(stage.path, names[i]));
      }
      return await DocumentTree(
        root,
      ).install(target, stage, confirmedConflicts);
    } finally {
      await stage.delete(recursive: true);
    }
  }
  final staging = await Directory(
    checkedProjectTarget(root, ''),
  ).createTemp(importStagingPrefix);
  final backups = <String, String>{};
  final installed = <String>[];
  var recovery = false;
  try {
    final staged = await Directory(p.join(staging.path, 'new')).create();
    final backup = await Directory(p.join(staging.path, 'backup')).create();
    for (var i = 0; i < files.length; i++) {
      await files[i].saveTo(p.join(staged.path, names[i]));
    }
    for (final name in names) {
      final conflictsNow = await resourceImportConflicts(
        projectPath: root,
        targetRelativePath: target,
        paths: {name: name},
      );
      if (conflictsNow.any((value) => !confirmedConflicts.contains(value))) {
        throw StateError('Destination changed');
      }
      final destination = checkedProjectTarget(
        root,
        p.posix.join(target, name),
      );
      if (File(destination).existsSync()) {
        if (!confirmedConflicts.contains(name)) {
          throw StateError('Destination changed');
        }
        final old = p.join(backup.path, name);
        await File(destination).rename(old);
        backups[destination] = old;
      }
      await File(p.join(staged.path, name)).rename(destination);
      installed.add(destination);
    }
    return installed.length;
  } catch (error) {
    try {
      for (final path in installed.reversed) {
        await File(path).delete();
      }
      for (final entry in backups.entries) {
        await File(entry.value).rename(entry.key);
      }
    } catch (_) {
      recovery = true;
      throw FileSystemException(
        'Import failed; recovery files retained: $error',
        staging.path,
      );
    }
    rethrow;
  } finally {
    if (!recovery) await staging.delete(recursive: true);
  }
}

class WorkspaceDirectoryEntry {
  const WorkspaceDirectoryEntry({
    required this.name,
    required this.relativePath,
    required Directory directory,
  }) : _directory = directory,
       _document = null;
  const WorkspaceDirectoryEntry.document(
    this.name,
    this.relativePath,
    XDirectory directory,
  ) : _document = directory,
      _directory = null;
  factory WorkspaceDirectoryEntry.root(Directory directory) =>
      WorkspaceDirectoryEntry(
        name: 'res://',
        relativePath: '',
        directory: directory,
      );
  final String name;
  final String relativePath;
  final Directory? _directory;
  final XDirectory? _document;
  Directory get directory =>
      _directory ??
      (throw UnsupportedError('Use resource for a document directory'));

  /// The directory handle for both a local path and an Android document tree.
  XDirectory get resource =>
      _document ?? XDirectory.fileSystem(path: directory.path);
  bool get isRoot => relativePath.isEmpty;
  String get resourcePath => 'res://$relativePath';
}

class WorkspaceFileEntry {
  const WorkspaceFileEntry({
    required this.name,
    required this.relativePath,
    required File file,
  }) : _file = file,
       _document = null;
  const WorkspaceFileEntry.document(
    this.name,
    this.relativePath,
    XFile resource,
  ) : _document = resource,
      _file = null;
  final String name;
  final String relativePath;
  final File? _file;
  final XFile? _document;
  File get file =>
      _file ?? (throw UnsupportedError('Use resource for a document file'));

  /// The readable file in the workspace, including documents with opaque URIs.
  XFile get resource => _document ?? XFile.fileSystem(path: file.path);
  String get resourcePath => 'res://$relativePath';
}
