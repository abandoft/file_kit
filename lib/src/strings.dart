part of 'dialog.dart';

/// Labels, prompts and result messages for [FileManagerDialog].
///
/// Use [FileManagerStrings.localized] for the built-in translations, or use
/// the unnamed constructor to supply the host application's wording.
class FileManagerStrings {
  /// Uses Chinese when the locale of [context] has language code `zh`, otherwise English.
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

  /// Supplies the browser labels and functions that format counts and paths.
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

  /// Title of the workspace browser and its operation summaries.
  final String fileManagement;

  /// Label above the current destination folder.
  final String projectFolder;

  /// Button label for closing the workspace browser.
  final String close;

  /// Button label for acknowledging a message or confirming a folder name.
  final String ok;

  /// Button label for dismissing a pending selection or confirmation.
  final String cancel;

  /// Action that opens the import menu.
  final String importAction;

  /// Action that opens the export menu.
  final String exportAction;

  /// Menu label for transferring individual files.
  final String file;

  /// Menu label for importing from a ZIP archive.
  final String archive;

  /// Menu label for exporting a folder.
  final String directory;

  /// Title of the menu for choosing an import source.
  final String chooseImportType;

  /// Title of the menu for choosing what to export.
  final String chooseExportType;

  /// Title of the workspace folder chooser.
  final String selectProjectFolder;

  /// Button label for accepting the displayed destination folder.
  final String useThisFolder;

  /// Navigation label for moving up one directory.
  final String parentFolder;

  /// Empty-state message for a directory with no subfolders.
  final String noChildFolders;

  /// Confirmation label requested from the system picker when importing files.
  final String importFiles;

  /// Confirmation label requested from the save picker for one file.
  final String exportFile;

  /// Confirmation label requested when choosing a ZIP to import.
  final String importArchiveAndExtract;

  /// Confirmation label requested when saving an exported folder as a ZIP.
  final String exportDirectory;

  /// Title of the chooser for a workspace file to export.
  final String selectProjectFile;

  /// Message shown when the selected folder has no files to export.
  final String noFilesToExport;

  /// Heading for an error raised while accessing or modifying workspace files.
  final String cannotManageProjectFiles;

  /// Title for confirming a directory import that merges existing content.
  final String importDirectoryMergeTitle;

  /// Formats a merge confirmation with the destination, file count and overwrite count.
  final String Function(String target, int fileCount, int conflictCount)
  importDirectoryMergeMessage;

  /// Button label for importing and overwriting the approved conflicts.
  final String mergeAndOverwrite;

  /// Title of the overwrite prompt for an individual-file import.
  final String importFilesMergeTitle;

  /// Formats the overwrite prompt using the number of conflicting files.
  final String Function(int conflictCount) importFilesMergeMessage;

  /// Formats a completion message with the number of files imported.
  final String Function(int count) importFilesCompleted;

  /// Completion label for an archive import.
  final String importArchiveCompleted;

  /// Formats a single-file export result using its save destination.
  final String Function(String path) exportFileCompleted;

  /// Formats a folder export result using the saved ZIP destination.
  final String Function(String path) exportDirectoryCompleted;
}
