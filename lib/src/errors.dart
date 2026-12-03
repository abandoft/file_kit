import 'package:flutter/services.dart';

@Deprecated('Use FileKitException.')
typedef FileManageException = FileKitException;

@Deprecated('Use FileKitException.')
typedef FilerException = FileKitException;

/// A platform error that also identifies the file_kit operation.
class FileKitException implements PlatformException {
  const FileKitException(
    this.operation,
    this.code,
    this.message, {
    this.details,
    this.stacktrace,
  });
  final String operation;
  @override
  final String code;
  @override
  final String message;
  @override
  final Object? details;
  @override
  final String? stacktrace;

  factory FileKitException.platform(
    String operation,
    PlatformException error,
  ) => FileKitException(
    operation,
    error.code,
    error.message ?? 'File operation failed',
    details: error.details,
    stacktrace: error.stacktrace,
  );

  @override
  String toString() =>
      '$operation [$code]: $message${details == null ? '' : ' ($details)'}';
}
