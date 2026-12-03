part of 'dialog.dart';

enum _ProjectFileAction {
  importFiles,
  importArchive,
  exportFile,
  exportDirectory,
}

class _ProjectFileActionOption {
  const _ProjectFileActionOption({
    required this.action,
    required this.icon,
    required this.label,
  });

  final _ProjectFileAction action;
  final IconData icon;
  final String label;
}

extension _ProjectFileManagerActions on _FileManagerDialogState {
  Future<void> _chooseImportAction() async {
    final action = await _showActionChooser(
      title: strings.chooseImportType,
      options: [
        _ProjectFileActionOption(
          action: _ProjectFileAction.importFiles,
          icon: Icons.insert_drive_file_outlined,
          label: strings.file,
        ),
        _ProjectFileActionOption(
          action: _ProjectFileAction.importArchive,
          icon: Icons.folder_zip,
          label: strings.archive,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _ProjectFileAction.importFiles:
        await _importFiles();
      case _ProjectFileAction.importArchive:
        await _importArchive();
      case _ProjectFileAction.exportFile:
      case _ProjectFileAction.exportDirectory:
        break;
    }
  }

  Future<void> _chooseExportAction() async {
    final action = await _showActionChooser(
      title: strings.chooseExportType,
      options: [
        _ProjectFileActionOption(
          action: _ProjectFileAction.exportFile,
          icon: Icons.insert_drive_file_outlined,
          label: strings.file,
        ),
        _ProjectFileActionOption(
          action: _ProjectFileAction.exportDirectory,
          icon: Icons.folder_outlined,
          label: strings.directory,
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _ProjectFileAction.exportFile:
        await _exportFile();
      case _ProjectFileAction.exportDirectory:
        await _exportDirectory();
      case _ProjectFileAction.importFiles:
      case _ProjectFileAction.importArchive:
        break;
    }
  }

  Future<_ProjectFileAction?> _showActionChooser({
    required String title,
    required List<_ProjectFileActionOption> options,
  }) {
    return showDialog<_ProjectFileAction>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: _dialogContentWidth(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in options)
                ListTile(
                  leading: Icon(option.icon),
                  title: Text(option.label),
                  onTap: () => Navigator.of(context).pop(option.action),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.cancel),
          ),
        ],
      ),
    );
  }
}
