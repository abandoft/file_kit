import 'dart:io';

import 'package:file_kit/file_kit.dart';
import 'package:file_kit/file_selector.dart' as selector;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _root = FileWorkspace(
  id: 'root',
  name: 'Notes',
  path: 'content://test/tree/11',
);
const _folder = 'content://test/tree/11/document/82';
const _file = 'content://test/tree/11/document/127';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.abandoft.file_kit');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'memory file streams decode split UTF-8 and emit no empty blocks',
    () async {
      final bytes = Uint8List(1024 * 1024 + 2)
        ..fillRange(0, 1024 * 1024 - 1, 65);
      bytes.setAll(bytes.length - 3, [0xe4, 0xb8, 0xad]);
      final file = XFile.fromData(bytes);
      expect(await file.openRead(10, 10).isEmpty, isTrue);
      expect(await file.openRead().map((b) => b.length).toList(), [
        1024 * 1024,
        2,
      ]);
      expect((await file.readAsString()).endsWith('A中'), isTrue);
    },
  );

  test(
    'provider reads release independent handles on cancellation and error',
    () async {
      final opened = <(int, int?)>[];
      final closed = <int>[];
      final reads = <int>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'openDocumentRead':
            expect(args['uri'], _file);
            opened.add((args['start'], args['end']));
            return opened.length;
          case 'readDocumentChunk':
            reads.add(args['handle']);
            if (args['handle'] == 2) {
              throw PlatformException(code: 'DISCONNECTED');
            }
            return Uint8List.fromList([42]);
          case 'closeDocumentRead':
            closed.add(args['handle']);
            return null;
          default:
            fail('Unexpected ${call.method}');
        }
      });
      final file = XFile.scopedStorage(uri: _file);
      expect(await file.openRead(3, 3).isEmpty, isTrue);
      await expectLater(file.openRead(-1).drain<void>(), throwsRangeError);
      expect(await file.openRead(4).first, [42]);
      await expectLater(
        file.openRead(2, 8).drain<void>(),
        throwsA(isA<FileKitException>()),
      );
      expect(opened, [(4, null), (2, 8)]);
      expect(reads, [1, 2]);
      expect(closed, [1, 2]);
    },
  );

  test(
    'document trees use provider IDs for browsing and writing and round-trip a selected ZIP',
    () async {
      final session = FileManagerSession(roots: [_root]);
      final contents = Uint8List.fromList([10, 20, 30]);
      String? staged;
      var read = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'listDirectory':
            if (args['uri'] == _root.path) {
              return [
                {'name': 'drafts', 'isDirectory': true, 'uri': _folder},
              ];
            }
            expect(args['uri'], _folder);
            return [
              {
                'name': 'one.txt',
                'isDirectory': false,
                'uri': _file,
                'mimeType': 'text/plain',
              },
            ];
          case 'createDocumentFolder':
            expect(args, {'uri': _folder, 'name': 'new'});
            return 'content://test/document/30';
          case 'openDocumentRead':
            expect(args['uri'], _file);
            read = false;
            return 1;
          case 'readDocumentChunk':
            if (read) return null;
            read = true;
            return contents;
          case 'closeDocumentRead':
            return null;
          case 'installDocumentFiles':
            expect(args['uri'], _folder);
            expect(args['confirmed'], ['one.txt']);
            staged = args['staging'];
            expect(await File('$staged/one.txt').readAsBytes(), contents);
            return 1;
          default:
            fail('Unexpected ${call.method}');
        }
      });
      expect(
        (await session.listProjectDirectories(
          _root,
        )).map((e) => e.relativePath),
        ['', 'drafts'],
      );
      final picked = (await session.listProjectFiles(
        _root,
        relativePath: '',
      )).single;
      expect(picked.relativePath, 'drafts/one.txt');
      expect(picked.resource.uri, _file);
      expect(picked.resource.mimeType, 'text/plain');
      await session.createDirectory(
        _root,
        parentRelativePath: 'drafts',
        name: 'new',
      );
      final zip = await session.createProjectDirectoryArchive(
        _root,
        relativePath: 'drafts',
      );
      try {
        final paths = selectedArchivePaths(
          await inspectResourceArchive(zip, verifyContents: true),
          'drafts',
          {'drafts/one.txt'},
        );
        expect(
          await resourceImportConflicts(
            projectPath: _root.path,
            targetRelativePath: 'drafts',
            paths: paths,
          ),
          ['one.txt'],
        );
        await expectLater(
          importFilesIntoWorkspace(
            root: _root.path,
            target: 'drafts',
            files: [XFile.fromData(contents, name: 'one.txt')],
            confirmedConflicts: {},
          ),
          throwsStateError,
        );
        expect(
          await importResourceArchive(
            archive: zip,
            projectPath: _root.path,
            targetRelativePath: 'drafts',
            prefix: 'drafts',
            selected: {'drafts/one.txt'},
            confirmedConflicts: {'one.txt'},
          ),
          1,
        );
        expect(await Directory(staged!).exists(), isFalse);
      } finally {
        await zip.parent.delete(recursive: true);
      }
    },
  );

  test(
    'linked entries are visible to XDirectory and excluded from a workspace archive',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'file_kit_link_test_',
      );
      addTearDown(() => temp.delete(recursive: true));
      final outside = await File(
        '${temp.path}/outside.txt',
      ).writeAsString('private');
      final dir = await Directory('${temp.path}/workspace').create();
      await File('${dir.path}/local.txt').writeAsString('local');
      await Link('${dir.path}/link.txt').create(outside.path);
      final entities = await XDirectory.fileSystem(
        path: dir.path,
      ).list().where((e) => e is XFile).toList();
      expect(
        await Future.wait(entities.cast<XFile>().map((e) => e.name())),
        unorderedEquals(['local.txt', 'link.txt']),
      );
      final root = FileWorkspace(id: 'local', name: 'Notes', path: dir.path);
      final session = FileManagerSession(roots: [root]);
      expect(
        (await session.listProjectFiles(
          root,
          relativePath: '',
        )).map((e) => e.name),
        ['local.txt'],
      );
      final zip = await session.createProjectDirectoryArchive(
        root,
        relativePath: '',
      );
      try {
        expect(
          (await inspectResourceArchive(
            zip,
          )).where((e) => !e.directory).map((e) => e.path),
          ['Notes/local.txt'],
        );
      } finally {
        await zip.parent.delete(recursive: true);
      }
    },
    skip: Platform.isWindows
        ? 'Windows symlinks require Developer Mode'
        : false,
  );

  test(
    'picker preserves MIME, requested directory form and selected filter identity',
    () async {
      const group = XTypeGroup(label: 'plain', extensions: ['txt']);
      const date = 12345;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        switch (call.method) {
          case 'openFiles':
            expect(args['preferStreaming'], isTrue);
            return [
              {
                'uri': _file,
                'name': 'one.txt',
                'mimeType': 'text/plain',
                'size': 3,
                'modifiedMillis': date,
              },
            ];
          case 'getDirectoryPaths':
            return [
              args['preferLocalPath'] == true ? '/readable/path' : _root.path,
            ];
          case 'getSaveLocation':
            return {'path': 'out.txt', 'filterIndex': 0};
          default:
            fail('Unexpected ${call.method}');
        }
      });
      final file = (await openFile(preferStreaming: true))!;
      expect(file.uri, _file);
      expect(file.mimeType, 'text/plain');
      expect(await file.name(), 'one.txt');
      expect(await file.length(), 3);
      expect((await file.lastModified())!.millisecondsSinceEpoch, date);
      expect(await selector.getDirectoryPath(), '/readable/path');
      expect(await getDirectoryPath(), _root.path);
      expect(
        (await getSaveLocation(
          acceptedTypeGroups: const [group],
        ))!.activeFilter,
        same(group),
      );
    },
  );

  test(
    'PhotoKit identifiers and per-object Apple scope acquisition survive repeat calls',
    () async {
      final calls = <String>[];
      const id = '12/34%56/L0/001';
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'documentInfo') {
          final uri = Uri.parse(call.arguments['uri']);
          expect(uri.scheme, 'photokit');
          expect(uri.pathSegments.single, id);
          return {'name': 'asset.jpg', 'isDirectory': false, 'canRead': true};
        }
        return call.method == 'startSecurityScope' ? true : null;
      });
      final asset = ScopedStorageXFile.photoKit(localIdentifier: id);
      expect(await asset.name(), 'asset.jpg');
      expect(await asset.canRead(), isTrue);
      final directory = ScopedStorageXDirectory.fromUri(Uri.file('/picked'));
      expect(
        await Future.wait([
          directory.startAccessingSecurityScopedResource(),
          directory.startAccessingSecurityScopedResource(),
        ]),
        [true, true],
      );
      await directory.dispose();
      await directory.stopAccessingSecurityScopedResource();
      expect(calls, [
        'documentInfo',
        'documentInfo',
        'startSecurityScope',
        'stopSecurityScope',
      ]);
    },
    skip: !Platform.isMacOS && !Platform.isIOS,
  );
}
