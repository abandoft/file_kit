import 'dart:convert';
import 'dart:io';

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
    'OHOS reports only the declared system directory and access mode',
    () async {
      const files = '/data/storage/el2/base/files';
      final profile =
          jsonDecode(
                await File(
                  'example/ohos/entry/src/main/resources/base/profile/share_files.json',
                ).readAsString(),
              )
              as Map;
      final sharing = profile['share_files'] as Map;
      Future<FileStorageCapabilities> query() {
        replies['getStorageCapabilities'] = {
          'ohosFilesDir': files,
          'ohosSharingProfile': jsonEncode(profile),
          'pickDirectory': true,
        };
        return FileKit.getStorageCapabilities();
      }

      final caps = await query();
      expect(caps.sharedDocumentsPath, '$files/projects');
      expect(caps.sharedDocumentsReadOnly, isFalse);
      expect(caps.canShareWorkspaces, isFalse);
      sharing['sharingOSPermission'] = 'r';
      sharing['sharingOSSubpath'] = '/public';
      final limited = await query();
      expect(limited.sharedDocumentsPath, '$files/projects/public');
      expect(limited.sharedDocumentsReadOnly, isTrue);

      for (final suffix in ['../secret', '/..', '/x/y', '/', null]) {
        sharing['sharingOSSubpath'] = suffix;
        expect((await query()).sharedDocumentsPath, isNull);
      }
      sharing['sharingOSSubpath'] = '';
      sharing['sharingOSPermission'] = 'r+w';
      sharing['scopes'].first['permission'] = 'r';
      expect((await query()).sharedDocumentsPath, isNull);
      sharing['sharingOSPath'] = '/el2/base/files/other';
      expect((await query()).sharedDocumentsPath, isNull);
      sharing['sharingOSPath'] = '/el2/base/cache';
      sharing['scopes'] = [
        {'path': '/el2/base/cache', 'permission': 'r+w'},
      ];
      expect((await query()).sharedDocumentsPath, isNull);
      replies['getStorageCapabilities'] = {
        'ohosSharingProfile': '{',
        'ohosFilesDir': files,
        'pickDirectory': true,
      };
      final invalid = await FileKit.getStorageCapabilities();
      expect(invalid.sharedDocumentsPath, isNull);
      expect(invalid.canPickDirectory, isTrue);
    },
  );

  test('iOS restores paths within the same Documents subtree only', () {
    const base = '/private/var/mobile/Containers/Data/Application';
    const old = '$base/00000000-0000-0000-0000-000000000001/Documents';
    const current = '$base/00000000-0000-0000-0000-000000000002/Documents';
    String? restore(String path) =>
        FileKit.rebaseIosDocumentPath(path, currentRoot: '$current/projects');
    expect(
      restore('$old/projects/示例/Project A'),
      '$current/projects/示例/Project A',
    );
    expect(restore('$current/projects/A'), '$current/projects/A');
    for (final path in [
      '$old/projects2/A',
      '$old/projects/../projects/A',
      '$old/other/A',
      '$old/projects',
      '/Documents/projects/A',
      '/tmp/projects/A',
      '/Containers/Data/Application/bad/Documents/projects/A',
    ]) {
      expect(restore(path), isNull, reason: path);
    }
  });

  test('unsupported sync leaves shares alone', () async {
    expect(await FileKit.syncSharedWorkspaces([]), isFalse);
    expect(calls.single.method, 'getStorageCapabilities');
  });

  test(
    'sync labels duplicate names and ignores absent roots and links',
    () async {
      replies['getStorageCapabilities'] = {'shareWorkspaces': true};
      final root = await Directory.systemTemp.createTemp('file_kit_sync_');
      addTearDown(() => root.delete(recursive: true));
      FileWorkspace entry(String id, [String name = 'Demo']) =>
          FileWorkspace(id: id, name: name, path: '${root.path}/$id');
      for (final id in ['one', 'two', 'three']) {
        await Directory(entry(id).path).create();
      }
      await File(entry('file').path).create();
      if (!Platform.isWindows) {
        await Link(entry('alias').path).create(entry('one').path);
      }
      final roots = [
        entry('file'),
        entry('one'),
        entry('alias'),
        entry('missing'),
        entry('two', 'Demo (2)'),
        entry('three'),
      ];
      final updating = FileKit.syncSharedWorkspaces(roots, readOnly: true);
      roots.clear();
      expect(await updating, isTrue);
      final args = calls.last.arguments as Map;
      expect(args['readOnly'], isTrue);
      final published = (args['workspaces'] as List).cast<Map>();
      expect(published.map((e) => e['name']), ['Demo', 'Demo (2)', 'Demo (3)']);
      expect(published.map((e) => e['id']), ['one', 'two', 'three']);
      await FileKit.syncSharedWorkspaces([entry('missing')]);
      expect((calls.last.arguments as Map)['workspaces'], isEmpty);
    },
  );

  test(
    'a cleared share stays cleared after a refresh or failed update',
    () async {
      replies['getStorageCapabilities'] = {'shareWorkspaces': true};
      final root = await Directory.systemTemp.createTemp('file_kit_queue_');
      addTearDown(() => root.delete(recursive: true));
      final valid = FileWorkspace(id: '1', name: 'Demo', path: root.path);
      final sync = FileKit.syncSharedWorkspaces([valid]);
      final rejected = expectLater(
        FileKit.syncSharedWorkspaces([valid, valid]),
        throwsArgumentError,
      );
      final clear = FileKit.setSharedWorkspaces([]);
      await Future.wait<void>([sync.then((_) {}), rejected, clear]);
      final updates = calls.where(
        (call) => call.method == 'setSharedWorkspaces',
      );
      expect(updates, hasLength(2));
      expect((updates.first.arguments as Map)['workspaces'], hasLength(1));
      expect((updates.last.arguments as Map)['workspaces'], isEmpty);
    },
  );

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
