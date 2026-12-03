part of 'dialog.dart';

class FileManagerStrings {
  factory FileManagerStrings.localized(BuildContext context) {
    String t(String zh, String en) => fileManagerText(context, zh, en);
    return FileManagerStrings(
      fileManagement: t('文件管理', 'Files'),
      projectFolder: t('目标目录', 'Destination'),
      close: t('关闭', 'Close'),
      ok: t('确定', 'OK'),
      cancel: t('取消', 'Cancel'),
      importAction: t('导入', 'Import'),
      exportAction: t('导出', 'Export'),
      file: t('文件', 'Files'),
      archive: t('ZIP 压缩包', 'ZIP archive'),
      directory: t('目录', 'Folder'),
      chooseImportType: t('导入', 'Import'),
      chooseExportType: t('导出', 'Export'),
      selectProjectFolder: t('选择目录', 'Choose folder'),
      useThisFolder: t('选择此目录', 'Use this folder'),
      parentFolder: t('上级目录', 'Parent folder'),
      noChildFolders: t('没有子目录', 'No subfolders'),
      importFiles: t('导入文件', 'Import files'),
      exportFile: t('导出文件', 'Export file'),
      importArchiveAndExtract: t('导入 ZIP', 'Import ZIP'),
      exportDirectory: t('导出目录', 'Export folder'),
      selectProjectFile: t('选择文件', 'Choose file'),
      noFilesToExport: t('没有可导出的文件', 'No files to export'),
      cannotManageProjectFiles: t('文件操作失败', 'File operation failed'),
      importDirectoryMergeTitle: t('确认导入', 'Confirm import'),
      importDirectoryMergeMessage: (target, files, conflicts) => t(
        '导入 $files 个文件到 $target，覆盖 $conflicts 个文件',
        'Import $files files into $target; overwrite $conflicts files',
      ),
      mergeAndOverwrite: t('覆盖并导入', 'Overwrite & import'),
      importFilesMergeTitle: t('覆盖同名文件？', 'Overwrite existing files?'),
      importFilesMergeMessage: (count) =>
          t('将覆盖 $count 个同名文件。', '$count existing files will be overwritten.'),
      importFilesCompleted: (count) =>
          t('已导入 $count 个文件', 'Imported $count files'),
      importArchiveCompleted: t('导入完成', 'Import complete'),
      exportFileCompleted: (path) => t('文件已导出：$path', 'File exported: $path'),
      exportDirectoryCompleted: (path) =>
          t('目录已导出：$path', 'Folder exported: $path'),
    );
  }
  const FileManagerStrings({
    required this.fileManagement,
    required this.projectFolder,
    required this.close,
    required this.ok,
    required this.cancel,
    required this.importAction,
    required this.exportAction,
    required this.file,
    required this.archive,
    required this.directory,
    required this.chooseImportType,
    required this.chooseExportType,
    required this.selectProjectFolder,
    required this.useThisFolder,
    required this.parentFolder,
    required this.noChildFolders,
    required this.importFiles,
    required this.exportFile,
    required this.importArchiveAndExtract,
    required this.exportDirectory,
    required this.selectProjectFile,
    required this.noFilesToExport,
    required this.cannotManageProjectFiles,
    required this.importDirectoryMergeTitle,
    required this.importDirectoryMergeMessage,
    required this.mergeAndOverwrite,
    required this.importFilesMergeTitle,
    required this.importFilesMergeMessage,
    required this.importFilesCompleted,
    required this.importArchiveCompleted,
    required this.exportFileCompleted,
    required this.exportDirectoryCompleted,
  });

  final String fileManagement;
  final String projectFolder;
  final String close;
  final String ok;
  final String cancel;
  final String importAction;
  final String exportAction;
  final String file;
  final String archive;
  final String directory;
  final String chooseImportType;
  final String chooseExportType;
  final String selectProjectFolder;
  final String useThisFolder;
  final String parentFolder;
  final String noChildFolders;
  final String importFiles;
  final String exportFile;
  final String importArchiveAndExtract;
  final String exportDirectory;
  final String selectProjectFile;
  final String noFilesToExport;
  final String cannotManageProjectFiles;
  final String importDirectoryMergeTitle;
  final String Function(String target, int fileCount, int conflictCount)
  importDirectoryMergeMessage;
  final String mergeAndOverwrite;
  final String importFilesMergeTitle;
  final String Function(int conflictCount) importFilesMergeMessage;
  final String Function(int count) importFilesCompleted;
  final String importArchiveCompleted;
  final String Function(String path) exportFileCompleted;
  final String Function(String path) exportDirectoryCompleted;
}
