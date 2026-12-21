import 'package:file_kit/file_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.abandoft.file_kit');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <MethodCall>[];
  final replies = <String, Object?>{};

  setUp(() {
    calls.clear();
    replies.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final value = replies[call.method];
      if (value is Exception) throw value;
      return value;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('storage capabilities are opt-in and do not grant access', () async {
    replies['getStorageCapabilities'] = {
      'pickDirectory': true,
      'persistDirectory': true,
      'sharedDocumentsPath': '/Documents',
    };
    final caps = await FileKit.getStorageCapabilities();
    expect(caps.canPersistDirectory, isTrue);
    expect(caps.canPickDirectory, isTrue);
    expect(caps.sharedDocumentsPath, '/Documents');
    expect(caps.canOpenInFileManager, isFalse);
    expect(caps.canManageCloudDisk, isFalse);
    expect(caps.canRequestDownloadDirectory, isFalse);
    expect(caps.canShareWorkspaces, isFalse);
    expect(calls.single.method, 'getStorageCapabilities');
  });

  test(
    'publishing, listing and clearing use the same workspace representation',
    () async {
      const root = FileWorkspace(id: 'a', name: '素材', path: '/files/project');
      await FileKit.setSharedWorkspaces([root], readOnly: true);
      final args = calls.single.arguments as Map;
      expect(args['readOnly'], isTrue);
      expect(args['workspaces'], [
        {'id': 'a', 'name': '素材', 'path': '/files/project'},
      ]);
      replies['getSharedWorkspaces'] = args['workspaces'];
      final restored = (await FileKit.getSharedWorkspaces()).single;
      expect(
        [restored.id, restored.name, restored.path],
        ['a', '素材', '/files/project'],
      );
      await FileKit.setSharedWorkspaces([]);
      expect(calls.last.arguments, {'workspaces': [], 'readOnly': false});
    },
  );

  test(
    'unsafe publications are rejected before invoking the backend',
    () async {
      for (final path in [
        '/',
        'relative',
        '/files/../secrets',
        'content://docs/tree/1',
        '/bad\x00',
      ]) {
        await expectLater(
          FileKit.setSharedWorkspaces([
            FileWorkspace(id: 'a', name: 'Safe', path: path),
          ]),
          throwsArgumentError,
        );
      }
      const duplicate = FileWorkspace(id: 'one', name: 'Project', path: '/a/b');
      await expectLater(
        FileKit.setSharedWorkspaces([duplicate, duplicate]),
        throwsArgumentError,
      );
      await expectLater(
        FileKit.setSharedWorkspaces([
          const FileWorkspace(id: 'one', name: '../escape', path: '/a/b'),
        ]),
        throwsArgumentError,
      );
      expect(calls, isEmpty);
    },
  );

  test('directory grants preserve URIs, keys and cancellation', () async {
    const tree = 'content://documents/tree/primary%3Aassets';
    expect(await FileKit.pickPersistentDirectory(), isNull);
    expect(calls.single.arguments, {
      'key': 'default',
      'initialDirectory': null,
      'writable': true,
    });
    replies['pickPersistentDirectory'] = tree;
    expect(
      await FileKit.pickPersistentDirectory(
        key: 'project',
        initialDirectory: tree,
        writable: false,
      ),
      tree,
    );
    expect(calls.last.arguments, {
      'key': 'project',
      'initialDirectory': tree,
      'writable': false,
    });
    await FileKit.releaseDirectoryAccess(key: 'project');
    replies['restoreDirectoryAccess'] = tree;
    expect(await FileKit.restoreDirectoryAccess(key: 'project'), tree);
    await FileKit.revokeDirectoryAccess(key: 'project');
    expect(calls.skip(2).map((call) => call.method), [
      'releaseDirectoryAccess',
      'restoreDirectoryAccess',
      'revokeDirectoryAccess',
    ]);
    for (final call in calls.skip(2)) {
      expect(call.arguments, {'key': 'project'});
    }
    await expectLater(
      FileKit.restoreDirectoryAccess(key: ' '),
      throwsArgumentError,
    );
  });

  test(
    'no saved key, revoked permission and missing backend stay distinct',
    () async {
      expect(await FileKit.restoreDirectoryAccess(), isNull);
      replies['restoreDirectoryAccess'] = PlatformException(
        code: 'PERMISSION_DENIED',
        details: 201,
      );
      await expectLater(
        FileKit.restoreDirectoryAccess(),
        throwsA(
          isA<FileKitException>()
              .having((e) => e.operation, 'method', 'restoreDirectoryAccess')
              .having((e) => e.code, 'code', 'PERMISSION_DENIED')
              .having((e) => e.details, 'details', 201),
        ),
      );
      messenger.setMockMethodCallHandler(channel, null);
      await expectLater(
        OhosCloudDisk.getSyncFolders(),
        throwsA(
          isA<FileKitException>().having((e) => e.code, 'code', 'UNSUPPORTED'),
        ),
      );
      await expectLater(
        FileKit.pickPersistentDirectory(),
        throwsA(
          isA<FileKitException>().having((e) => e.code, 'code', 'UNSUPPORTED'),
        ),
      );
      expect(await FileKit.openInFileManager('content://not-local'), isFalse);
    },
  );

  test(
    'download URI and opening a directory do not imply persistent access',
    () async {
      const uri = 'file://docs/storage/Users/currentUser/Download/MyApp';
      replies['requestDownloadDirectory'] = uri;
      expect(await FileKit.requestDownloadDirectory(), uri);
      expect(calls.single.arguments, {'preferLocalPath': false});
      replies['openInFileManager'] = true;
      expect(await FileKit.openInFileManager(uri), isTrue);
      expect(calls.last.arguments, {'path': uri});
      await expectLater(FileKit.openInFileManager(' '), throwsArgumentError);
    },
  );

  test(
    'OHOS sync root management is capability gated, validates arguments and returns native codes',
    () async {
      await expectLater(
        OhosCloudDisk.registerSyncFolder(
          path: '/docs',
          displayNameResId: 1,
          alias: '../no',
        ),
        throwsArgumentError,
      );
      await expectLater(
        OhosCloudDisk.activateSyncFolder('/../docs'),
        throwsArgumentError,
      );
      expect(calls, isEmpty);
      replies['ohosCloudDisk'] = {'code': 801};
      await expectLater(
        OhosCloudDisk.getSyncFolders(),
        throwsA(
          isA<FileKitException>().having((e) => e.code, 'code', 'UNSUPPORTED'),
        ),
      );
      expect(calls.single.method, 'ohosCloudDisk');
      calls.clear();
      replies['ohosCloudDisk'] = {
        'code': 0,
        'roots': [
          {
            'path': '/docs',
            'displayNameResId': 1,
            'alias': '素材',
            'active': true,
          },
        ],
      };
      await OhosCloudDisk.registerSyncFolder(
        path: '/docs',
        displayNameResId: 1,
        alias: '素材',
      );
      expect(calls.last.arguments, {
        'operation': 'register',
        'path': '/docs',
        'displayNameResId': 1,
        'alias': '素材',
        'active': true,
      });
      final root = (await OhosCloudDisk.getSyncFolders()).single;
      expect(root.active, isTrue);
      expect(root.alias, '素材');
      await OhosCloudDisk.deactivateSyncFolder(root.path);
      await OhosCloudDisk.activateSyncFolder(root.path);
      await OhosCloudDisk.updateCustomAlias(root.path, '');
      replies['ohosCloudDisk'] = {'code': 34400002};
      await expectLater(
        OhosCloudDisk.unregisterSyncFolder(root.path),
        throwsA(
          isA<FileKitException>().having(
            (e) => e.details,
            'nativeCode',
            34400002,
          ),
        ),
      );
      expect(calls.map((call) => call.method), everyElement('ohosCloudDisk'));
      expect(calls.map((call) => (call.arguments as Map)['operation']), [
        'register',
        'list',
        'deactivate',
        'activate',
        'rename',
        'unregister',
      ]);
    },
  );
}
