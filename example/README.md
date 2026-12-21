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

The app shows additional actions when the device and host support them.

- **Remember folder** saves a system directory grant. Restart the app and tap **Browse saved folder**. **Release access** ends the current scope where applicable. **Forget folder** removes the saved grant.
- **Share demo in Files** creates a demo project. On Android, open the system picker and look under `file_kit_example` for **Demo project**. **Stop sharing demo** removes the entry. This example uses a temporary directory on Android. Use durable storage for real projects.
- On iOS, look in Files under **On My iPhone** or **On My iPad** for the app’s **File Kit Demo** folder. Both sharing keys are enabled in this example, so the entire Documents directory is visible.
- On supported OHOS devices, **Export to Downloads** writes a sample to the public app download directory.

For the web, use `flutter run -d chrome`.

For HarmonyOS, use `flutter_flutter`. With the SDK installed at `~/software/flutter_flutter`, run these commands from the example directory to build an unsigned HAP.

```sh
~/software/flutter_flutter/bin/flutter pub get
~/software/flutter_flutter/bin/flutter build hap --debug --no-codesign
```

Configure signing in DevEco Studio to run the example on a physical device.

See the package README for the APIs and platform-specific behavior. [Package README](../README.md)
