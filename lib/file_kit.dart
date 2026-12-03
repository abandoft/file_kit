/// Pick and save files on native platforms and the web.
/// Native builds also expose workspaces and ZIP archives. Web builds expose
/// browser File and Blob interop.
///
/// {@category guide-zh}
/// {@category changelog-zh}
library;

export 'src/errors.dart';
export 'src/picker.dart'
    show
        openFile,
        openFiles,
        getDirectoryPath,
        getDirectoryPaths,
        getSaveLocation;
export 'src/platform_exports.dart'
    if (dart.library.io) 'src/native_exports.dart'
    if (dart.library.js_interop) 'src/web_exports.dart';
export 'src/types.dart';
