# File Kit

[English](https://github.com/abandoft/file_kit) · 中文文档

强大的商业级 Flutter 文件管理库：支持用系统选择器打开和保存文件、浏览本地工作区、从 ZIP 里挑选文件导入，把文件夹打包导出等特性。

## 文件和目录

### 打开文本文件

```dart
Future<String?> openNote() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: '文本', extensions: ['txt'], mimeTypes: ['text/plain']),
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

### 多选附件，读取名称和大小

`openFiles()` 在用户取消时返回空列表。文件提供方没有给出大小时，`bytes` 为 `null`。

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

### 预览大的文本

Android、iOS 和 OHOS 上用 `openFile(preferStreaming: true)` 打开大日志，可以直接读取原文件。下面的预览读满 20 行就停止，调用方看完后用 `dispose()` 释放文件。

```dart
Future<List<String>> previewLog(XFile file) {
  final text = utf8.decoder.bind(file.openRead());
  return text.transform(const LineSplitter()).take(20).toList();
}
```

### 保存文本文件

```dart
Future<void> saveNote(String text) async {
  final location = await getSaveLocation(suggestedName: 'note.txt');
  if (location == null) return;

  final file = XFile.fromData(utf8.encode(text), mimeType: 'text/plain');
  await file.saveTo(location.path);
}
```

移动端可能返回文档 URI，把 `location.path` 原样传给 `saveTo()` 即可。在浏览器里，`saveTo()` 会发起下载。

### 选择目录并列出内容

Android 返回文档树 URI，其他原生平台返回本地路径。`list()` 列出当前这一层的 `XFile` 和 `XDirectory`。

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

## 本地工作区和 ZIP

工作区可以用应用自己的目录，也可以用用户选中的可读写目录。Android 的文档树 URI 可以直接传给 `FileWorkspace`。

### 打开工作区浏览器

在按钮回调里打开文件管理窗口。用户可以浏览子目录、新建文件夹、导入或导出文件。

```dart
final path = await getDirectoryPath();
if (path == null) return;
final root = FileWorkspace(id: 'notes', name: '笔记', path: path);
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

### 在自己的界面里新建文件夹

沿用上面的 `session` 和 `root`。创建草稿目录后，重新读取根目录和它的直接子目录。

```dart
await session.createDirectory(root, parentRelativePath: '', name: 'drafts');
final folders = await session.listProjectDirectories(root, recursive: false);
```

要列出草稿文件，用 `session.listProjectFiles(root, relativePath: 'drafts')`。每个条目都能通过 `entry.resource.openRead()` 读取，包括 Android 文档树里的文件。

### 让用户勾选 ZIP 里的文件

`zip` 是本地 `File`。用户可以勾选文件或整个子目录，再选导入位置。窗口会提示有多少文件将被覆盖。

```dart
await showArchiveImport(context, session: session, archive: zip);
```

### 用代码导入 ZIP 中的模板

假设 ZIP 里有 `starter/templates/card.md`，希望它落在工作区的 `templates/card.md`。先查看哪些文件已存在。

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

用应用自己的 `confirmOverwrite` 窗口展示这些路径。用户同意覆盖时返回 `true`，取消时保留原文件。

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

### 把工作区导出为 ZIP

`relativePath: ''` 导出整个工作区，改成 `'drafts'` 就只导出草稿目录。ZIP 生成在独立的临时目录里，保存或取消后都可以清理。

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

## 平台说明

| 平台 | 使用提示 |
| --- | --- |
| Android | 一次选择一个目录，返回 `content://` URI。 |
| iOS 13+ | 所选目录的访问权限在当前应用进程内有效。 |
| HarmonyOS（OHOS） | 所选目录需允许应用通过本地路径访问。 |
| macOS 10.15+、Windows、Linux | 用 `getDirectoryPaths()` 可一次选择多个本地目录。 |
| Web | 点击按钮选文件或下载。目录选择返回 `null`（单选）或空列表（多选）。 |

### 配置 macOS 沙盒文件权限

打开应用 `macos/Runner/` 下的 `DebugProfile.entitlements` 和 `Release.entitlements`。按用途选择下面一项，在两个文件的 `<dict>` 中都将它设为布尔值 `true`，然后重新构建应用。

- 只读取用户选择的文件或目录，使用 `com.apple.security.files.user-selected.read-only`。
- 要保存到用户选择的位置，或在所选目录中新建、导入文件，使用 `com.apple.security.files.user-selected.read-write`。

### 读取 Apple 照片图库里的原文件

用 PhotoKit 标识符可以读取照片的文件名、原始字节或指定区间。读取图库时，在应用的 `Info.plist` 填写 `NSPhotoLibraryUsageDescription`。启用 Hardened Runtime 的 macOS 应用还需勾选 [Photos Library](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.photos-library)。

```dart
final photo = ScopedStorageXFile.photoKit(localIdentifier: assetId);
if (await photo.canRead()) {
  final header = await photo.openRead(0, 16).expand((bytes) => bytes).toList();
}
```

### 在浏览器中预览拖入的文件

在 Web 端，`WebXFile.fromBlob()` 可以直接接收浏览器的 `File` 或 `Blob`。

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

从 `cross_file` 0.4 迁移时，直接导入 `package:file_kit/file_kit.dart`。使用 `file_selector` 1.1 的旧代码可以导入 `package:file_kit/file_selector.dart`，保留 `file.name` 写法。

原代码若用 `getExtension` 或 `fromCreationParams`，可参考上面的 PhotoKit 和 Blob 示例。原生端用 `FileSystemXFile.fromFile(file)` 和 `FileSystemXDirectory.fromDirectory(dir)` 包装已有对象，通过 `.file` 和 `.directory` 取回。

自定义的 `FileSelectorPlatform` 或 `CrossFilePlatform` 后端需要单独迁移。第三方方法若要求 `cross_file` 的 `XFile`，调用时仍需传入该包的实例。
