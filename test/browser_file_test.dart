@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_kit/file_kit.dart';
import 'package:file_kit/file_selector.dart' as selector;
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

@JS('document.querySelector')
external _Input? _querySelector(String selector);

extension type _Input(JSObject _) implements JSObject {
  external set files(JSObject files);
  external bool dispatchEvent(_Event event);
}

@JS('Event')
extension type _Event._(JSObject _) implements JSObject {
  external factory _Event(String type);
}

@JS('DataTransfer')
extension type _DataTransfer._(JSObject _) implements JSObject {
  external factory _DataTransfer();
  external _Items get items;
  external JSObject get files;
}

extension type _Items(JSObject _) implements JSObject {
  external void add(_File file);
}

@JS('File')
extension type _File._(JSObject _) implements JSObject {
  external factory _File(JSArray<JSAny> parts, String name);
}

void main() {
  test('memory files expose a usable browser preview until disposed', () async {
    final bytes = Uint8List.fromList([0, 128, 255]);
    final file = selector.XFile.fromData(
      bytes,
      path: 'preview.png',
      mimeType: 'image/png',
    );
    expect(file.name, isEmpty);
    final url = file.path;
    expect(url, startsWith('blob:'));
    expect(file.path, url);
    final response = await web.window.fetch(url.toJS).toDart;
    expect((await response.arrayBuffer().toDart).toDart.asUint8List(), bytes);
    bytes[0] = 99;
    expect(await file.readAsBytes(), [0, 128, 255]);
    expect((await file.asFileKitFile.getBlob()).type, 'image/png');
    await file.dispose();
    expect(await XFile(url).exists(), isFalse);
    expect((await selector.getSaveLocation())!.path, isEmpty);
  });

  test(
    'drop and clipboard files keep their browser metadata and object',
    () async {
      final blob = web.File(
        ['abc'.toJS].toJS,
        'draft.txt',
        web.FilePropertyBag(type: 'text/plain', lastModified: 12345),
      );
      final file = WebXFile.fromBlob(blob);
      expect(identical(await file.getBlob(), blob), isTrue);
      expect(await file.name(), 'draft.txt');
      expect(await file.length(), 3);
      expect((await file.lastModified())!.millisecondsSinceEpoch, 12345);
      expect(await file.openRead(1).expand((b) => b).toList(), [98, 99]);
      await file.dispose();
      final anonymous = WebXFile.fromBlob(web.Blob(['hello'.toJS].toJS));
      expect(await anonymous.name(), isNull);
      expect(await anonymous.readAsString(), 'hello');
      await anonymous.dispose();
    },
  );

  test('a Blob can be read and disposed without creating a URL', () async {
    final file = WebXFile.fromBlob(web.Blob(['hello'.toJS].toJS));
    expect(await file.exists(), isTrue);
    expect(await file.readAsString(), 'hello');
    await file.dispose();
    expect(await file.exists(), isFalse);
    expect(await file.canRead(), isFalse);
    expect(() => file.path, throwsStateError);
    await expectLater(file.readAsBytes(), throwsStateError);
  });

  test('a resolved external Blob remains readable until disposal', () async {
    final blob = web.Blob(['shared'.toJS].toJS);
    final url = web.URL.createObjectURL(blob);
    final file = ScopedStorageXFile(uri: url);
    try {
      final resolved = await file.getBlob();
      web.URL.revokeObjectURL(url);
      expect(await file.canRead(), isTrue);
      expect(identical(await file.getBlob(), resolved), isTrue);
      expect(await file.readAsString(), 'shared');
      expect(await ScopedStorageXFile(uri: url).exists(), isFalse);
      await file.dispose();
      expect(await file.exists(), isFalse);
    } finally {
      web.URL.revokeObjectURL(url);
    }
  });

  test(
    'a legacy path keeps the same URL when adapting an existing Blob',
    () async {
      final file = WebXFile.fromBlob(web.Blob(['shared'.toJS].toJS));
      final originalUrl = file.path;
      final legacy = selector.XFile.fromFileKitFile(file);
      expect(legacy.path, originalUrl);
      expect(await XFile(legacy.path).readAsString(), 'shared');
      await legacy.dispose();
      expect(await XFile(originalUrl).exists(), isFalse);
    },
  );

  test(
    'unsupported filters, DOM errors and cancellation finish independently',
    () async {
      await expectLater(
        openFile(
          acceptedTypeGroups: const [
            XTypeGroup(uniformTypeIdentifiers: ['public.image']),
          ],
        ),
        throwsArgumentError,
      );
      expect(_querySelector('input[type=file]'), isNull);
      final failed = openFiles();
      final check = expectLater(
        failed,
        throwsA(
          isA<FileKitException>().having(
            (error) => error.code,
            'code',
            'PICKER_ERROR',
          ),
        ),
      );
      _querySelector('input[type=file]')!.dispatchEvent(_Event('error'));
      await check;
      expect(_querySelector('input[type=file]'), isNull);
      final canceled = openFile();
      _querySelector('input[type=file]')!.dispatchEvent(_Event('cancel'));
      expect(await canceled, isNull);
      expect(_querySelector('input[type=file]'), isNull);
    },
  );

  test('only the picked file owns its object URL', () async {
    final selection = openFile();
    final input = _querySelector('input[type=file]')!;
    final transfer = _DataTransfer();
    transfer.items.add(_File(['hello'.toJS].toJS, 'notes.txt'));
    input.files = transfer.files;
    input.dispatchEvent(_Event('change'));
    final picked = (await selection)!;
    final borrowed = XFile.scopedStorage(uri: picked.uri);
    expect(await borrowed.name(), 'notes.txt');
    await borrowed.dispose();
    expect(await picked.readAsString(), 'hello');
    await picked.dispose();
    await picked.dispose();
    expect(await borrowed.exists(), isFalse);
  });

  test(
    'browser save locations carry the suggested download filename',
    () async {
      expect(
        (await getSaveLocation(suggestedName: 'my note.txt'))!.path,
        'my note.txt',
      );
      expect((await getSaveLocation())!.path, 'download');
    },
  );

  test('downloads keep the file name or use the requested save name', () async {
    final downloads = <(String, String)>[];
    final listener = ((web.Event event) {
      final element = event.target;
      if (element == null || !element.isA<web.HTMLAnchorElement>()) return;
      event.preventDefault();
      final anchor = element as web.HTMLAnchorElement;
      downloads.add((anchor.download, anchor.href));
    }).toJS;
    web.document.addEventListener('click', listener);
    final file = selector.XFile.fromData(
      Uint8List.fromList([42]),
      name: 'note.txt',
    );
    try {
      await file.saveTo((await selector.getSaveLocation())!.path);
      await file.saveTo(
        (await getSaveLocation(suggestedName: 'copy.txt'))!.path,
      );
      expect(downloads.map((d) => d.$1), ['note.txt', 'copy.txt']);
      for (final (_, url) in downloads) {
        final response = await web.window.fetch(url.toJS).toDart;
        expect((await response.arrayBuffer().toDart).toDart.asUint8List(), [
          42,
        ]);
      }
    } finally {
      web.document.removeEventListener('click', listener);
      await file.dispose();
    }
  });

  test('scoped web resources support the modern cross_file read API', () async {
    final file = ScopedStorageXFile(
      uri: 'data:text/plain,hello',
      name: 'hello.txt',
    );
    expect(await file.exists(), isTrue);
    expect(await file.name(), 'hello.txt');
    expect(await file.readAsString(), 'hello');
    await file.dispose();
    final directory = XDirectory.fileSystem(path: '/private');
    expect(await directory.exists(), isFalse);
    await expectLater(directory.list(), emitsError(isUnsupportedError));
  });

  test('browser file streams validate the requested byte range', () async {
    final file = XFile('data:application/octet-stream;base64,AQID');
    expect(await file.openRead(1, 3).expand((bytes) => bytes).toList(), [2, 3]);
    expect(await file.openRead(3, 3).isEmpty, isTrue);
    expect(await file.openRead(1, 16).expand((bytes) => bytes).toList(), [
      2,
      3,
    ]);
    expect(await file.openRead(8, 16).isEmpty, isTrue);
    for (final (start, end) in [(-1, 2), (2, 1)]) {
      await expectLater(
        file.openRead(start, end).drain<void>(),
        throwsRangeError,
      );
    }
  });
}
