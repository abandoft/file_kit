part of 'dialog.dart';

double _dialogContentWidth(BuildContext context) {
  final availableWidth = MediaQuery.sizeOf(context).width - 48;
  return availableWidth.clamp(280.0, 560.0).toDouble();
}

String _projectDirectoryArchiveName(
  FileWorkspace project,
  String relativePath,
) {
  final directoryName = relativePath.isEmpty
      ? 'project'
      : p.posix.basename(relativePath);
  return _safeArchiveFileName('${project.name}_$directoryName.zip');
}

String _safeArchiveFileName(String name) {
  final sanitized = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();
  return sanitized.isEmpty ? 'project.zip' : sanitized;
}

Future<void> _deleteTemporaryArchive(File file) async {
  final directory = file.parent;
  try {
    final name = p.basename(directory.path);
    if ((name.startsWith('file_kit_snapshot_') ||
            name.startsWith('file_kit_export_')) &&
        await FileSystemEntity.identical(
          directory.parent.path,
          Directory.systemTemp.path,
        )) {
      await directory.delete(recursive: true);
    }
  } on FileSystemException {
    // Temporary cleanup should not hide the import/export result.
  }
}

Future<File> _snapshotDesktopArchive(XFile file) async {
  final directory = await Directory.systemTemp.createTemp(
    'file_kit_snapshot_',
  );
  final archive = File(p.join(directory.path, p.basename(file.path)));
  try {
    await file.saveTo(archive.path);
    return archive;
  } catch (_) {
    await _deleteTemporaryArchive(archive);
    rethrow;
  }
}
