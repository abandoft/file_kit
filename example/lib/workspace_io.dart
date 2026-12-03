import 'dart:io';
import 'package:file_kit/file_kit.dart';
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<void> showWorkspaceDemo(BuildContext context) async {
  final directory = await Directory.systemTemp.createTemp('file_kit_demo_');
  final root = FileWorkspace(
    id: 'demo',
    name: 'Demo project',
    path: directory.path,
  );
  await File(
    '${directory.path}/hello.txt',
  ).writeAsString('Export this file to test the system picker.');
  if (!context.mounted) return;
  // Keep this demo workspace in the OS temp directory so imported test files are
  // not silently deleted when the dialog closes. Never use real projects here.
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => FileManagerDialog(
      session: FileManagerSession(roots: [root]),
      project: root,
      strings: FileManagerStrings.localized(context),
    ),
  );
}
