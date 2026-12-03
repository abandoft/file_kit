part of 'dialog.dart';

extension _ProjectFileManagerOperations on _FileManagerDialogState {
  Future<void> _importFiles() async {
    List<XFile> files = [];
    try {
      _setWorking(true);
      files = await openFiles(confirmButtonText: strings.importFiles);
      if (files.isEmpty || !mounted) return;
      final names = await workspaceImportNames(files);
      final conflicts = await resourceImportConflicts(
        projectPath: widget.project.path,
        targetRelativePath: _currentRelativePath,
        paths: {for (final name in names) name: name},
      );
      if (!mounted) return;
      if (conflicts.isNotEmpty && await _confirmFileImport(conflicts) != true) {
        return;
      }
      await widget.session.runOperation(() async {
        await importFilesIntoWorkspace(
          root: widget.project.path,
          target: _currentRelativePath,
          files: files,
          confirmedConflicts: conflicts.toSet(),
        );
        await widget.session.changed(widget.project);
      });
      if (!mounted) return;
      await _showMessageDialog(
        title: strings.fileManagement,
        message: strings.importFilesCompleted(files.length),
      );
    } catch (error) {
      if (!mounted) return;
      await _showOperationError(error);
    } finally {
      try {
        await Future.wait(files.map((file) => file.dispose()));
      } catch (_) {
        /* Cache cleanup must not mask the operation result. */
      }
      if (mounted) _setWorking(false);
    }
  }

  Future<void> _importArchive() async {
    XFile? selectedArchive;
    File? temporaryArchive;
    try {
      _setWorking(true);
      selectedArchive = await openFile(
        acceptedTypeGroups: [
          XTypeGroup(
            label: 'ZIP',
            extensions: const ['zip'],
            mimeTypes: const [
              'application/zip',
              'application/x-zip-compressed',
            ],
          ),
        ],
        confirmButtonText: strings.importArchiveAndExtract,
      );
      if (selectedArchive == null || !mounted) return;
      // Mobile pickers already return a private copy owned until release.
      // On desktop the user can change the original while choosing ZIP entries.
      var archiveFile = File(selectedArchive.path);
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
        temporaryArchive = await _snapshotDesktopArchive(selectedArchive);
        archiveFile = temporaryArchive;
      }
      if (!mounted) return;
      _setWorking(false);
      await showArchiveImport(
        context,
        session: widget.session,
        archive: archiveFile,
        workspace: widget.project,
        target: _currentRelativePath,
      );
    } catch (error) {
      if (!mounted) return;
      await _showOperationError(error);
    } finally {
      if (selectedArchive != null) {
        try {
          await selectedArchive.dispose();
        } catch (_) {}
      }
      if (temporaryArchive != null) {
        await _deleteTemporaryArchive(temporaryArchive);
      }
      if (mounted) _setWorking(false);
    }
  }

  Future<void> _exportDirectory() async {
    File? temporaryArchive;
    try {
      _setWorking(true);
      final archiveFile = await widget.session.runOperation(
        () => widget.session.createProjectDirectoryArchive(
          widget.project,
          relativePath: _currentRelativePath,
        ),
      );
      temporaryArchive = archiveFile;
      final savedPath = await _saveExternalFile(
        XFile.fileSystem(path: archiveFile.path),
        fileName: _projectDirectoryArchiveName(
          widget.project,
          _currentRelativePath,
        ),
        confirmButtonText: strings.exportDirectory,
      );
      if (savedPath == null || !mounted) return;
      await _showMessageDialog(
        title: strings.fileManagement,
        message: strings.exportDirectoryCompleted(savedPath),
      );
    } catch (error) {
      if (!mounted) return;
      await _showOperationError(error);
    } finally {
      if (temporaryArchive != null) {
        await _deleteTemporaryArchive(temporaryArchive);
      }
      if (mounted) _setWorking(false);
    }
  }

  Future<void> _exportFile() async {
    try {
      final files = await widget.session.listProjectFiles(
        widget.project,
        relativePath: _currentRelativePath,
      );
      if (!mounted) return;
      if (files.isEmpty) {
        await _showMessageDialog(
          title: strings.fileManagement,
          message: strings.noFilesToExport,
        );
        return;
      }
      final file = await showDialog<WorkspaceFileEntry>(
        context: context,
        builder: (context) => _ProjectFilePickerDialog(
          files: files,
          strings: strings,
          session: widget.session,
        ),
      );
      if (file == null || !mounted) return;
      _setWorking(true);
      final savedPath = await _saveExternalFile(
        file.resource,
        fileName: file.name,
        confirmButtonText: strings.exportFile,
      );
      if (savedPath == null || !mounted) return;
      await _showMessageDialog(
        title: strings.fileManagement,
        message: strings.exportFileCompleted(savedPath),
      );
    } catch (error) {
      if (!mounted) return;
      await _showOperationError(error);
    } finally {
      if (mounted) _setWorking(false);
    }
  }

  Future<bool?> _confirmFileImport(List<String> conflicts) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.importFilesMergeTitle),
        content: Text(strings.importFilesMergeMessage(conflicts.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(strings.mergeAndOverwrite),
          ),
        ],
      ),
    );
  }

  Future<void> _showOperationError(Object error) {
    return _showMessageDialog(
      title: strings.cannotManageProjectFiles,
      message: error.toString(),
    );
  }

  Future<void> _showMessageDialog({String? title, required String message}) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: title == null ? null : Text(title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(child: SelectableText(message)),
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

  Future<String?> _saveExternalFile(
    XFile file, {
    required String fileName,
    required String confirmButtonText,
  }) async {
    if (file is FileSystemXFile &&
        (Platform.isIOS ||
            Platform.isAndroid ||
            Platform.operatingSystem == 'ohos')) {
      // The workspace already has a local file. Let the document picker export
      // its contents directly, including to iOS providers that only accept copies.
      return fileKitInvoke<String>('saveFile', {
        'sourcePath': file.path,
        'fileName': checkedSuggestedName(fileName),
        'confirmButtonText': confirmButtonText,
      });
    }
    final location = await getSaveLocation(
      suggestedName: fileName,
      confirmButtonText: confirmButtonText,
    );
    if (location == null) return null;
    await file.saveTo(location.path);
    return location.path;
  }
}
