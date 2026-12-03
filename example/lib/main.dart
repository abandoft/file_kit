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
                    Uint8List.fromList(
                      utf8.encode('Hello from file_kit!\n'),
                    ),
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
        SelectableText(result),
      ],
    ),
  );
}
