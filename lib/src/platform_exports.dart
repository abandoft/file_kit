// Static analysis can run without a target platform. Expose both sets of
// declarations for code completion, including in platform-specific source files.
export 'native_exports.dart';
export 'web_exports.dart';
