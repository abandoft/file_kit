/// Browsers lack the native folder services.
const capabilities = <String, bool>{};

/// The browser cannot publish local directories.
Future<bool> isDirectory(String path) async => false;

/// There is no system folder viewer in a browser.
Future<bool> openDirectory(String path) async => false;
