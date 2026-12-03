# file_kit example

English · [中文文档](README-ZH.md)

From the example directory, run the app on macOS or replace `macos` with a device ID from `flutter devices`.

```sh
flutter pub get
flutter run -d macos
```

- **Open files** opens the system picker, displays each selected file's name and size in bytes, then releases the temporary copies.
- **Export file** saves a line of text as `test.txt`. On the web it starts a browser download.
- **Workspace / ZIP import** opens a temporary workspace on native platforms, with a `hello.txt` file to start with. Create a directory, import a ZIP or export a folder and reopen the archive to check its contents. Each visit to the dialog starts a new workspace.

For the web, use `flutter run -d chrome`.

For HarmonyOS, use `flutter_flutter`. With the SDK installed at `~/software/flutter_flutter`, run these commands from the example directory to build an unsigned HAP.

```sh
~/software/flutter_flutter/bin/flutter pub get
~/software/flutter_flutter/bin/flutter build hap --debug --no-codesign
```

Configure signing in DevEco Studio to run the example on a physical device.

See the package README for the APIs and platform-specific behavior. [Package README](../README.md)
