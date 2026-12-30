# File Kit

English · [中文文档](https://github.com/abandoft/file_kit/blob/main/README-ZH.md)

A production-grade file management library for Flutter. Open and save files with the system picker, browse local workspaces, import selected files from a ZIP, or export a folder as a ZIP.

## Files and directories

### Open a text file

```dart
Future<String?> openNote() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Text', extensions: ['txt'], mimeTypes: ['text/plain']),
    ],
  );
  if (file == null) return null;
  try {
    return await file.readAsString();
  } finally {
    await file.dispose();
  }
}
```

### Pick attachments and read their names and sizes

`openFiles()` returns an empty list if the user cancels. A file provider can leave the size unknown, in which case `bytes` is `null`.

```dart
typedef Attachment = ({String? name, int? bytes});

Future<List<Attachment>> pickAttachments() async {
  final files = await openFiles();
  try {
    return [
      for (final file in files)
        (name: await file.name(), bytes: await file.length()),
    ];
  } finally {
    await Future.wait(files.map((file) => file.dispose()));
  }
}
```

### Preview a large text file

On Android, iOS and OHOS, use `openFile(preferStreaming: true)` to read directly from a large log file. This preview stops after 20 lines. The caller releases the file with `dispose()` when done.

```dart
Future<List<String>> previewLog(XFile file) {
  final text = utf8.decoder.bind(file.openRead());
  return text.transform(const LineSplitter()).take(20).toList();
}
```

### Save a text file

```dart
Future<void> saveNote(String text) async {
  final location = await getSaveLocation(suggestedName: 'note.txt');
  if (location == null) return;

  final file = XFile.fromData(utf8.encode(text), mimeType: 'text/plain');
  await file.saveTo(location.path);
}
```

Pass `location.path` directly to `saveTo()`, even when a mobile picker returns a document URI. In a browser, `saveTo()` starts a download.

### Pick a directory and list its contents

Android returns a document tree URI. Other native platforms return a local path. Each immediate child from `list()` is an `XFile` or an `XDirectory`.

```dart
Future<List<XEntity>> pickDirectoryEntries() async {
  final path = await getDirectoryPath();
  if (path == null) return [];

  final directory = path.startsWith('content://')
      ? XDirectory.scopedStorage(uri: path)
      : XDirectory.fileSystem(path: path);
  return directory.list().toList();
}
```

## Workspaces in system file managers

Starting with 1.0.2, query `FileKit.getStorageCapabilities()` for the device and host configuration. Installing the plugin alone shares no files.

### Reopen a folder after restarting the app

```dart
Future<FileWorkspace?> openProject({bool choose = false}) async {
  final caps = await FileKit.getStorageCapabilities();
  if (!caps.canPersistDirectory) return null;
  const key = 'project-a';
  final path = choose
      ? await FileKit.pickPersistentDirectory(key: key)
      : await FileKit.restoreDirectoryAccess(key: key);
  if (path == null) return null;
  return FileWorkspace(id: key, name: 'Project A', path: path);
}
```

Pass `choose: true` on a user action. Cancellation preserves the old selection. Cancellation and unknown keys return `null`. Handle `FileKitException` for revoked access, offline folders or unavailable features. Request `writable: false` if reading is sufficient.

- `releaseDirectoryAccess(key: ...)` ends the active Apple or OHOS access and retains the saved permission. Android grants stay active until revoked.
- `revokeDirectoryAccess(key: ...)` forgets a key and releases the associated plugin-owned access without deleting files. Use a different key per project.
- `openInFileManager(path)` returns `false` when no folder viewer can be launched. Use a shared path or accessible document directory URI on Android, a public document directory on OHOS, or a local desktop path. iOS does not offer a general folder launcher.

### Android local project sharing

Add the provider inside `<application>` in the host’s `android/app/src/main/AndroidManifest.xml`. Keep the system permission and the application ID suffix. The entry uses the host label and icon.

```xml
<provider
    android:name="com.abandoft.file_kit.FileKitDocumentsProvider"
    android:authorities="${applicationId}.file_kit.documents"
    android:exported="true"
    android:permission="android.permission.MANAGE_DOCUMENTS"
    android:grantUriPermissions="true">
    <intent-filter>
        <action android:name="android.content.action.DOCUMENTS_PROVIDER" />
    </intent-filter>
</provider>
```

```dart
if ((await FileKit.getStorageCapabilities()).canShareWorkspaces) {
  await FileKit.setSharedWorkspaces([
    FileWorkspace(id: 'a', name: 'Project A', path: projectDirectory.path),
  ], readOnly: true);
}
```

Each call replaces the entire list. Use existing, distinct local directories that do not contain one another. Validation failures leave the old list intact. Start with read-only access. The default allows creating, editing, renaming and deleting items inside each workspace. The workspace root itself is protected. Coordinate external changes with open documents and keep private data outside these directories.

Use `await FileKit.syncSharedWorkspaces(projects)` to refresh shares from a local project list. It skips missing folders, files and symbolic links, and adds numbers such as ` (2)` to duplicate names. An empty result clears all shares. The call returns `false` if sharing is unavailable. Both methods process updates in order.

When picking or restoring a writable Android directory, the plugin checks whether the provider allows new files. Pass `writable: false` if you only need to read assets.

Use `getSharedWorkspaces()` to inspect registrations and `setSharedWorkspaces([])` to clear them. The native provider can serve files before Flutter starts. Look for the app in the system picker and [SAF-compatible file managers](https://developer.android.com/guide/topics/providers/create-document-provider). A selected `content://` tree works in `FileWorkspace`. Publishing a root or passing it to a filesystem-only engine requires a real local path.

### iOS Files and macOS bookmarks

Add both booleans to the top-level dictionary in the host’s `ios/Runner/Info.plist`. Files exposes the entire Documents directory.

```xml
<key>UIFileSharingEnabled</key>
<true/>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

Read `caps.sharedDocumentsPath` to find the directory. It is `null` when sharing is disabled. Put public projects in subfolders and keep internal data in Application Support. Migration stays under host control. The plugin saves bookmarks for [user-selected folders](https://developer.apple.com/documentation/uikit/providing-access-to-directories). Sandboxed macOS apps also need `com.apple.security.files.bookmarks.app-scope` and the relevant user-selected file entitlement in both configurations.

For absolute paths previously saved by your app, use `FileKit.rebaseIosDocumentPath(oldPath, currentRoot: projectsDir)` to locate the same item after a container change. Pass the current path to the projects folder under Documents. The method returns `null` for unrelated paths. Verify that the item exists before updating your records.

### Sharing an application folder with the HarmonyOS file manager

With file_kit 1.0.3 on HarmonyOS 26.0.0+ phones and tablets, use [the host sharing profile](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/share-app-file-configuration/) to expose a projects folder. The app and the system work on the same files. Uninstalling the app removes its files, so keep separate backups of important projects.

1. Create `ohos/entry/src/main/resources/base/profile/share_files.json` with a dedicated folder.

```json
{
  "share_files": {
    "scopes": [
      { "path": "/el2/base/files/projects", "permission": "r+w" }
    ],
    "sharingOSPath": "/el2/base/files/projects",
    "sharingOSSubpath": "",
    "sharingOSPermission": "r+w"
  }
}
```

2. In `ohos/entry/src/main/module.json5`, set `module.shareFiles` to `"$profile:share_files"`. Append `{ "name": "com.abandoft.file_kit.share_files", "resource": "$profile:share_files" }` to the launching UIAbility's `metadata` array. The OS uses the module setting. The plugin reads the same profile through the ability metadata. See the [example](example/ohos/entry/src/main/module.json5).
3. Call `FileKit.getStorageCapabilities()`. Here `sharedDocumentsPath` points to the application's `filesDir/projects`. Use `Directory(path).create(recursive: true)` to create it on first use. Setting `sharingOSPermission` to `r` limits the system to reading and sets `sharedDocumentsReadOnly` to true.

The plugin resolves declarations under `/el2/base/files`. The path is null on unsupported devices, with missing metadata or when the profile cannot be resolved. Visibility depends on the system file manager. Configuring `shareFiles` also restricts other file shares, so retain any additional scopes the host needs.

### OHOS public folders and cloud disk roots

For persistent permissions add `{"name":"ohos.permission.FILE_ACCESS_PERSIST"}` to `module.requestPermissions` in the host’s `ohos/entry/src/main/module.json5`. Folder selection needs the system’s `FolderSelection` capability. Check `canPickDirectory` and `canPersistDirectory` at runtime.

- If `canRequestDownloadDirectory` is true, `FileKit.requestDownloadDirectory()` returns a public download directory URI. Pass `preferLocalPath: true` to require a writable local path. Use it for exports and avoid sensitive data. The regular save picker can also export a ZIP.
- Use `OhosCloudDisk.registerSyncFolder(path: path, displayNameResId: resourceId)` only when `canManageCloudDisk` is true and the host has directory access. Supply a host string resource ID. Use `getSyncFolders`, `activateSyncFolder`, `deactivateSyncFolder` and `updateCustomAlias` to manage roots. The host implements data synchronization. [Huawei’s guide](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/clouddisk-guidelines) documents that `unregisterSyncFolder` clears placeholders. Preserve data before unregistering.

## Local workspaces and ZIP files

A workspace can use the app's own directory or a directory the user selects for reading and writing. On Android, pass the selected document tree URI directly to `FileWorkspace`.

### Open the workspace browser

Open the dialog from a button callback. Users can browse subdirectories, create folders, and import or export files.

```dart
final path = await getDirectoryPath();
if (path == null) return;
final root = FileWorkspace(id: 'notes', name: 'Notes', path: path);
final session = FileManagerSession(roots: [root]);

await showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (context) => FileManagerDialog(
    session: session,
    project: root,
    strings: FileManagerStrings.localized(context),
  ),
);
```

### Create a folder from your own UI

Use the same `session` and `root` to add a drafts folder, then reload the root and its immediate subdirectories.

```dart
await session.createDirectory(root, parentRelativePath: '', name: 'drafts');
final folders = await session.listProjectDirectories(root, recursive: false);
```

Use `session.listProjectFiles(root, relativePath: 'drafts')` to list draft files. Read each one with `entry.resource.openRead()`, including files in Android document trees.

### Let users choose what to import from a ZIP

Pass a local `File` as `zip`. Users can select files or whole folders and choose a destination. The dialog shows how many files they would overwrite.

```dart
await showArchiveImport(context, session: session, archive: zip);
```

### Import templates from a ZIP in code

Suppose `starter/templates/card.md` in the ZIP should become `templates/card.md` in the workspace. First check which destination files already exist.

```dart
const prefix = 'starter';
const selected = {'starter/templates'};
final items = await inspectResourceArchive(zip);
final conflicts = await resourceImportConflicts(
  projectPath: root.path,
  targetRelativePath: '',
  paths: selectedArchivePaths(items, prefix, selected),
);
```

Show those paths in your app's `confirmOverwrite` dialog. Return `true` if the user agrees to overwrite them. Canceling keeps the existing files.

```dart
if (conflicts.isNotEmpty && !await confirmOverwrite(conflicts)) return;

await importResourceArchive(
  archive: zip,
  projectPath: root.path,
  targetRelativePath: '',
  prefix: prefix,
  selected: selected,
  confirmedConflicts: conflicts.toSet(),
);
```

### Export the workspace as a ZIP

Use `relativePath: ''` for the whole workspace or `'drafts'` for just that folder. The archive has its own temporary directory, which you can remove after the user saves or cancels.

```dart
final zip = await session.createProjectDirectoryArchive(root, relativePath: '');
try {
  final location = await getSaveLocation(suggestedName: 'notes.zip');
  if (location != null) await XFile(zip.path).saveTo(location.path);
} finally {
  await zip.delete();
  await zip.parent.delete();
}
```

## Platform notes

| Platform | When using the picker |
| --- | --- |
| Android | The picker returns a `content://` URI for one directory at a time. |
| iOS 13+ | Ordinary directory picks last for the current process. Use `pickPersistentDirectory` for a bookmark. |
| HarmonyOS (OHOS) | The document provider must allow the app to access a selected directory by its local path. |
| macOS 10.15+, Windows and Linux | Use `getDirectoryPaths()` to pick several local directories at once. |
| Web | Pick or download files from a user gesture. Directory pickers return `null` (single) or an empty list (multiple). |

### Configure macOS sandbox file access

In your app's `macos/Runner/` directory, open `DebugProfile.entitlements` and `Release.entitlements`. Choose one of the following keys, set it to the Boolean value `true` in the `<dict>` of both files, and rebuild the app.

- To read files or directories the user selects, use `com.apple.security.files.user-selected.read-only`.
- To save to a location the user selects, or create or import files in a selected directory, use `com.apple.security.files.user-selected.read-write`.

### Read an original file from Apple Photos

Use a PhotoKit asset identifier to read the filename, original bytes or a byte range. For Photos access, add `NSPhotoLibraryUsageDescription` to your app's `Info.plist`. In macOS apps with Hardened Runtime enabled, also select [Photos Library](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.photos-library).

```dart
final photo = ScopedStorageXFile.photoKit(localIdentifier: assetId);
if (await photo.canRead()) {
  final header = await photo.openRead(0, 16).expand((bytes) => bytes).toList();
}
```

### Preview a dropped file in the browser

On the web, `WebXFile.fromBlob()` accepts a browser `File` or `Blob` directly.

```dart
import 'dart:js_interop';
import 'package:file_kit/file_kit.dart';
import 'package:web/web.dart' as web;

Future<void> preview(web.File dropped, web.HTMLImageElement image) async {
  final file = WebXFile.fromBlob(dropped);
  try {
    image.src = file.path;
    await image.decode().toDart;
  } finally {
    await file.dispose();
  }
}
```

When migrating from `cross_file` 0.4, import `package:file_kit/file_kit.dart`. For `file_selector` 1.1 code that uses the `file.name` getter, import `package:file_kit/file_selector.dart`.

For code using `getExtension` or `fromCreationParams`, see the PhotoKit and Blob examples above. On native platforms, wrap an existing handle with `FileSystemXFile.fromFile(file)` or `FileSystemXDirectory.fromDirectory(dir)` and retrieve it with `.file` or `.directory`.

Custom `FileSelectorPlatform` or `CrossFilePlatform` backends need a separate migration. Third-party methods that require the `XFile` from `cross_file` still need an instance from that package.
