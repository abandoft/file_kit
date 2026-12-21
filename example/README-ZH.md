# file_kit 示例

[English](README.md) · 中文文档

在示例目录运行。将 `macos` 换成 `flutter devices` 列出的设备 ID 即可切换平台。

```sh
flutter pub get
flutter run -d macos
```

- **Open files** 打开系统选择器，显示选中文件的名称和字节数，随后释放临时副本。
- **Export file** 把一行文本保存为 `test.txt`。在浏览器中会触发下载。
- **Workspace / ZIP import** 在原生平台打开一个临时工作区，里面有一个 `hello.txt`。可以在这里新建目录、导入 ZIP 或导出目录，然后重新打开导出的文件核对内容。每次打开对话框都会创建新的示例工作区。

示例会根据设备和宿主能力显示更多按钮。

- **Remember folder** 选择并记住目录，重启后可用 **Browse saved folder** 继续浏览。**Release access** 在支持的平台结束当前访问。**Forget folder** 移除授权记录。
- **Share demo in Files** 创建示例项目。Android 在系统选择器中打开 `file_kit_example`，可看到 **Demo project**。**Stop sharing demo** 移除入口。Android 示例使用临时目录，真实项目应放在持久存储中。
- iOS 的“文件”应用中，在“我的 iPhone”或“我的 iPad”下打开示例应用的 **File Kit Demo** 目录。示例启用了两个共享键，整个 Documents 目录都会显示。
- 支持的鸿蒙设备可用 **Export to Downloads** 把测试文件写入应用的公共下载子目录。

Web 使用 `flutter run -d chrome`。

HarmonyOS 使用 `flutter_flutter`。假设 SDK 安装在 `~/software/flutter_flutter`，在示例目录构建未签名 HAP 可以运行以下命令。

```sh
~/software/flutter_flutter/bin/flutter pub get
~/software/flutter_flutter/bin/flutter build hap --debug --no-codesign
```

真机运行时，在 DevEco Studio 中为示例配置签名。

接口和平台差异见[插件 README](../README-ZH.md)。
