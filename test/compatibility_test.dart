import 'dart:io';

import 'package:file/memory.dart';
import 'package:file_kit/file_kit.dart';
import 'package:file_kit/file_selector.dart' as selector;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.abandoft.file_kit');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('file_kit_compat_');
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await temporary.delete(recursive: true);
  });

  test(
    'the main entry can pick a directory and archive its workspace',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getDirectoryPaths');
        return [temporary.path];
      });
      final root = FileWorkspace(
        id: 'notes',
        name: 'Notes',
        path: (await getDirectoryPath())!,
      );
      final session = FileManagerSession(roots: [root]);
      await session.createDirectory(
        root,
        parentRelativePath: '',
        name: 'drafts',
      );
      final archive = await session.createProjectDirectoryArchive(
        root,
        relativePath: '',
      );
      try {
        final List<ZipItem> entries = await inspectResourceArchive(archive);
        expect(
          entries.where((entry) => entry.directory).map((entry) => entry.path),
          contains('Notes/drafts'),
        );
      } finally {
        await archive.parent.delete(recursive: true);
      }
    },
  );

  test(
    'the main entry supports cross_file 0.4 file and directory operations',
    () async {
      final group = await Directory('${temporary.path}/素材').create();
      final uri = group.uri.resolve('hello%20world.txt');
      final file = FileSystemXFile.fromUri(uri);
      expect(await file.exists(), isFalse);
      final XFile written = await file.writeAsBytes(
        Uint8List.fromList([1, 2, 3]),
      );
      expect(await written.exists(), isTrue);
      expect(written.uri, uri.toString());
      expect(await written.name(), 'hello world.txt');
      expect(await written.openRead(1, 3).expand((part) => part).toList(), [
        2,
        3,
      ]);
      final folder = XDirectory.fileSystem(path: temporary.path);
      final child = await folder.list().single as FileSystemXDirectory;
      expect(await child.exists(), isTrue);
      expect((await child.list().single).uri, written.uri);
      messenger.setMockMethodCallHandler(channel, (call) async => [file.path]);
      final XFile? picked = await openFile();
      expect(await picked!.readAsBytes(), [1, 2, 3]);
      await picked.dispose();
      await picked.dispose();
      expect(await file.exists(), isTrue);
    },
  );

  test(
    'dart:io handles retain their filesystem even with identical paths',
    () async {
      final memory = MemoryFileSystem();
      final dir = memory.directory(temporary.path)..createSync(recursive: true);
      final diskFile = File('${temporary.path}/note.txt')
        ..writeAsStringSync('disk');
      final memoryFile = memory.file(diskFile.path)
        ..writeAsStringSync('memory');
      final root = FileSystemXDirectory.fromDirectory(dir);
      final file = (await root.list().single) as FileSystemXFile;
      expect(root.directory, same(dir));
      expect(FileSystemXFile.fromFile(memoryFile).file, same(memoryFile));
      expect(await file.exists(), isTrue);
      expect(await file.length(), 6);
      expect(await file.readAsString(), 'memory');
      expect(await file.readAsBytes(), 'memory'.codeUnits);
      expect(await file.lastModified(), await memoryFile.lastModified());
      final rewritten = await file.writeAsBytes(Uint8List.fromList([42]));
      expect(await rewritten.readAsBytes(), [42]);
      expect(await diskFile.readAsString(), 'disk');
      await rewritten.saveTo(diskFile.path);
      expect(await diskFile.readAsBytes(), [42]);
      await dir.childDirectory('subdir').create();
      final directories = await root
          .list()
          .where((e) => e is FileSystemXDirectory)
          .toList();
      expect(
        await (directories.single as FileSystemXDirectory).directory.exists(),
        isTrue,
      );
    },
  );

  test(
    'writing a filesystem file follows its link and refreshes metadata',
    () async {
      final target = File('${temporary.path}/target')..writeAsStringSync('old');
      final link = Link('${temporary.path}/link')..createSync(target.path);
      final file = FileSystemXFile(
        link.path,
        length: 3,
        lastModified: DateTime(2000),
      );
      final written = await file.writeAsBytes(Uint8List.fromList([42]));
      expect(await link.exists(), isTrue);
      expect(await target.readAsBytes(), [42]);
      expect(await written.length(), 1);
      expect(await written.lastModified(), await target.lastModified());
    },
    skip: Platform.isWindows,
  );

  test(
    'a range past EOF stops at the last byte for both files and bytes',
    () async {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final disk = await File('${temporary.path}/short').writeAsBytes(bytes);
      for (final file in [XFile.fromData(bytes), FileSystemXFile(disk.path)]) {
        expect(await file.openRead(1, 16).expand((b) => b).toList(), [2, 3]);
        expect(await file.openRead(20, 32).isEmpty, isTrue);
        expect(await file.openRead(5, 5).isEmpty, isTrue);
        await expectLater(file.openRead(2, 1).drain<void>(), throwsRangeError);
      }
    },
  );

  test(
    'scoped local directories preserve the scopes and names of descendants',
    () async {
      final sub = await Directory('${temporary.path}/sub').create();
      final name = Platform.isWindows ? 'rate%20.md' : r'rate\raw%20.md';
      final local = await File('${sub.path}/$name').writeAsString('note');
      final root = ScopedStorageXDirectory.fromUri(temporary.uri);
      final child = await root.list().single as ScopedStorageXDirectory;
      final file = await child.list().single as ScopedStorageXFile;
      expect(child.uri, sub.uri.toString());
      expect(file.toString(), local.uri.toString());
      expect(await file.name(), name);
      expect(selector.XFile(local.path).name, name);
      expect(await file.canRead(), isTrue);
      expect(await file.readAsString(), 'note');
    },
  );

  test(
    'file_selector client code selects, reads, and saves with a synchronous name',
    () async {
      final source = await File(
        '${temporary.path}/note.txt',
      ).writeAsString('draft');
      final output = File('${temporary.path}/copy.txt');
      const group = selector.XTypeGroup(label: 'Text', extensions: ['.txt']);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getSaveLocation') return output.path;
        expect(call.method, 'openFiles');
        expect((call.arguments['groups'] as List).single['extensions'], [
          'txt',
        ]);
        return [source.path];
      });
      final selector.XFile? file = await selector.openFile(
        acceptedTypeGroups: [group],
      );
      final String name = file!.name;
      expect(name, 'note.txt');
      expect(await file.readAsString(), 'draft');
      expect(await file.length(), 5);
      final location = await selector.getSaveLocation(suggestedName: name);
      final copy = selector.XFile.fromData(
        await file.readAsBytes(),
        name: name,
      );
      await copy.saveTo(location!.path);
      expect(await output.readAsString(), 'draft');
      expect(await copy.asFileKitFile.name(), name);
      await file.dispose();
    },
  );

  test(
    'unavailable modern metadata stays unknown without copying the file',
    () async {
      const uri = 'content://provider/document/opaque-id';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'documentInfo');
        return {'isDirectory': false};
      });
      final file = XFile.scopedStorage(uri: uri);
      expect(await file.name(), isNull);
      expect(await file.length(), isNull);
      expect(await file.lastModified(), isNull);
      final missing = XFile.fileSystem(path: '${temporary.path}/missing');
      expect(await missing.length(), isNull);
      expect(await missing.lastModified(), isNull);
      await expectLater(
        selector.XFile(missing.path).length(),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  test(
    'scoped directory entries keep their provider URIs and display names',
    () async {
      const root = 'content://provider/tree/root';
      const document = 'content://provider/tree/root/document/opaque';
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments['uri'], root);
        if (call.method == 'documentInfo') {
          return {'isDirectory': true, 'canRead': true};
        }
        expect(call.method, 'listDirectory');
        return [
          {'uri': document, 'name': 'notes.txt', 'isDirectory': false},
          {'uri': '$root/child', 'name': 'images', 'isDirectory': true},
        ];
      });
      final folder = ScopedStorageXDirectory.fromUri(Uri.parse(root));
      expect(await folder.canRead(), isTrue);
      final List<XEntity> entries = await folder.list().toList();
      final selected = entries.first as ScopedStorageXFile;
      expect(selected.uri, document);
      expect(await selected.name(), 'notes.txt');
      expect(entries.last, isA<ScopedStorageXDirectory>());
    },
  );
}
