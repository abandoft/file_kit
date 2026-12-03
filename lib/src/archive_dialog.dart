import 'dart:io';

// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'workspace.dart';
import 'widgets.dart';
import 'archive_import.dart';

/// Opens the ZIP import dialog and completes when it closes.
///
/// The user selects entries from a local [archive], chooses a destination in
/// [session] and confirms overwrites. [workspace] is matched by its ID, with
/// the first session root as fallback. [target] is relative to that workspace
/// and defaults to its root. The caller retains ownership of the archive file.
Future<void> showArchiveImport(
  BuildContext context, {
  required FileManagerSession session,
  required File archive,
  FileWorkspace? workspace,
  String target = '',
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => ArchiveImportDialog(
    session: session,
    archive: archive,
    initialWorkspace: workspace,
    initialTarget: target,
  ),
);

/// A native workspace dialog for selecting ZIP entries and confirming their import.
///
/// Use [showArchiveImport] to present the dialog with its standard route.
class ArchiveImportDialog extends StatefulWidget {
  /// Creates the dialog for [archive] with destinations drawn from [session].
  const ArchiveImportDialog({
    super.key,
    required this.session,
    required this.archive,
    this.initialWorkspace,
    this.initialTarget = '',
  });

  /// Supplies destination roots, runs the import and notifies the host on success.
  final FileManagerSession session;

  /// The local ZIP file. Keep it available until the dialog closes.
  final File archive;

  /// Preferred destination workspace, matched by [FileWorkspace.id].
  final FileWorkspace? initialWorkspace;

  /// Initial destination folder relative to the selected root. Empty selects the root.
  final String initialTarget;

  /// Creates state for the archive selection and destination browser.
  @override
  State<ArchiveImportDialog> createState() => _ArchiveImportDialogState();
}

class _ArchiveImportDialogState extends State<ArchiveImportDialog> {
  List<ZipItem> _items = [];
  String _prefix = '';
  String _target = '';
  FileWorkspace? _project;
  final _selected = <String>{};
  bool _busy = true;
  Object? _error;
  List<String> _folders = [];
  int _folderGeneration = 0;
  @override
  void initState() {
    super.initState();
    _project =
        widget.session.roots
            .where((root) => root.id == widget.initialWorkspace?.id)
            .firstOrNull ??
        widget.session.roots.firstOrNull;
    _target = widget.initialTarget;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final items = await inspectResourceArchive(widget.archive);
      if (!mounted) return;
      setState(() => _items = items);
      await _loadFolders();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadFolders() async {
    final generation = ++_folderGeneration;
    if (_project == null) return;
    try {
      final entries = await widget.session.listProjectDirectories(
        _project!,
        parentRelativePath: _target,
        recursive: false,
      );
      if (mounted && generation == _folderGeneration) {
        setState(
          () => _folders = entries
              .skip(1)
              .map((entry) => entry.relativePath)
              .toList(),
        );
      }
    } catch (error) {
      if (mounted && generation == _folderGeneration) {
        setState(() => _error = error);
      }
    }
  }

  List<ZipItem> get _children {
    final byPath = <String, ZipItem>{};
    for (final item in _items) {
      if (_prefix.isNotEmpty && !item.path.startsWith('$_prefix/')) continue;
      final relative = _prefix.isEmpty
          ? item.path
          : item.path.substring(_prefix.length + 1);
      if (relative.isEmpty) continue;
      final name = relative.split('/').first;
      final path = _prefix.isEmpty ? name : '$_prefix/$name';
      byPath[path] = ZipItem(
        path,
        relative.contains('/') || item.directory,
        item.bytes,
      );
    }
    return byPath.values.toList()..sort(
      (a, b) => a.directory == b.directory
          ? a.path.compareTo(b.path)
          : a.directory
          ? -1
          : 1,
    );
  }

  Future<void> _newFolder() async {
    if (_project == null) return;
    final result = await askFolderName(context);
    if (result == null || !mounted) return;
    try {
      setState(() => _busy = true);
      await widget.session.createDirectory(
        _project!,
        parentRelativePath: _target,
        name: result,
      );
      if (mounted) await _loadFolders();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_project == null || _selected.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final paths = selectedArchivePaths(_items, _prefix, _selected);
      final conflicts = await resourceImportConflicts(
        projectPath: _project!.path,
        targetRelativePath: _target,
        paths: paths,
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(fileManagerText(context, '确认导入', 'Confirm import')),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_project!.name} · ${widget.session.displayPath(_target)}',
                  ),
                  const SizedBox(height: 12),
                  Text(
                    fileManagerText(
                      context,
                      '${paths.length} 个文件，${conflicts.length} 个同名文件将被覆盖',
                      '${paths.length} files; ${conflicts.length} existing files will be overwritten',
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final path
                      in (conflicts.isEmpty ? paths.values : conflicts).take(
                        20,
                      ))
                    Text(path),
                  if ((conflicts.isEmpty ? paths.length : conflicts.length) >
                      20)
                    const Text('…'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(fileManagerText(context, '取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                conflicts.isEmpty
                    ? fileManagerText(context, '导入', 'Import')
                    : fileManagerText(context, '覆盖并导入', 'Overwrite & import'),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final count = await widget.session.runOperation(() async {
        final count = await importResourceArchive(
          archive: widget.archive,
          projectPath: _project!.path,
          targetRelativePath: _target,
          prefix: _prefix,
          selected: Set.of(_selected),
          confirmedConflicts: conflicts.toSet(),
        );
        await widget.session.changed(_project!);
        return count;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fileManagerText(context, '已导入 $count 个文件', 'Imported $count files'),
          ),
        ),
      );
      Navigator.pop(context);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _sourcePane() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        leading: IconButton(
          onPressed: _busy || _prefix.isEmpty
              ? null
              : () => setState(() {
                  _prefix = p.posix.dirname(_prefix);
                  if (_prefix == '.') _prefix = '';
                  _selected.clear();
                }),
          icon: const Icon(Icons.arrow_upward),
        ),
        title: Text(
          'ZIP / $_prefix',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: TextButton(
          onPressed: _busy
              ? null
              : () => setState(() {
                  if (_selected.length == _children.length) {
                    _selected.clear();
                  } else {
                    _selected.addAll(_children.map((item) => item.path));
                  }
                }),
          child: Text(fileManagerText(context, '全选', 'Select all')),
        ),
      ),
      const Divider(height: 1),
      Expanded(
        child: ListView(
          children: [
            for (final item in _children)
              ListTile(
                leading: Checkbox(
                  value: _selected.contains(item.path),
                  onChanged: _busy
                      ? null
                      : (selected) => setState(() {
                          if (selected == true) {
                            _selected.add(item.path);
                          } else {
                            _selected.remove(item.path);
                          }
                        }),
                ),
                title: Row(
                  children: [
                    Icon(
                      item.directory
                          ? Icons.folder_outlined
                          : Icons.description_outlined,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        p.posix.basename(item.path),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                trailing: item.directory
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: _busy
                    ? null
                    : () => setState(() {
                        if (item.directory) {
                          _prefix = item.path;
                          _selected.clear();
                        } else if (!_selected.add(item.path)) {
                          _selected.remove(item.path);
                        }
                      }),
              ),
          ],
        ),
      ),
    ],
  );
  Widget _targetPane() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_project == null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            fileManagerText(
              context,
              '没有可导入的工作区',
              'No workspace available for import.',
            ),
          ),
        )
      else ...[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: DropdownButton<FileWorkspace>(
            isExpanded: true,
            value: _project,
            items: widget.session.roots
                .map(
                  (project) => DropdownMenuItem(
                    value: project,
                    child: Text(project.name, overflow: TextOverflow.ellipsis),
                  ),
                )
                .toList(),
            onChanged: _busy
                ? null
                : (project) {
                    setState(() {
                      _project = project;
                      _target = '';
                      _folders = [];
                    });
                    _loadFolders();
                  },
          ),
        ),
        ListTile(
          leading: IconButton(
            onPressed: _busy || _target.isEmpty
                ? null
                : () {
                    setState(() {
                      _target = p.posix.dirname(_target);
                      if (_target == '.') _target = '';
                    });
                    _loadFolders();
                  },
            icon: const Icon(Icons.arrow_upward),
          ),
          title: Text(
            widget.session.displayPath(_target),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: IconButton(
            tooltip: fileManagerText(context, '新建文件夹', 'New folder'),
            onPressed: _busy ? null : _newFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            children: [
              for (final folder in _folders)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(p.posix.basename(folder)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _busy
                      ? null
                      : () {
                          setState(() => _target = folder);
                          _loadFolders();
                        },
                ),
            ],
          ),
        ),
      ],
    ],
  );

  // Keep the standalone plugin independent of the host app's UI package.
  // Match its compact, borderless tabs while retaining swipeable panes.
  Widget _paneTabs(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(99);
    final labelHeight = MediaQuery.textScalerOf(context).scale(14) * 1.4 + 16;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Material(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.all(4),
            labelPadding: const EdgeInsets.symmetric(horizontal: 18),
            dividerHeight: 0,
            dividerColor: Colors.transparent,
            indicatorSize: TabBarIndicatorSize.tab,
            indicator: BoxDecoration(
              color: colors.brightness == Brightness.dark
                  ? colors.surfaceContainerHighest
                  : colors.surface,
              borderRadius: radius,
            ),
            labelColor: colors.onSurface,
            unselectedLabelColor: colors.onSurfaceVariant,
            labelStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
            unselectedLabelStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            splashBorderRadius: radius,
            splashFactory: NoSplash.splashFactory,
            tabs: [
              for (final label in [
                'ZIP',
                fileManagerText(context, '目标目录', 'Destination'),
              ])
                Tab(
                  height: labelHeight < 40 ? 40 : labelHeight,
                  child: Text(label, maxLines: 1, softWrap: false),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Dialog(
      child: SizedBox(
        width: 1000,
        height: MediaQuery.sizeOf(context).height * .85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fileManagerText(context, '导入到项目', 'Import into project'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: SingleChildScrollView(
                  child: FileManagerFailure(error: _error!, retry: _load),
                ),
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => constraints.maxWidth >= 700
                    ? Row(
                        children: [
                          Expanded(child: _sourcePane()),
                          const VerticalDivider(width: 1),
                          Expanded(child: _targetPane()),
                        ],
                      )
                    : DefaultTabController(
                        length: 2,
                        animationDuration:
                            MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        child: Column(
                          children: [
                            _paneTabs(context),
                            Expanded(
                              child: TabBarView(
                                children: [_sourcePane(), _targetPane()],
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fileManagerText(
                        context,
                        '已选 ${_selected.length} 项',
                        '${_selected.length} selected',
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _busy || _selected.isEmpty || _project == null
                        ? null
                        : _import,
                    icon: const Icon(Icons.drive_file_move_outlined),
                    label: Text(fileManagerText(context, '导入', 'Import')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
