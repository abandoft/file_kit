import 'package:flutter/services.dart';
import 'errors.dart';

const fileKitChannel = MethodChannel('com.abandoft.file_kit');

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
