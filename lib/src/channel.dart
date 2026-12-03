import 'package:flutter/services.dart';
import 'errors.dart';

/// Channel shared by the Flutter API and native file providers.
const fileKitChannel = MethodChannel('com.abandoft.file_kit');

/// Invokes [method] and preserves its name when translating a platform failure.
Future<T?> fileKitInvoke<T>(String method, Map<String, Object?> args) async {
  try {
    return await fileKitChannel.invokeMethod<T>(method, args);
  } on PlatformException catch (error, stack) {
    Error.throwWithStackTrace(
      FileKitException.platform(method, error),
      stack,
    );
  }
}
