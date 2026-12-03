# file_kit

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
| iOS 13+ | Access to a selected directory lasts for the current app process. |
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
