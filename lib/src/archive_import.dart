import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'workspace_paths.dart';
import 'workspace_tree.dart';

/// Maximum input ZIP size, in bytes, accepted for inspection or import.
const maxResourceZipBytes = 3600 * 1024 * 1024;

/// Maximum uncompressed size of a single ZIP entry, in bytes.
const maxResourceEntryBytes = 3600 * 1024 * 1024;

/// Maximum combined uncompressed size, in bytes, across all entries in a ZIP.
const maxResourceExtractedBytes = 5000 * 1024 * 1024;

/// Maximum number of central-directory entries, including directory entries.
const maxResourceArchiveEntries = 50000;

/// Returns [raw] as a portable, slash-separated relative archive path.
///
/// Converts backslashes and removes a trailing directory separator. Throws
/// [FormatException] for an empty path, traversal, absolute paths or names
/// that would be unsafe or ambiguous on a supported filesystem.
String safeZipPath(String raw) {
  final value = raw.replaceAll('\\', '/').replaceFirst(RegExp(r'/$'), '');
  if (value.isEmpty || value.startsWith('/') || value.length > 1024) {
    throw const FormatException('Invalid ZIP path');
  }
  for (final part in value.split('/')) {
    if (part.isEmpty ||
        part == '.' ||
        part == '..' ||
        part.endsWith('.') ||
        part.endsWith(' ') ||
        RegExp(r'[\x00-\x1f<>:"|?*]').hasMatch(part) ||
        RegExp(
          r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
          caseSensitive: false,
        ).hasMatch(part)) {
      throw FormatException('Unsafe ZIP path: $raw');
    }
  }
  return value;
}

/// Metadata for one ZIP entry from [inspectResourceArchive].
class ZipItem {
  /// Describes an entry at [path] with its kind and uncompressed byte count.
  const ZipItem(this.path, this.directory, this.bytes);

  /// The normalized path from the archive root, using forward slashes.
  final String path;

  /// Whether the entry explicitly represents a directory.
  final bool directory;

  /// The uncompressed size recorded in the ZIP directory, in bytes.
  final int bytes;
}

List<ZipItem> _validatedDirectory(ZipDirectory directory, int archiveSize) {
  if (directory.fileHeaders.isEmpty ||
      directory.fileHeaders.length > maxResourceArchiveEntries ||
      directory.fileHeaders.length != directory.totalCentralDirectoryEntries) {
    throw const FormatException('Empty, damaged or oversized ZIP directory');
  }
  final paths = <String, bool>{};
  final result = <ZipItem>[];
  var total = 0;
  for (final header in directory.fileHeaders) {
    final name = safeZipPath(header.filename);
    final type = (header.externalFileAttributes >> 16) & 0xf000;
    if ((header.generalPurposeBitFlag & 1) != 0 ||
        (type != 0 && type != 0x8000 && type != 0x4000) ||
        header.file == null ||
        header.file!.filename != header.filename) {
      throw const FormatException('Encrypted, linked or unsupported ZIP entry');
    }
    final folder =
        header.filename.endsWith('/') || header.filename.endsWith('\\');
    final size = header.uncompressedSize;
    total += size;
    if (size < 0 ||
        size > maxResourceEntryBytes ||
        total > maxResourceExtractedBytes ||
        header.compressedSize > archiveSize ||
        (size > 16 * 1024 * 1024 && size > header.compressedSize * 1000)) {
      throw const FormatException('ZIP exceeds extraction safety limits');
    }
    final key = name.toLowerCase();
    if (paths.containsKey(key)) {
      throw FormatException('Duplicate ZIP path: $name');
    }
    paths[key] = folder;
    result.add(ZipItem(name, folder, size));
  }
  // File/directory ambiguity and case-fold aliases must not depend on the host OS.
  final casing = <String, String>{};
  for (final item in result) {
    final parts = item.path.split('/');
    for (var i = 1; i <= parts.length; i++) {
      final name = parts.take(i).join('/');
      final key = name.toLowerCase();
      if (i < parts.length && paths[key] == false) {
        throw const FormatException('ZIP file is used as a directory');
      }
      if (casing[key] != null && casing[key] != name) {
        throw const FormatException('ZIP contains ambiguous path casing');
      }
      casing[key] = name;
    }
  }
  return result;
}

/// Reads the ZIP directory from [file] and returns its entries in archive order.
///
/// By default this checks names, entry types and declared sizes. With
/// [verifyContents], it also streams every entry and checks its size and CRC.
/// Invalid, encrypted, ambiguous or oversized archives throw [FormatException].
/// Inspection runs in a separate isolate and creates no extracted files.
Future<List<ZipItem>> inspectResourceArchive(
  File file, {
  bool verifyContents = false,
}) => Isolate.run(() {
  if (file.lengthSync() > maxResourceZipBytes) {
    throw const FormatException('ZIP is too large');
  }
  final input = InputFileStream(file.path);
  try {
    final directory = ZipDirectory()..read(input);
    final items = _validatedDirectory(directory, file.lengthSync());
    if (verifyContents) {
      for (final header in directory.fileHeaders) {
        final output = _CheckedOutput.checksum(header.uncompressedSize);
        _verifyEntry(header, output);
      }
    }
    return items;
  } finally {
    input.closeSync();
  }
});

/// Maps selected file paths in the ZIP to paths relative to the import destination.
///
/// [prefix] is the folder being browsed, or empty for the archive root.
/// [selected] contains the full paths of its selected immediate children.
/// Selecting a directory includes its files recursively. For example, choosing
/// `starter/docs` under `starter` maps `starter/docs/a.md` to `docs/a.md`.
/// It is valid for a selection containing only empty directories to map no files.
/// Throws [FormatException] for an empty selection, a selection outside the
/// current folder, or a selection that matches no entries.
Map<String, String> selectedArchivePaths(
  List<ZipItem> items,
  String prefix,
  Set<String> selected,
) {
  if (prefix.isNotEmpty) safeZipPath(prefix);
  if (selected.isEmpty) {
    throw const FormatException('Select at least one entry');
  }
  for (final name in selected) {
    safeZipPath(name);
    if (p.posix.dirname(name) != (prefix.isEmpty ? '.' : prefix)) {
      throw const FormatException('Select entries from the current ZIP folder');
    }
  }
  final result = <String, String>{};
  for (final item in items.where((item) => !item.directory)) {
    if (selected.any(
      (name) => item.path == name || item.path.startsWith('$name/'),
    )) {
      final relative = prefix.isEmpty
          ? item.path
          : item.path.substring(prefix.length + 1);
      result[item.path] = safeZipPath(relative);
    }
  }
  if (result.isEmpty &&
      selectedArchiveDirectories(items, prefix, selected).isEmpty) {
    throw const FormatException('Selected entries do not exist');
  }
  return result;
}

/// Collects explicitly stored directories under [selected], relative to [prefix].
///
/// Use the same selection as [selectedArchivePaths] to retain empty folders.
/// Parent directories implied only by file paths have no separate [ZipItem].
Set<String> selectedArchiveDirectories(
  List<ZipItem> items,
  String prefix,
  Set<String> selected,
) => {
  for (final item in items)
    if (item.directory &&
        selected.any(
          (name) => item.path == name || item.path.startsWith('$name/'),
        ))
      safeZipPath(
        prefix.isEmpty ? item.path : item.path.substring(prefix.length + 1),
      ),
};

/// Resolves a local [relativePath] beneath an existing directory [rootPath].
///
/// Returns the canonical root for an empty path. Descendants may be new.
/// Unsafe path syntax throws [FormatException]. An unavailable or linked root,
/// a symlink in the target path, or a reserved recovery directory throws
/// [FileSystemException].
String checkedProjectTarget(String rootPath, String relativePath) {
  final root = Directory(rootPath).absolute;
  if (!root.existsSync() ||
      FileSystemEntity.typeSync(root.path, followLinks: false) ==
          FileSystemEntityType.link) {
    throw const FileSystemException(
      'Project directory is unavailable or linked',
    );
  }
  final canonical = root.resolveSymbolicLinksSync();
  if (relativePath.isEmpty) return canonical;
  final clean = safeZipPath(relativePath);
  var target = canonical;
  for (final part in clean.split('/')) {
    if (isImportStagingName(part)) {
      throw const FileSystemException(
        'This directory is reserved for import recovery',
      );
    }
    target = p.join(target, part);
    if (FileSystemEntity.typeSync(target, followLinks: false) ==
        FileSystemEntityType.link) {
      throw const FileSystemException(
        'Import paths cannot contain symbolic links',
      );
    }
  }
  if (!p.isWithin(canonical, target)) {
    throw const FileSystemException('Path leaves project');
  }
  return target;
}

/// Lists destination files an import would overwrite, relative to [targetRelativePath].
///
/// [projectPath] is a local root or Android document tree URI. Supply the
/// source-to-destination [paths] returned by [selectedArchivePaths]. Only the
/// destination values are checked. Show the result to the user before passing
/// approved names to [importResourceArchive].
Future<List<String>> resourceImportConflicts({
  required String projectPath,
  required String targetRelativePath,
  required Map<String, String> paths,
}) => isDocumentTree(projectPath)
    ? DocumentTree(projectPath).conflicts(targetRelativePath, paths.values)
    : Isolate.run(
        () => _importConflicts(projectPath, targetRelativePath, paths),
      );

List<String> _importConflicts(
  String root,
  String target,
  Map<String, String> paths,
) {
  final conflicts = <String>[];
  final directory = checkedProjectTarget(root, target);
  if (!Directory(directory).existsSync()) {
    throw const FileSystemException('Destination does not exist');
  }
  for (final relative in paths.values) {
    final full = checkedProjectTarget(root, p.posix.join(target, relative));
    var parent = p.dirname(full);
    while (p.isWithin(directory, parent)) {
      final type = FileSystemEntity.typeSync(parent, followLinks: false);
      if (type != FileSystemEntityType.directory &&
          type != FileSystemEntityType.notFound) {
        throw FileSystemException('A file blocks an import directory', parent);
      }
      parent = p.dirname(parent);
    }
    final type = FileSystemEntity.typeSync(full, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      throw FileSystemException(
        'Import would replace a directory with a file',
        full,
      );
    }
    if (type == FileSystemEntityType.file) conflicts.add(relative);
  }
  return conflicts;
}

/// Imports selected ZIP entries and returns the number of files written.
///
/// [archive] is a local ZIP. [prefix] and [selected] follow
/// [selectedArchivePaths]. [projectPath] accepts a local root or an Android
/// document tree. [targetRelativePath] is the destination folder within it.
/// Empty selected directories are created but contribute zero to the count.
///
/// Pass only the target-relative filenames approved by the user in
/// [confirmedConflicts]. Entries are staged and checked before installation.
/// An unapproved overwrite fails. On local filesystems an installation failure
/// triggers rollback. If rollback fails, the exception identifies the retained
/// recovery directory.
///
/// This example imports `assets/icons` into `media/icons` and refuses overwrites.
///
/// ```dart
/// Future<int> importIcons(File zip, String root) => importResourceArchive(
///   archive: zip,
///   projectPath: root,
///   targetRelativePath: 'media',
///   prefix: 'assets',
///   selected: {'assets/icons'},
///   confirmedConflicts: {},
/// );
/// ```
Future<int> importResourceArchive({
  required File archive,
  required String projectPath,
  required String targetRelativePath,
  required String prefix,
  required Set<String> selected,
  required Set<String> confirmedConflicts,
}) async {
  if (isDocumentTree(projectPath)) {
    final stage = await Directory.systemTemp.createTemp(
      'file_kit_tree_zip_',
    );
    try {
      await Isolate.run(
        () => _importResourceArchive(
          archive,
          stage.path,
          '',
          prefix,
          selected,
          {},
        ),
      );
      return await DocumentTree(
        projectPath,
      ).install(targetRelativePath, stage, confirmedConflicts);
    } finally {
      await stage.delete(recursive: true);
    }
  }
  return Isolate.run(
    () => _importResourceArchive(
      archive,
      projectPath,
      targetRelativePath,
      prefix,
      selected,
      confirmedConflicts,
    ),
  );
}

int _importResourceArchive(
  File archive,
  String root,
  String target,
  String prefix,
  Set<String> selected,
  Set<String> confirmedConflicts,
) {
  if (archive.lengthSync() > maxResourceZipBytes) {
    throw const FormatException('ZIP is too large');
  }
  final input = InputFileStream(archive.path);
  Directory? staging;
  final installed = <String>[];
  final backups = <String, String>{};
  final createdDirectories = <String>[];
  var keepRecovery = false;
  try {
    final directory = ZipDirectory()..read(input);
    final items = _validatedDirectory(directory, archive.lengthSync());
    final paths = selectedArchivePaths(items, prefix, selected);
    final directories = selectedArchiveDirectories(
      items,
      prefix,
      selected,
    ).toList()..sort((a, b) => a.length.compareTo(b.length));
    final conflicts = _importConflicts(root, target, paths);
    if (conflicts.any((name) => !confirmedConflicts.contains(name))) {
      throw const FileSystemException(
        'Destination changed; confirm overwrite again',
      );
    }
    staging = Directory(
      checkedProjectTarget(root, ''),
    ).createTempSync(importStagingPrefix);
    final stageRoot = Directory(p.join(staging.path, 'new'))..createSync();
    final backupRoot = Directory(p.join(staging.path, 'backup'))..createSync();
    for (final header in directory.fileHeaders) {
      final relative = paths[safeZipPath(header.filename)];
      if (relative == null) continue;
      final outputFile = File(p.join(stageRoot.path, relative));
      if (FileSystemEntity.typeSync(outputFile.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        throw const FormatException('ZIP paths collide on this filesystem');
      }
      outputFile.parent.createSync(recursive: true);
      final output = _CheckedOutput(outputFile.path, header.uncompressedSize);
      try {
        _verifyEntry(header, output);
      } finally {
        output.closeSync();
      }
    }
    // Revalidate after extraction and immediately before every target write.
    if (_importConflicts(
      root,
      target,
      paths,
    ).any((name) => !confirmedConflicts.contains(name))) {
      throw const FileSystemException(
        'Destination changed; confirm overwrite again',
      );
    }
    // Preserve explicitly selected empty folders too. A file never becomes a directory.
    for (final relative in directories) {
      final destination = checkedProjectTarget(
        root,
        p.posix.join(target, relative),
      );
      final missing = <String>[];
      var current = Directory(destination);
      while (!current.existsSync()) {
        if (FileSystemEntity.typeSync(current.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const FileSystemException('A file blocks an import directory');
        }
        missing.add(current.path);
        current = current.parent;
      }
      for (final dir in missing.reversed) {
        Directory(dir).createSync();
        createdDirectories.add(dir);
      }
    }
    for (final relative in paths.values) {
      final destination = checkedProjectTarget(
        root,
        p.posix.join(target, relative),
      );
      final missing = <String>[];
      var parent = Directory(p.dirname(destination));
      while (!parent.existsSync()) {
        missing.add(parent.path);
        parent = parent.parent;
      }
      for (final dir in missing.reversed) {
        Directory(dir).createSync();
        createdDirectories.add(dir);
      }
      if (File(destination).existsSync()) {
        if (!confirmedConflicts.contains(relative)) {
          throw const FileSystemException('New conflict during import');
        }
        final backup = p.join(backupRoot.path, relative);
        Directory(p.dirname(backup)).createSync(recursive: true);
        File(destination).renameSync(backup);
        backups[destination] = backup;
      }
      File(p.join(stageRoot.path, relative)).renameSync(destination);
      installed.add(destination);
    }
    return installed.length;
  } catch (error) {
    try {
      for (final path in installed.reversed) {
        File(path).deleteSync();
      }
      for (final entry in backups.entries) {
        File(entry.value).renameSync(entry.key);
      }
      for (final path in createdDirectories.reversed) {
        Directory(path).deleteSync();
      }
    } catch (_) {
      keepRecovery = true;
      throw FileSystemException(
        'Import failed; recovery files retained. Original error: $error',
        staging?.path,
      );
    }
    rethrow;
  } finally {
    input.closeSync();
    if (!keepRecovery && staging != null && staging.existsSync()) {
      staging.deleteSync(recursive: true);
    }
  }
}

void _verifyEntry(ZipFileHeader header, _CheckedOutput output) {
  final file = header.file!;
  if (file.compressionMethod == CompressionType.deflate) {
    // archive's native decodeStream accumulates chunks before calling its
    // output. Use a direct sink so limits/CRC apply while zlib emits bytes.
    final input = file.getStream(decompress: false);
    final position = input.position;
    final decoder = ZLibCodec(
      raw: true,
    ).decoder.startChunkedConversion(_CheckedSink(output));
    var closed = false;
    try {
      while (!input.isEOS) {
        decoder.add(
          input
              .readBytes(input.length > 16384 ? 16384 : input.length)
              .toUint8List(),
        );
      }
      decoder.close();
      closed = true;
    } finally {
      if (!closed) {
        try {
          decoder.close();
        } catch (_) {
          // Preserve the original corruption/size error during cleanup.
        }
      }
      input.setPosition(position);
    }
  } else {
    file.decompress(output);
  }
  if (output.length != header.uncompressedSize || output.crc != header.crc32) {
    throw FormatException('Damaged ZIP entry: ${header.filename}');
  }
}

class _CheckedSink implements Sink<List<int>> {
  _CheckedSink(this.output);
  final _CheckedOutput output;
  @override
  void add(List<int> bytes) => output.writeBytes(bytes);
  @override
  void close() => output.flush();
}

class _CheckedOutput extends OutputStream {
  _CheckedOutput(String path, this.limit)
    : delegate = OutputFileStream(path),
      super(byteOrder: ByteOrder.littleEndian);
  _CheckedOutput.checksum(this.limit)
    : delegate = null,
      super(byteOrder: ByteOrder.littleEndian);
  final OutputFileStream? delegate;
  final int limit;
  int _length = 0;
  int crc = 0;
  @override
  int get length => _length;
  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (this.length + count > limit) {
      throw const FormatException('ZIP entry exceeds declared size');
    }
    final chunk = count == bytes.length ? bytes : bytes.sublist(0, count);
    crc = getCrc32(chunk, crc);
    delegate?.writeBytes(chunk);
    _length += count;
  }

  @override
  void writeByte(int value) => writeBytes([value]);
  @override
  void writeStream(InputStream stream) {
    while (!stream.isEOS) {
      writeBytes(
        stream
            .readBytes(stream.length > 65536 ? 65536 : stream.length)
            .toUint8List(),
      );
    }
  }

  @override
  void clear() => throw UnsupportedError('Cannot clear verified output');
  @override
  void flush() => delegate?.flush();
  @override
  void closeSync() => delegate?.closeSync();
  @override
  Uint8List subset(int start, [int? end]) =>
      delegate?.subset(start, end) ??
      (throw UnsupportedError('Checksum output does not retain bytes'));
}
