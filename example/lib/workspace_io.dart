import 'dart:io';
import 'package:file_kit/file_kit.dart';
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

Future<String> createSharedDemo(FileStorageCapabilities caps) async {
  final base = caps.sharedDocumentsPath ?? Directory.systemTemp.path;
  final directory = await Directory(
    '$base/File Kit Demo',
  ).create(recursive: true);
  final sample = File('${directory.path}/hello.txt');
  if (!await sample.exists()) {
    await sample.writeAsString('Open this project in the system file manager.');
  }
  if (caps.canShareWorkspaces) {
    await FileKit.setSharedWorkspaces([
      FileWorkspace(id: 'demo', name: 'Demo project', path: directory.path),
    ]);
  }
  return directory.path;
}

Future<String> exportDownloadDemo() async {
  final dir = await FileKit.requestDownloadDirectory(preferLocalPath: true);
  if (dir == null) return 'Canceled';
  final file = File(
    '$dir/file-kit-${DateTime.now().microsecondsSinceEpoch}.txt',
  );
  await file.create(exclusive: true);
  await file.writeAsString('Hello from file_kit!');
  return file.path;
}

Future<void> showWorkspaceDemo(BuildContext context, {String? saved}) async {
  if (saved != null) {
    await _browse(
      context,
      FileWorkspace(id: 'saved', name: 'Saved folder', path: saved),
    );
    return;
  }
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
  await _browse(context, root);
}

Future<void> _browse(BuildContext context, FileWorkspace root) async {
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
