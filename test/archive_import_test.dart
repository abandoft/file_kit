import 'dart:io';

import 'package:file_kit/file_kit.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'full verification handles streamed deflate, stored files and empty folders',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'file_kit_verify_',
      );
      addTearDown(() => directory.delete(recursive: true));
      final content = List.generate(1000000, (i) => (i * 17 + i ~/ 61) % 256);
      final archive = Archive()
        ..addFile(ArchiveFile('large.bin', content.length, content))
        ..addFile(ArchiveFile.noCompress('stored.txt', 4, [1, 2, 3, 4]))
        ..addFile(ArchiveFile.directory('empty'));
      final file = await File(
        '${directory.path}/test.zip',
      ).writeAsBytes(ZipEncoder().encode(archive));
      final items = await inspectResourceArchive(file, verifyContents: true);
      expect(items.map((item) => item.path), [
        'large.bin',
        'stored.txt',
        'empty',
      ]);
      expect(items.first.bytes, content.length);
      expect(
        directory.listSync(),
        hasLength(1),
      ); // Verification never extracts.
    },
  );

  test('imports selected empty folders without replacing a file', () async {
    final directory = await Directory.systemTemp.createTemp(
      'file_kit_empty_',
    );
    try {
      final root = await Directory(p.join(directory.path, 'project')).create();
      final archive = Archive()..addFile(ArchiveFile.directory('empty/sub'));
      final zip = await File(
        p.join(directory.path, 'empty.zip'),
      ).writeAsBytes(ZipEncoder().encode(archive));
      await importResourceArchive(
        archive: zip,
        projectPath: root.path,
        targetRelativePath: '',
        prefix: '',
        selected: {'empty'},
        confirmedConflicts: {},
      );
      expect(Directory(p.join(root.path, 'empty/sub')).existsSync(), isTrue);
      await Directory(p.join(root.path, 'empty')).delete(recursive: true);
      final file = await File(p.join(root.path, 'empty')).writeAsString('keep');
      await expectLater(
        importResourceArchive(
          archive: zip,
          projectPath: root.path,
          targetRelativePath: '',
          prefix: '',
          selected: {'empty'},
          confirmedConflicts: {'empty'},
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(await file.readAsString(), 'keep');
    } finally {
      await directory.delete(recursive: true);
    }
  });
  late Directory fixture;
  late Directory project;
  setUp(() async {
    fixture = await Directory.systemTemp.createTemp('godothub_resource_test_');
    project = await Directory(p.join(fixture.path, 'project')).create();
    await File(
      p.join(project.path, 'project.godot'),
    ).writeAsString('[application]\nconfig/name="Test"');
  });
  tearDown(() async => fixture.delete(recursive: true));

  Future<File> zip(Map<String, String> files, {ArchiveFile? extra}) async {
    final archive = Archive();
    for (final entry in files.entries) {
      archive.addFile(ArchiveFile.string(entry.key, entry.value));
    }
    if (extra != null) archive.addFile(extra);
    return File(
      p.join(fixture.path, 'package.zip'),
    ).writeAsBytes(ZipEncoder().encode(archive));
  }

  test(
    'imports multiple nested folders without repository wrapper or unrelated files',
    () async {
      final archive = await zip({
        'repo/addons/a/plugin.cfg': 'A',
        'repo/addons/b/code.gd': 'B',
        'repo/readme.md': 'README',
      });
      await Directory(p.join(project.path, 'addons')).create();
      final items = await inspectResourceArchive(archive);
      final count = await importResourceArchive(
        archive: archive,
        projectPath: project.path,
        targetRelativePath: 'addons',
        prefix: 'repo/addons',
        selected: {'repo/addons/a', 'repo/addons/b'},
        confirmedConflicts: {},
      );
      expect(count, 2);
      expect(items.length, 3);
      expect(
        await File(p.join(project.path, 'addons/a/plugin.cfg')).readAsString(),
        'A',
      );
      expect(
        await File(p.join(project.path, 'addons/b/code.gd')).readAsString(),
        'B',
      );
      expect(await File(p.join(project.path, 'readme.md')).exists(), false);
      expect(
        project.listSync().where(
          (entry) => p.basename(entry.path).startsWith('.file_kit-import-'),
        ),
        isEmpty,
      );
    },
  );

  test(
    'overwrite requires exact confirmation and preserves unrelated project files',
    () async {
      final archive = await zip({'addons/tool.gd': 'new'});
      await Directory(p.join(project.path, 'addons')).create();
      final old = await File(
        p.join(project.path, 'addons/tool.gd'),
      ).writeAsString('old');
      final paths = selectedArchivePaths(
        await inspectResourceArchive(archive),
        '',
        {'addons'},
      );
      expect(
        await resourceImportConflicts(
          projectPath: project.path,
          targetRelativePath: '',
          paths: paths,
        ),
        ['addons/tool.gd'],
      );
      Future<int> run(Set<String> conflicts) => importResourceArchive(
        archive: archive,
        projectPath: project.path,
        targetRelativePath: '',
        prefix: '',
        selected: {'addons'},
        confirmedConflicts: conflicts,
      );
      await expectLater(run({}), throwsA(isA<FileSystemException>()));
      expect(await old.readAsString(), 'old');
      await run({'addons/tool.gd'});
      expect(await old.readAsString(), 'new');
      expect(await File(p.join(project.path, 'project.godot')).exists(), true);
    },
  );

  test(
    'rejects traversal, Windows aliases, case collisions and ZIP symlinks',
    () async {
      for (final path in [
        '../outside',
        '/absolute',
        r'C:\Windows\x',
        'addons/../x',
        'NUL.txt',
        'a:b',
        'trailing./file',
        'bad\u0000name',
      ]) {
        expect(() => safeZipPath(path), throwsFormatException, reason: path);
      }
      final aliases = await zip({
        'Addons/file.gd': 'one',
        'addons/other.gd': 'two',
      });
      await expectLater(inspectResourceArchive(aliases), throwsFormatException);
      final linked = ArchiveFile.string('link', '../outside')..mode = 0xa1ff;
      final archive = await zip({'ok.gd': 'ok'}, extra: linked);
      await expectLater(inspectResourceArchive(archive), throwsFormatException);
    },
  );

  test('refuses symlink destination and file-directory replacement', () async {
    final outside = await Directory(p.join(fixture.path, 'outside')).create();
    await Link(p.join(project.path, 'addons')).create(outside.path);
    final archive = await zip({'tool.gd': 'bad'});
    await expectLater(
      importResourceArchive(
        archive: archive,
        projectPath: project.path,
        targetRelativePath: 'addons',
        prefix: '',
        selected: {'tool.gd'},
        confirmedConflicts: {},
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(outside.listSync(), isEmpty);
    await Directory(p.join(project.path, 'tool.gd')).create();
    await expectLater(
      importResourceArchive(
        archive: archive,
        projectPath: project.path,
        targetRelativePath: '',
        prefix: '',
        selected: {'tool.gd'},
        confirmedConflicts: {'tool.gd'},
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(Directory(p.join(project.path, 'tool.gd')).existsSync(), true);
  });

  test('CRC mismatch leaves original files unchanged', () async {
    final archive = await zip({'tool.gd': 'replacement'});
    final bytes = await archive.readAsBytes();
    // Change only the central directory CRC; extraction must independently verify it.
    for (var i = 0; i < bytes.length - 20; i++) {
      if (bytes[i] == 0x50 &&
          bytes[i + 1] == 0x4b &&
          bytes[i + 2] == 1 &&
          bytes[i + 3] == 2) {
        bytes[i + 16] ^= 0xff;
        break;
      }
    }
    await archive.writeAsBytes(bytes);
    // The lightweight browser can read this directory; download completion
    // must also validate every entry's decompressed bytes and CRC.
    expect(await inspectResourceArchive(archive), isNotEmpty);
    await expectLater(
      inspectResourceArchive(archive, verifyContents: true),
      throwsFormatException,
    );
    final original = await File(
      p.join(project.path, 'tool.gd'),
    ).writeAsString('original');
    await expectLater(
      importResourceArchive(
        archive: archive,
        projectPath: project.path,
        targetRelativePath: '',
        prefix: '',
        selected: {'tool.gd'},
        confirmedConflicts: {'tool.gd'},
      ),
      throwsFormatException,
    );
    expect(await original.readAsString(), 'original');
  });

  test('selected prefixes cannot escape the currently browsed folder', () {
    expect(
      () =>
          selectedArchivePaths([const ZipItem('a/x.gd', false, 2)], 'a', {'a'}),
      throwsFormatException,
    );
    expect(
      selectedArchivePaths(
        [const ZipItem('a/x.gd', false, 2)],
        'a',
        {'a/x.gd'},
      ),
      {'a/x.gd': 'x.gd'},
    );
  });
}
