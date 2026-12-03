import 'dart:io';

// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'workspace.dart';
import 'channel.dart';
import 'picker.dart';
import 'types.dart';
import 'workspace_tree.dart';
import 'widgets.dart';
import 'archive_dialog.dart';
import 'archive_import.dart';

part 'strings.dart';
part 'actions.dart';
part 'operations.dart';
part 'directory_picker.dart';
part 'file_picker.dart';
part 'helpers.dart';

/// A workspace browser for navigating folders, creating directories and transferring files.
///
/// Present it with [showDialog]. The browser opens at the root of [project]
/// and uses [session] for workspace operations.
class FileManagerDialog extends StatefulWidget {
  /// Creates a browser for [project] using the supplied session and UI strings.
  const FileManagerDialog({
    super.key,
    required this.session,
    required this.project,
    required this.strings,
  });

  /// The session that runs file operations and notifies the host of changes.
  final FileManagerSession session;

  /// The workspace displayed when the dialog opens.
  final FileWorkspace project;

  /// Labels and message formatters for the workspace browser.
  final FileManagerStrings strings;

  /// Creates state for the current folder and its listing.
  @override
  State<FileManagerDialog> createState() => _FileManagerDialogState();
}

class _FileManagerDialogState extends State<FileManagerDialog> {
  String _currentRelativePath = '';
  bool _working = false;
  Future<List<WorkspaceChild>>? _listing;

  FileManagerStrings get strings => widget.strings;

  @override
  void initState() {
    super.initState();
    _refreshListing();
  }

  void _refreshListing() {
    _listing = () async {
      final items = await workspaceChildren(
        widget.project.path,
        _currentRelativePath,
      );
      items.sort((a, b) {
        final folder = a.resource is XDirectory;
        if (folder == (b.resource is XDirectory)) {
          return a.name.compareTo(b.name);
        }
        return folder ? -1 : 1;
      });
      return items;
    }();
  }

  void _browse(String relative) {
    setState(() {
      _currentRelativePath = relative == '.' ? '' : relative;
      _refreshListing();
    });
  }

  Future<void> _createFolder() async {
    final result = await askFolderName(
      context,
      cancelLabel: strings.cancel,
      confirmLabel: strings.ok,
    );
    if (result == null || !mounted) return;
    try {
      _setWorking(true);
      await widget.session.createDirectory(
        widget.project,
        parentRelativePath: _currentRelativePath,
        name: result,
      );
    } catch (error) {
      if (mounted) await _showOperationError(error);
    } finally {
      _setWorking(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = _working || widget.session.busy;
    return PopScope(
      canPop: !working,
      child: AlertDialog(
        title: Text(strings.fileManagement),
        content: SizedBox(
          width: _dialogContentWidth(context),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.project.name,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: working ? null : _chooseProjectFolder,
                borderRadius: BorderRadius.circular(4),
                child: InputDecorator(
                  decoration: InputDecoration(labelText: strings.projectFolder),
                  child: Row(
                    children: [
                      const Icon(Icons.folder_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.session.displayPath(_currentRelativePath),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  IconButton(
                    tooltip: fileManagerText(context, '上级目录', 'Parent folder'),
                    onPressed: working || _currentRelativePath.isEmpty
                        ? null
                        : () => _browse(p.posix.dirname(_currentRelativePath)),
                    icon: const Icon(Icons.arrow_upward),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: fileManagerText(context, '新建文件夹', 'New folder'),
                    onPressed: working ? null : _createFolder,
                    icon: const Icon(Icons.create_new_folder_outlined),
                  ),
                ],
              ),
              SizedBox(
                height: (MediaQuery.sizeOf(context).height * .28).clamp(
                  80,
                  280,
                ),
                child: FutureBuilder<List<WorkspaceChild>>(
                  future: _listing,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Text(
                          fileManagerText(
                            context,
                            '无法读取目录',
                            'Cannot read directory',
                          ),
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return ListView(
                      children: [
                        for (final item in snapshot.data!)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              item.resource is XDirectory
                                  ? Icons.folder_outlined
                                  : Icons.description_outlined,
                            ),
                            title: Text(
                              item.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: working
                                ? null
                                : () async {
                                    if (item.resource is XDirectory) {
                                      _browse(item.relativePath);
                                      return;
                                    }
                                    final path = widget.session.displayPath(
                                      item.relativePath,
                                    );
                                    try {
                                      final size =
                                          await (item.resource as XFile)
                                              .length();
                                      if (!mounted) return;
                                      await _showMessageDialog(
                                        title: item.name,
                                        message: size == null
                                            ? path
                                            : '$path\n$size bytes',
                                      );
                                    } catch (error) {
                                      if (mounted) {
                                        await _showOperationError(error);
                                      }
                                    }
                                  },
                          ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              _buildActionButtons(working),
              if (working) ...[
                const SizedBox(height: 16),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: working ? null : () => Navigator.of(context).pop(),
            child: Text(strings.close),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(bool working) {
    Widget actionButton({
      required IconData icon,
      required String label,
      required VoidCallback? onPressed,
      bool filled = false,
    }) {
      final child = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
      if (filled) {
        return FilledButton.icon(
          onPressed: onPressed,
          icon: Icon(icon),
          label: child,
        );
      }
      return OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: child,
      );
    }

    return Row(
      children: [
        Expanded(
          child: actionButton(
            onPressed: working ? null : _chooseImportAction,
            icon: Icons.upload_file,
            label: strings.importAction,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: actionButton(
            onPressed: working ? null : _chooseExportAction,
            icon: Icons.file_download_outlined,
            label: strings.exportAction,
            filled: true,
          ),
        ),
      ],
    );
  }

  Future<void> _chooseProjectFolder() async {
    final directory = await showDialog<WorkspaceDirectoryEntry>(
      context: context,
      builder: (context) => _ProjectDirectoryPickerDialog(
        repository: widget.session,
        project: widget.project,
        initialRelativePath: _currentRelativePath,
        strings: strings,
      ),
    );
    if (directory == null || !mounted) return;
    setState(() {
      _currentRelativePath = directory.relativePath;
      _refreshListing();
    });
  }

  void _setWorking(bool value) {
    if (!mounted) return;
    setState(() {
      _working = value;
      if (!value) _refreshListing();
    });
  }
}
