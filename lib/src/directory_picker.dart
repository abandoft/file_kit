part of 'dialog.dart';

class _ProjectDirectoryPickerDialog extends StatefulWidget {
  const _ProjectDirectoryPickerDialog({
    required this.repository,
    required this.project,
    required this.initialRelativePath,
    required this.strings,
  });

  final FileManagerSession repository;
  final FileWorkspace project;
  final String initialRelativePath;
  final FileManagerStrings strings;

  @override
  State<_ProjectDirectoryPickerDialog> createState() =>
      _ProjectDirectoryPickerDialogState();
}

class _ProjectDirectoryPickerDialogState
    extends State<_ProjectDirectoryPickerDialog> {
  WorkspaceDirectoryEntry? _currentDirectory;
  List<WorkspaceDirectoryEntry> _directories = const [];
  bool _loading = true;

  FileManagerStrings get strings => widget.strings;

  @override
  void initState() {
    super.initState();
    _loadDirectories(widget.initialRelativePath);
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentDirectory;
    return AlertDialog(
      title: Text(strings.selectProjectFolder),
      content: SizedBox(
        width: _dialogContentWidth(context),
        child: _loading
            ? const SizedBox(
                height: 96,
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InputDecorator(
                    decoration: InputDecoration(
                      labelText: strings.projectFolder,
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.folder_outlined),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.repository.displayPath(
                              current?.relativePath ?? '',
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 320),
                    child: _buildDirectoryBrowser(),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: current == null
              ? null
              : () => Navigator.of(context).pop(current),
          child: Text(strings.useThisFolder),
        ),
      ],
    );
  }

  Widget _buildDirectoryBrowser() {
    final current = _currentDirectory;
    final rows = <Widget>[
      if (current != null && !current.isRoot)
        ListTile(
          dense: true,
          leading: const Icon(Icons.arrow_upward),
          title: Text(strings.parentFolder),
          onTap: () => _loadDirectories(_parentRelativePath),
        ),
      for (final directory in _directories)
        ListTile(
          dense: true,
          leading: const Icon(Icons.folder_outlined),
          title: Text(directory.name, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            widget.repository.displayPath(directory.relativePath),
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () => _loadDirectories(directory.relativePath),
        ),
    ];
    if (rows.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(strings.noChildFolders),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      itemBuilder: (context, index) => rows[index],
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemCount: rows.length,
    );
  }

  String get _parentRelativePath {
    final currentRelativePath = _currentDirectory?.relativePath ?? '';
    if (currentRelativePath.isEmpty) return '';
    final parent = p.posix.dirname(currentRelativePath);
    return parent == '.' ? '' : parent;
  }

  Future<void> _loadDirectories(String relativePath) async {
    setState(() => _loading = true);
    try {
      final directories = await widget.repository.listProjectDirectories(
        widget.project,
        parentRelativePath: relativePath,
        recursive: false,
      );
      if (!mounted) return;
      setState(() {
        _currentDirectory = directories.first;
        _directories = directories.skip(1).toList(growable: false);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loading = false);
      await _showMessageDialog(
        title: strings.cannotManageProjectFiles,
        message: error.toString(),
      );
    }
  }

  Future<void> _showMessageDialog({String? title, required String message}) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: title == null ? null : Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(child: Text(message)),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.ok),
          ),
        ],
      ),
    );
  }
}
