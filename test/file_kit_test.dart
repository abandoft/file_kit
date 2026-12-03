import 'dart:async';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:file_kit/file_kit.dart';
import 'package:file_kit/file_selector.dart' as selector;
// Flutter 3.35 (including OHOS) ships Material in the SDK.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class BrokenFile extends XFile {
  BrokenFile(String name) : super('', name: name);
  @override
  Stream<Uint8List> openRead([int? start, int? end]) =>
      Stream.error(const FileSystemException('simulated read failure'));
}

// These dialogs load real files. Let that I/O finish before settling animations.
Future<void> pumpUntilVisible(WidgetTester tester, Finder finder) async {
  final timer = Stopwatch()..start();
  while (finder.evaluate().isEmpty &&
      timer.elapsed < const Duration(seconds: 10)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await tester.pump();
  }
  expect(finder, findsWidgets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.abandoft.file_kit');
  late Directory temporary;
  late FileWorkspace workspace;
  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('file_kit_test_');
    workspace = FileWorkspace(id: 'one', name: 'Project', path: temporary.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await temporary.delete(recursive: true);
  });

  test(
    'selector API carries type filters and cancellation semantics',
    () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'getSaveLocation' ? null : <String>[];
          });
      expect(
        await openFile(
          acceptedTypeGroups: [
            const XTypeGroup(extensions: ['.zip']),
          ],
        ),
        isNull,
      );
      expect(await openFiles(), isEmpty);
      expect(await getDirectoryPath(), isNull);
      expect(await getDirectoryPaths(), isEmpty);
      expect(await getSaveLocation(suggestedName: 'data.zip'), isNull);
      expect((calls.first.arguments as Map)['groups'][0]['extensions'], [
        'zip',
      ]);
    },
  );

  test(
    'authorized URI is written via native channel, not dart:io path',
    () async {
      var copied = false;
      String? staging;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getSaveLocation') {
              return 'content://documents/test';
            }
            if (call.method == 'copyFile') {
              final args = call.arguments as Map;
              expect(args['destination'], 'content://documents/test');
              staging = args['sourcePath'] as String;
              expect(await File(staging!).readAsBytes(), [1, 2, 3]);
              copied = true;
            }
            return null;
          });
      final location = await getSaveLocation(suggestedName: 'test.bin');
      expect(location!.path, 'content://documents/test');
      await XFile.fromData(Uint8List.fromList([1, 2, 3])).saveTo(location.path);
      expect(copied, isTrue);
      expect(File(staging!).existsSync(), isFalse);
    },
  );

  test(
    'import preserves literal percent signs in picked cache paths',
    () async {
      final cache = await temporary.createTemp('pick_');
      final names = ['100%.gd', '技能%20图标.png'];
      final picked = <XFile>[];
      for (final name in names) {
        final file = await File(p.join(cache.path, name)).writeAsString(name);
        picked.add(XFile(file.path));
      }
      await importFilesIntoWorkspace(
        root: workspace.path,
        target: '',
        files: picked,
        confirmedConflicts: {},
      );
      for (final name in names) {
        expect(await File(p.join(workspace.path, name)).readAsString(), name);
      }
      expect(selector.XFile('file://docs/path/100%25.gd').name, names.first);
      expect(
        selector.XFile('content://docs/path/test%2520.png').name,
        'test%20.png',
      );
    },
  );

  test(
    'native errors preserve stage and code, cancellation is not success',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            throw PlatformException(
              code: 'FILE_DESTINATION_OPEN',
              message: 'Permission denied',
              details: {'nativeCode': 13900012},
            );
          });
      await expectLater(
        openFile(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'FILE_DESTINATION_OPEN')
              .having(
                (e) => (e as FileKitException).operation,
                'operation',
                'openFiles',
              ),
        ),
      );
    },
  );

  test('failed file saves do not truncate an existing destination', () async {
    final destination = await File(
      p.join(temporary.path, 'old.txt'),
    ).writeAsString('keep');
    await expectLater(
      BrokenFile('broken').saveTo(destination.path),
      throwsA(isA<FileSystemException>()),
    );
    expect(await destination.readAsString(), 'keep');
    expect(temporary.listSync().length, 1);
  });

  test(
    'in-memory files keep a timestamp without consulting the filesystem',
    () async {
      final bytes = Uint8List.fromList([1]);
      final file = XFile.fromData(bytes);
      final created = await file.lastModified();
      expect(await file.lastModified(), created);
      final modified = DateTime.utc(2020);
      expect(
        await XFile('', bytes: bytes, lastModified: modified).lastModified(),
        modified,
      );
    },
  );

  test('save location rejects a path used as a suggested name', () {
    for (final name in ['', '..', 'a/b', 'a\\b', 'a\nb']) {
      expect(() => getSaveLocation(suggestedName: name), throwsArgumentError);
    }
  });

  test(
    'desktop file URIs preserve literal percent signs and Unicode',
    () async {
      final original = await File(
        p.join(temporary.path, '记录%20.txt'),
      ).writeAsString('data');
      final target = File(p.join(temporary.path, '备份%.txt'));
      final picked = XFile(original.uri.toString());
      expect(await picked.name(), '记录%20.txt');
      expect(await picked.readAsString(), 'data');
      await picked.saveTo(target.uri.toString());
      await picked.saveTo(original.path);
      expect(await target.readAsString(), 'data');
      expect(await original.readAsString(), 'data');
    },
  );

  test(
    'folder creation uses the session lock and notifies after the write',
    () async {
      final gate = Completer<void>();
      final entered = Completer<void>();
      var changes = 0;
      final session = FileManagerSession(
        roots: [workspace],
        onChanged: (root) async {
          expect(root, same(workspace));
          expect(Directory(p.join(root.path, 'Notes')).existsSync(), isTrue);
          changes++;
          entered.complete();
          await gate.future;
        },
      );
      Future<void> create(String name) => session.createDirectory(
        workspace,
        parentRelativePath: '',
        name: name,
      );
      final first = create('Notes');
      await entered.future;
      await expectLater(create('Other'), throwsStateError);
      gate.complete();
      await first;
      await expectLater(create('Notes'), throwsA(isA<FileSystemException>()));
      await expectLater(create('sub/folder'), throwsFormatException);
      expect(changes, 1);
      expect(session.displayPath('Notes'), '/Notes');
      expect(
        FileManagerSession(
          roots: [workspace],
          displayRoot: 'res://',
        ).displayPath('Notes'),
        'res://Notes',
      );
    },
  );

  test(
    'multi-file import stages all input before replacing anything',
    () async {
      final existing = await File(
        p.join(temporary.path, 'a'),
      ).writeAsString('original');
      await expectLater(
        importFilesIntoWorkspace(
          root: temporary.path,
          target: '',
          files: [
            XFile.fromData(Uint8List.fromList([9]), name: 'a'),
            BrokenFile('b'),
          ],
          confirmedConflicts: {'a'},
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await existing.readAsString(), 'original');
      expect(temporary.listSync().length, 1);
    },
  );

  test(
    'ordinary import refuses replacing folders and duplicate names',
    () async {
      await Directory(p.join(temporary.path, 'addons')).create();
      Future<int> run(List<XFile> files) => importFilesIntoWorkspace(
        root: temporary.path,
        target: '',
        files: files,
        confirmedConflicts: {'addons'},
      );
      await expectLater(
        run([XFile.fromData(Uint8List(1), name: 'addons')]),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        run([
          XFile.fromData(Uint8List(1), name: 'x'),
          XFile.fromData(Uint8List(1), name: 'X'),
        ]),
        throwsFormatException,
      );
      expect(Directory(p.join(temporary.path, 'addons')).existsSync(), isTrue);
    },
  );

  test('native directory export preserves structure and skips links', () async {
    await Directory(p.join(temporary.path, 'addons')).create();
    await File(
      p.join(temporary.path, 'addons/tool.gd'),
    ).writeAsString('extends Node');
    await Link(
      p.join(temporary.path, 'linked'),
    ).create(p.join(temporary.path, 'addons'));
    final session = FileManagerSession(roots: [workspace]);
    for (final name in [
      '.godothub-import-old',
      '.filer-import-previous',
      '.file_manage-import-previous',
      '.file_kit-import-new',
    ]) {
      final recovery = await Directory(p.join(temporary.path, name)).create();
      await File(p.join(recovery.path, 'backup')).writeAsString('recovery');
      await expectLater(
        session.createDirectory(
          workspace,
          parentRelativePath: name,
          name: 'child',
        ),
        throwsA(isA<FileSystemException>()),
      );
    }
    final files = await session.listProjectFiles(workspace, relativePath: '');
    expect(files.map((f) => f.relativePath), ['addons/tool.gd']);
    final zip = await session.createProjectDirectoryArchive(
      workspace,
      relativePath: '',
    );
    try {
      final input = InputFileStream(zip.path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        expect(
          archive.files.any((f) => f.name == 'Project/addons/tool.gd'),
          isTrue,
        );
        expect(archive.files.any((f) => f.name.contains('linked')), isFalse);
        expect(archive.files.any((f) => f.name.contains('import-')), isFalse);
      } finally {
        input.closeSync();
      }
    } finally {
      await zip.parent.delete(recursive: true);
    }
  });

  testWidgets(
    'ZIP dialog resolves initial workspace by ID, not object identity',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        final archive = Archive()
          ..addFile(ArchiveFile.string('addons/tool.gd', 'extends Node'));
        final file = await File(
          p.join(temporary.path, 'package.zip'),
        ).writeAsBytes(ZipEncoder().encode(archive));
        await tester.pumpWidget(
          MaterialApp(
            home: ArchiveImportDialog(
              session: FileManagerSession(roots: [workspace]),
              archive: file,
              initialWorkspace: FileWorkspace(
                id: workspace.id,
                name: workspace.name,
                path: workspace.path,
              ),
            ),
          ),
        );
        await pumpUntilVisible(tester, find.text('addons'));
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('addons'), findsOneWidget);
      final tabs = find.byType(TabBar);
      expect(tester.getSize(tabs).width, lessThan(300));
      expect(
        (tester.widget<TabBar>(tabs).indicator! as BoxDecoration).border,
        isNull,
      );
      await tester.tap(find.text('Destination'));
      await tester.pumpAndSettle();
      expect(find.text('Project'), findsWidgets);
      await tester.drag(find.byType(TabBarView), const Offset(350, 0));
      await tester.pumpAndSettle();
      expect(find.text('addons'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [390.0, 1100.0]) {
    testWidgets('shared file browser is usable at $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(
        () => Directory(p.join(temporary.path, 'addons')).create(),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => FileManagerDialog(
                session: FileManagerSession(roots: [workspace]),
                project: workspace,
                strings: FileManagerStrings.localized(context),
              ),
            ),
          ),
        );
        await pumpUntilVisible(tester, find.text('addons'));
      });
      await tester.pumpAndSettle();
      expect(find.text('addons'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
