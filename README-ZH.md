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

## 把工作区接入系统文件管理器

从 1.0.2 起，先调用 `FileKit.getStorageCapabilities()`。结果同时反映设备能力和宿主配置。插件默认不公开任何目录。

### 重启后继续使用用户选中的目录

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

在用户主动选择时传 `choose: true`。取消选择保留原授权，取消和没有已保存的键都返回 `null`。授权被撤销、目录离线或平台不支持时会抛出 `FileKitException`，可提示重试或重新选择。只需读取时传 `writable: false`。

- `releaseDirectoryAccess(key: ...)` 结束 Apple 或鸿蒙当前的访问，保留授权记录。Android 的持久授权持续到撤销。
- `revokeDirectoryAccess(key: ...)` 移除插件保存的记录并释放对应授权，保留磁盘文件。各项目使用独立的键。
- `openInFileManager(path)` 请求打开目录，无法启动时返回 `false`。Android 接受共享路径或可读的文档目录 URI，鸿蒙接受公共文档目录，桌面端接受本地路径。iOS 没有通用目录跳转接口。

### Android 共享本地项目

将提供程序加入宿主的 `android/app/src/main/AndroidManifest.xml` 的 `<application>`，保留系统访问权限和应用 ID 后缀。入口使用宿主的图标和名称。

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

每次提交完整清单。共享目录必须已存在，不能重复或相互嵌套。校验失败时，原清单保持不变。建议先以只读模式测试。默认读写模式允许增删、改名和修改项目内的文件与子目录，工作区根目录本身不能被改名或删除。文件直接在原位置读写，应用需要处理外部修改。请将密钥和数据库放在共享目录之外。

如果清单来自本地项目列表，可用 `await FileKit.syncSharedWorkspaces(projects)` 一次刷新。它会跳过已删除的目录、普通文件和符号链接，给重名项目加上 ` (2)` 等序号。剩余列表为空时会撤销全部共享。未配置共享入口时返回 `false`。两种更新方式都按调用顺序执行。

选择或恢复可写的 Android 目录时，插件会检查文件提供方是否允许创建文件。只需读取素材时可传 `writable: false`。

`getSharedWorkspaces()` 读取已登记的项目，`setSharedWorkspaces([])` 撤销全部共享。原生提供程序可独立于 Flutter 页面工作。系统选择器和支持 [SAF](https://developer.android.com/guide/topics/providers/create-document-provider) 的文件管理器可以显示该入口。通过选择器得到的 `content://` 树 URI 可交给 `FileWorkspace` 浏览，但不能直接当作本地路径发布或交给只接受文件路径的引擎。

### iOS 文件与 macOS 书签

在宿主的 `ios/Runner/Info.plist` 顶层字典加入两个布尔值。系统“文件”会展示应用的整个 Documents 目录。

```xml
<key>UIFileSharingEnabled</key>
<true/>
<key>LSSupportsOpeningDocumentsInPlace</key>
<true/>
```

用 `caps.sharedDocumentsPath` 定位目录，未启用时为 `null`。把准备公开的项目放在它的子目录，内部数据放在 Application Support。插件不会自动移动已有文件。对于[用户另选的目录](https://developer.apple.com/documentation/uikit/providing-access-to-directories)，插件保存书签。macOS 沙盒还需在两份 entitlements 中启用 `com.apple.security.files.bookmarks.app-scope` 和相应的用户文件权限。

如果旧版本保存了应用自己文档的绝对路径，更新后可用 `FileKit.rebaseIosDocumentPath(oldPath, currentRoot: projectsDir)` 换算当前容器内的路径。`projectsDir` 是本次启动时定位的文档子目录。目录不匹配时返回 `null`。写回记录前请确认文件仍然存在。

### 鸿蒙系统文件管理器中的应用目录

从 1.0.3 起，鸿蒙 26.0.0 及以上的手机和平板可以使用[应用共享目录配置](https://developer.huawei.com/consumer/cn/doc/harmonyOS-guides/share-app-file-configuration/)，让系统直接访问应用内的项目。应用和文件管理器读写同一份文件。文件仍随应用卸载而移除，重要项目请另行备份。

1. 创建 `ohos/entry/src/main/resources/base/profile/share_files.json`，仅共享准备给用户访问的目录。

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

2. 在 `ohos/entry/src/main/module.json5` 的 `module` 中加入 `"shareFiles": "$profile:share_files"`。同时在启动 UIAbility 的 `metadata` 数组中加入 `{ "name": "com.abandoft.file_kit.share_files", "resource": "$profile:share_files" }`。系统使用第一处声明，插件通过第二处读取同一个配置。完整写法见[示例](example/ohos/entry/src/main/module.json5)。
3. 调用 `FileKit.getStorageCapabilities()`。上例的 `sharedDocumentsPath` 指向应用级 `filesDir/projects`，首次使用可通过 `Directory(path).create(recursive: true)` 创建。若只允许系统读取，请将 `sharingOSPermission` 改为 `r`，此时 `sharedDocumentsReadOnly` 为真。

插件只解析 `/el2/base/files` 下的声明。系统版本较低、设备类型不匹配、缺少元数据或无法解析时，路径为 `null`。实际入口由系统文件管理器决定。配置 `shareFiles` 也会限制其他应用文件分享，请保留仍需分享的 `scopes`。

### 鸿蒙公共目录与网盘同步根

在宿主的 `ohos/entry/src/main/module.json5` 的 `module.requestPermissions` 中加入 `{"name":"ohos.permission.FILE_ACCESS_PERSIST"}` 才能持久授权。手机和平板的文件夹选择需要系统提供 `FolderSelection`，以实际设备报告的 `canPickDirectory` 和 `canPersistDirectory` 为准。

- 若 `canRequestDownloadDirectory` 为真，`FileKit.requestDownloadDirectory()` 返回公共下载子目录 URI。传 `preferLocalPath: true` 可要求可写的本地路径。该目录用于导出，避免存放私有项目和敏感数据。也可以使用普通保存选择器导出 ZIP。
- 仅在 `canManageCloudDisk` 为真且宿主已获得目录授权时使用 `OhosCloudDisk.registerSyncFolder(path: path, displayNameResId: resourceId)`。资源 ID 由宿主提供。可调用 `getSyncFolders`、`activateSyncFolder`、`deactivateSyncFolder` 和 `updateCustomAlias`。插件负责系统入口，云端同步由宿主实现。按[华为的同步根指南](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/clouddisk-guidelines)，`unregisterSyncFolder` 会清除占位符，注销前请确认数据已保存。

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
| iOS 13+ | 普通目录选择的权限在当前应用进程内有效。使用 `pickPersistentDirectory` 可保存书签。 |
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
