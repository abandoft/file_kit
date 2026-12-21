import 'dart:convert';
import 'dart:typed_data';
import 'package:file_kit/file_kit.dart';
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'workspace_web.dart' if (dart.library.io) 'workspace_io.dart';

void main() => runApp(const MaterialApp(home: Demo()));

class Demo extends StatefulWidget {
  const Demo({super.key});
  @override
  State<Demo> createState() => _DemoState();
}

class _DemoState extends State<Demo> {
  String result = 'Ready';
  bool busy = false;
  late final capabilities = FileKit.getStorageCapabilities();
  String? location;

  Widget action(String label, Future<String> Function() onTap) =>
      OutlinedButton(
        onPressed: busy ? null : () => run(onTap),
        child: Text(label),
      );

  Widget storageActions(BuildContext context, FileStorageCapabilities caps) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (caps.canPersistDirectory) ...[
            action('Remember folder', () async {
              final path = await FileKit.pickPersistentDirectory();
              if (path == null) return 'Canceled';
              location = path;
              return path;
            }),
            action('Browse saved folder', () async {
              final path = await FileKit.restoreDirectoryAccess();
              if (path == null) return 'No saved folder';
              location = path;
              if (context.mounted) {
                await showWorkspaceDemo(context, saved: path);
              }
              return path;
            }),
            action('Release access', () async {
              await FileKit.releaseDirectoryAccess();
              location = null;
              return 'Released. Browse saved folder to reopen.';
            }),
            action('Forget folder', () async {
              await FileKit.revokeDirectoryAccess();
              location = null;
              return 'Forgotten. Files kept.';
            }),
          ],
          if (caps.canShareWorkspaces || caps.sharedDocumentsPath != null)
            action('Share demo in Files', () async {
              final path = await createSharedDemo(caps);
              location = path;
              return path;
            }),
          if (caps.canShareWorkspaces)
            action('Stop sharing demo', () async {
              await FileKit.setSharedWorkspaces([]);
              location = null;
              return 'Sharing off. Files kept.';
            }),
          if (caps.canRequestDownloadDirectory)
            action('Export to Downloads', exportDownloadDemo),
          if (caps.canOpenInFileManager && location != null)
            action(
              'Open in file manager',
              () async => await FileKit.openInFileManager(location!)
                  ? 'Opened'
                  : 'No folder viewer',
            ),
        ],
      );
  Future<void> run(Future<String> Function() action) async {
    setState(() => busy = true);
    try {
      final value = await action();
      if (mounted) setState(() => result = value);
    } catch (error) {
      if (mounted) setState(() => result = error.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('File Kit')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        FilledButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  final files = await openFiles();
                  try {
                    return files.isEmpty
                        ? 'Canceled'
                        : (await Future.wait(
                            files.map(
                              (file) async =>
                                  '${await file.name()}: ${await file.length()} bytes',
                            ),
                          )).join('\n');
                  } finally {
                    await Future.wait(files.map((file) => file.dispose()));
                  }
                }),
          child: const Text('Open files'),
        ),
        FilledButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  final location = await getSaveLocation(
                    suggestedName: 'test.txt',
                  );
                  if (location == null) return 'Canceled';
                  final file = XFile.fromData(
                    Uint8List.fromList(utf8.encode('Hello from file_kit!\n')),
                  );
                  await file.saveTo(location.path);
                  return location.path;
                }),
          child: const Text('Export file'),
        ),
        FilledButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  await showWorkspaceDemo(context);
                  return 'Workspace closed';
                }),
          child: const Text('Workspace / ZIP import'),
        ),
        const SizedBox(height: 12),
        SelectableText(result),
        FutureBuilder<FileStorageCapabilities>(
          future: capabilities,
          builder: (context, snapshot) {
            if (snapshot.hasError) return Text(snapshot.error.toString());
            final caps = snapshot.data;
            return caps == null
                ? const SizedBox.shrink()
                : storageActions(context, caps);
          },
        ),
      ],
    ),
  );
}
