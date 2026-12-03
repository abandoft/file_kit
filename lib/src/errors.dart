import 'package:flutter/services.dart';

/// Legacy name for [FileKitException] from the file_manage package.
@Deprecated('Use FileKitException.')
typedef FileManageException = FileKitException;

/// Legacy name for [FileKitException] from the filer package.
@Deprecated('Use FileKitException.')
typedef FilerException = FileKitException;

/// A platform error that also identifies the file_kit operation.
class FileKitException implements PlatformException {
  /// Describes a failed [operation] with a platform [code] and readable [message].
  const FileKitException(
    this.operation,
    this.code,
    this.message, {
    this.details,
    this.stacktrace,
  });

  /// The operation that failed, such as `openFiles` or `listDirectory`.
  final String operation;

  /// The platform error identifier, suitable for branching on a specific failure.
  @override
  final String code;

  /// A human-readable explanation supplied by the backend.
  @override
  final String message;

  /// Additional platform data when the backend includes it.
  @override
  final Object? details;

  /// The native stack trace supplied by the backend, when available.
  @override
  final String? stacktrace;

  /// Associates [error] with [operation], retaining its code, details and trace.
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

  /// Formats the operation, error code, message and any details for logging.
  @override
  String toString() =>
      '$operation [$code]: $message${details == null ? '' : ' ($details)'}';
}
