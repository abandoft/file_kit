import 'package:flutter/services.dart';
import 'errors.dart';

/// Channel shared by the Flutter API and native file providers.
const fileKitChannel = MethodChannel('com.abandoft.file_kit');

/// Invokes [method] and preserves its name when translating a platform failure.
Future<T?> fileKitInvoke<T>(String method, Map<String, Object?> args) async {
  try {
    return await fileKitChannel.invokeMethod<T>(method, args);
  } on PlatformException catch (error, stack) {
    Error.throwWithStackTrace(FileKitException.platform(method, error), stack);
  }
}

/// Invokes a storage feature with no fallback on unsupported platforms.
Future<T?> invokeStorageMethod<T>(
  String method,
  Map<String, Object?> args,
) async {
  try {
    return await fileKitInvoke<T>(method, args);
  } on MissingPluginException {
    throw FileKitException(
      method,
      'UNSUPPORTED',
      'Operation unavailable on this platform.',
    );
  }
}
