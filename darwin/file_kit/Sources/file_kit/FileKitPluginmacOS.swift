#if os(macOS)
import Cocoa
import FlutterMacOS
import UniformTypeIdentifiers

public final class FileKitPlugin: NSObject, FlutterPlugin {
  private let registrar: FlutterPluginRegistrar
  private var busy = false
  private var grants = Set<URL>()
  private let resources = AppleFileAccess()
  private init(registrar: FlutterPluginRegistrar) { self.registrar = registrar }
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "com.abandoft.file_kit", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(FileKitPlugin(registrar: registrar), channel: channel)
  }
  deinit { for url in grants { url.stopAccessingSecurityScopedResource() } }
  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    if resources.handle(call.method, args, result, selectedURLs: grants) { return }
    if call.method == "releasePickedFiles" {
      for path in args["paths"] as? [String] ?? [] { resources.releasePicked(path) }
      result(nil); return
    }
    if call.method == "replacementDirectory" {
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "ARGUMENT", message: "Missing save destination.", details: nil)); return
      }
      do {
        let directory = try FileManager.default.url(for: .itemReplacementDirectory,
          in: .userDomainMask, appropriateFor: URL(fileURLWithPath: path), create: true)
        result(directory.path)
      } catch {
        result(FlutterError(code: "FILE_PREPARE", message: error.localizedDescription, details: nil))
      }
      return
    }
    guard ["openFiles", "getDirectoryPaths", "getSaveLocation"].contains(call.method) else {
      result(FlutterMethodNotImplemented); return
    }
    guard !busy else { result(FlutterError(code: "BUSY", message: "Another file dialog is open.", details: nil)); return }
    busy = true
    let save = call.method == "getSaveLocation"
    let directories = call.method == "getDirectoryPaths"
    let panel: NSSavePanel = save ? NSSavePanel() : NSOpenPanel()
    if let create = args["canCreateDirectories"] as? Bool { panel.canCreateDirectories = create }
    if let initial = args["initialDirectory"] as? String { panel.directoryURL = URL(fileURLWithPath: initial) }
    if let name = args["fileName"] as? String { panel.nameFieldStringValue = name }
    if let prompt = args["confirmButtonText"] as? String { panel.prompt = prompt }
    if let open = panel as? NSOpenPanel {
      open.canChooseFiles = !directories; open.canChooseDirectories = directories
      open.allowsMultipleSelection = args["multiple"] as? Bool ?? false
    }
    if !directories {
      let identifiers = fileTypeIdentifiers(args)
      if !identifiers.isEmpty {
        if #available(macOS 11, *) {
          let types = identifiers.compactMap { UTType($0) }
          if !types.isEmpty { panel.allowedContentTypes = types }
        }
        else { panel.allowedFileTypes = identifiers }
      }
    }
    let complete: (NSApplication.ModalResponse) -> Void = { [self] response in
      busy = false
      guard response == .OK else { result(save ? nil : [String]()); return }
      let urls = (panel as? NSOpenPanel)?.urls ?? [panel.url].compactMap { $0 }
      if !save && !directories {
        let files: [[String: Any]] = urls.map { url in
          resources.retainPicked(url)
          return ["path": url.path, "release": true]
        }
        result(files)
        return
      }
      for url in urls where !grants.contains(url) && url.startAccessingSecurityScopedResource() { grants.insert(url) }
      result(save ? urls.first?.path : urls.map { $0.path })
    }
    if let window = registrar.view?.window { panel.beginSheetModal(for: window, completionHandler: complete) }
    else { panel.begin(completionHandler: complete) }
  }
}
#endif
