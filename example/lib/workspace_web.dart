import 'package:file_kit/file_kit.dart';
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<String> createSharedDemo(FileStorageCapabilities caps) async =>
    'Unavailable';

Future<String> exportDownloadDemo() async => 'Unavailable';

Future<void> showWorkspaceDemo(
  BuildContext context, {
  String? saved,
}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Native workspace'),
    content: const Text(
      'Project filesystem access requires a native app. Browser file selection and export are available above.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('OK'),
      ),
    ],
  ),
);
