/// Browsers lack the native folder services.
const capabilities = <String, bool>{};

/// There is no system folder viewer in a browser.
Future<bool> openDirectory(String path) async => false;
