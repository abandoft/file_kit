import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'errors.dart';
import 'file_web.dart';
import 'types.dart';

/// Opens a browser file input, translating its change, error or cancellation events.
Future<List<XFile>> open(Map<String, Object?> options, bool multiple) async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = multiple;
  final groups = options['groups'] as List;
  final accepts = <String>[];
  for (final raw in groups) {
    final group = raw as Map;
    final extensions = (group['extensions'] as List?)?.cast<String>() ?? [];
    final mimes = (group['mimeTypes'] as List?)?.cast<String>() ?? [];
    final wildcards = (group['webWildCards'] as List?)?.cast<String>() ?? [];
    if (extensions.isEmpty && mimes.isEmpty && wildcards.isEmpty) {
      if ((group['uniformTypeIdentifiers'] as List?)?.isNotEmpty == true) {
        throw ArgumentError(
          'Web filters require extensions, MIME types or webWildCards.',
        );
      }
      accepts.clear();
      break;
    }
    accepts.addAll([...extensions.map((e) => '.$e'), ...mimes, ...wildcards]);
  }
  input.accept = accepts.join(',');
  input.style.display = 'none';
  final completion = Completer<List<XFile>>();
  void finish(bool canceled) {
    if (completion.isCompleted) return;
    final result = <XFile>[];
    final files = input.files;
    if (!canceled && files != null) {
      for (var i = 0; i < files.length; i++) {
        final file = files.item(i)!;
        result.add(WebXFile.fromBlob(file));
      }
    }
    completion.complete(result);
  }

  final changed = ((web.Event _) => finish(false)).toJS;
  final canceled = ((web.Event _) => finish(true)).toJS;
  final failed = ((web.Event event) {
    if (completion.isCompleted) return;
    final message = event.isA<web.ErrorEvent>()
        ? (event as web.ErrorEvent).message
        : 'File selection failed';
    completion.completeError(
      FileKitException('openFiles', 'PICKER_ERROR', message),
    );
  }).toJS;
  input.addEventListener('error', failed);
  input.addEventListener('change', changed);
  input.addEventListener('cancel', canceled);
  try {
    web.document.body!.append(input);
    input.click();
    return await completion.future;
  } finally {
    input.removeEventListener('error', failed);
    input.removeEventListener('change', changed);
    input.removeEventListener('cancel', canceled);
    input.remove();
  }
}

/// Returns an empty selection because browsers do not expose native directory paths.
Future<List<String>> directories(
  Map<String, Object?> options,
  bool multiple,
) async => [];

/// Returns the suggested name for a later download, defaulting to `download`.
Future<FileSaveLocation?> saveLocation(
  Map<String, Object?> options,
  List<XTypeGroup> groups,
) async => FileSaveLocation(options['fileName'] as String? ?? 'download');
