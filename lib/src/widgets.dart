// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

/// Chooses the Chinese or English browser label for the current locale.
String fileManagerText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

/// Prompts for a child folder name and returns the entered text, or null on dismissal.
Future<String?> askFolderName(
  BuildContext context, {
  String? cancelLabel,
  String? confirmLabel,
}) {
  var name = '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(fileManagerText(context, '新建文件夹', 'New folder')),
      content: TextField(
        autofocus: true,
        onChanged: (value) => name = value,
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(cancelLabel ?? fileManagerText(context, '取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, name),
          child: Text(confirmLabel ?? fileManagerText(context, '创建', 'Create')),
        ),
      ],
    ),
  );
}

/// Shows a file operation error with a retry action inside a dialog.
class FileManagerFailure extends StatelessWidget {
  /// Displays [error] and invokes [retry] when the user taps the refresh button.
  const FileManagerFailure({
    super.key,
    required this.error,
    required this.retry,
  });

  /// The failure whose message can be selected and copied.
  final Object error;

  /// Restarts the action that failed.
  final VoidCallback retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.error_outline),
        const SizedBox(width: 8),
        Expanded(child: SelectableText(error.toString())),
        IconButton(
          onPressed: retry,
          tooltip: fileManagerText(context, '重试', 'Retry'),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
  );
}
