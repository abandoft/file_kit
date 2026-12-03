part of 'dialog.dart';

class _ProjectFilePickerDialog extends StatelessWidget {
  const _ProjectFilePickerDialog({
    required this.files,
    required this.strings,
    required this.session,
  });

  final List<WorkspaceFileEntry> files;
  final FileManagerStrings strings;
  final FileManagerSession session;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(strings.selectProjectFile),
      content: SizedBox(
        width: _dialogContentWidth(context),
        height: 420,
        child: ListView.separated(
          shrinkWrap: true,
          itemBuilder: (context, index) {
            final file = files[index];
            return ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: Text(
                session.displayPath(file.relativePath),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () => Navigator.of(context).pop(file),
            );
          },
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemCount: files.length,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
      ],
    );
  }
}
