#if os(iOS)
import Flutter
import UIKit
import UniformTypeIdentifiers

public final class FileKitPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
  private let registrar: FlutterPluginRegistrar
  private weak var activePicker: UIDocumentPickerViewController?
  private var pending: FlutterResult?
  private var operation = ""
  private var preferStreaming = false
  private var staging: URL?
  private var owned = Set<URL>()
  private var grants = Set<URL>()
  private let resources = AppleFileAccess()
  private let directoryAccess = DirectoryAccess()
  private var directoryArgs = [String: Any]()
  private let io = DispatchQueue(label: "com.abandoft.file_kit.io", qos: .userInitiated)
  private init(registrar: FlutterPluginRegistrar) { self.registrar = registrar }
  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "com.abandoft.file_kit", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FileKitPlugin(registrar: registrar), channel: channel)
  }
  deinit { for url in grants { url.stopAccessingSecurityScopedResource() } }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    if directoryAccess.handle(call.method, args, result) { return }
    if resources.handle(call.method, args, result, selectedURLs: grants) { return }
    if call.method == "releasePickedFiles" {
      for path in args["paths"] as? [String] ?? [] {
        resources.releasePicked(path)
        let url = URL(fileURLWithPath: path)
        if owned.remove(url) != nil { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
      }
      result(nil); return
    }
    if call.method == "copyFile" || call.method == "materialize" {
      io.async { [self] in
        do {
          if call.method == "materialize", let uri = args["uri"] as? String, let url = URL(string: uri) {
            let copied = try cache(url)
            DispatchQueue.main.async { self.owned.insert(copied); result(copied.path) }
          } else if let source = args["sourcePath"] as? String,
                    let raw = args["destination"] as? String, let destination = URL(string: raw) {
            try write(URL(fileURLWithPath: source), destination)
            DispatchQueue.main.async { result(nil) }
          } else { throw failure("Invalid file arguments") }
        } catch { DispatchQueue.main.async { result(self.flutterError("IO", error)) } }
      }
      return
    }
    guard ["openFiles", "getDirectoryPaths", "pickPersistentDirectory", "getSaveLocation", "saveFile"].contains(call.method) else {
      result(FlutterMethodNotImplemented); return
    }
    guard pending == nil else { result(FlutterError(code: "BUSY", message: "Another file dialog is open.", details: nil)); return }
    pending = result; operation = call.method
    preferStreaming = args["preferStreaming"] as? Bool ?? false
    let folders = call.method == "getDirectoryPaths" || call.method == "pickPersistentDirectory"
    if call.method == "openFiles" || folders {
      if call.method == "pickPersistentDirectory" { directoryArgs = args }
      let types = folders ? ["public.folder"] : fileTypeIdentifiers(args)
      let identifiers = types.isEmpty ? ["public.item"] : types
      let picker: UIDocumentPickerViewController
      if #available(iOS 14, *) {
        picker = UIDocumentPickerViewController(forOpeningContentTypes: identifiers.compactMap { UTType($0) }, asCopy: false)
      } else {
        picker = UIDocumentPickerViewController(documentTypes: identifiers, in: .open)
      }
      picker.allowsMultipleSelection = args["multiple"] as? Bool ?? false
      if let initial = args["initialDirectory"] as? String {
        picker.directoryURL = initial.hasPrefix("file:") ? URL(string: initial) : URL(fileURLWithPath: initial)
      }
      present(picker); return
    }
    let name = args["fileName"] as? String ?? "untitled"
    guard validName(name) else { finish(flutterError("ARGUMENT", failure("Invalid file name"))); return }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("file_kit_save-" + UUID().uuidString, isDirectory: true)
    staging = directory
    io.async { [self] in
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        if call.method == "saveFile", let source = args["sourcePath"] as? String {
          let url = URL(fileURLWithPath: source)
          guard (try url.resourceValues(forKeys: [.isRegularFileKey])).isRegularFile == true else { throw failure("Source is not a regular file") }
          // Hardlink is O(1); cross-volume fallback copies off the UI thread.
          do { try FileManager.default.linkItem(at: url, to: file) }
          catch { try FileManager.default.copyItem(at: url, to: file) }
        } else {
          guard FileManager.default.createFile(atPath: file.path, contents: Data()) else { throw failure("Cannot prepare save file") }
        }
        DispatchQueue.main.async {
          if #available(iOS 14, *) { self.present(UIDocumentPickerViewController(forExporting: [file], asCopy: true)) }
          else { self.present(UIDocumentPickerViewController(url: file, in: .exportToService)) }
        }
      } catch { DispatchQueue.main.async { self.finish(self.flutterError("PREPARE", error)) } }
    }
  }
  private func present(_ picker: UIDocumentPickerViewController) {
    var controller = registrar.viewController
    while let current = controller?.presentedViewController { controller = current }
    guard let controller, controller.viewIfLoaded?.window != nil else {
      finish(flutterError("WINDOW", failure("The Flutter view has no active window"))); return
    }
    activePicker = picker
    picker.delegate = self; picker.shouldShowFileExtensions = true
    controller.present(picker, animated: true)
    picker.presentationController?.delegate = self
  }
  public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    if let picker = presentationController.presentedViewController as? UIDocumentPickerViewController {
      documentPickerWasCancelled(picker)
    }
  }
  public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard activePicker === controller else { return }
    activePicker = nil
    finish(operation == "openFiles" || operation == "getDirectoryPaths" ? [String]() : nil)
  }
  public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard activePicker === controller else { return }
    activePicker = nil
    if operation == "pickPersistentDirectory" {
      directoryAccess.save(urls.first, directoryArgs) { [self] value in finish(value) }
    } else if operation == "openFiles" {
      if preferStreaming {
        let files: [[String: Any]] = urls.map { url in
          resources.retainPicked(url)
          return ["uri": url.absoluteString, "name": url.lastPathComponent, "release": true]
        }
        finish(files)
        return
      }
      io.async { [self] in
        var copies: [URL] = []
        do {
          for url in urls { copies.append(try cache(url)) }
          let ready = copies
          DispatchQueue.main.async { self.owned.formUnion(ready); self.finish(ready.map { $0.path }) }
        } catch {
          for url in copies { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
          DispatchQueue.main.async { self.finish(self.flutterError("READ", error)) }
        }
      }
    } else {
      for url in urls where !grants.contains(url) && url.startAccessingSecurityScopedResource() { grants.insert(url) }
      finish(operation == "getDirectoryPaths" ? urls.map { $0.path } : urls.first?.absoluteString)
    }
  }
  private func cache(_ source: URL) throws -> URL {
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("file_kit_pick-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent(source.lastPathComponent)
    var coordinatorError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinatorError) { url in
      do { try FileManager.default.copyItem(at: url, to: file) } catch { copyError = error }
    }
    if let error = coordinatorError ?? copyError as NSError? {
      try? FileManager.default.removeItem(at: folder); throw error
    }
    return file
  }
  private func write(_ source: URL, _ target: URL) throws {
    let scoped = target.startAccessingSecurityScopedResource()
    defer { if scoped { target.stopAccessingSecurityScopedResource() } }
    var coordinatorError: NSError?
    var writeError: Error?
    NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinatorError) { url in
      do {
        guard let input = InputStream(url: source), let output = OutputStream(url: url, append: false) else {
          throw failure("Cannot open document")
        }
        input.open(); output.open()
        defer { input.close(); output.close() }
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
          let count = input.read(&buffer, maxLength: buffer.count)
          if count == 0 { break }
          if count < 0 { throw input.streamError ?? failure("Read failed") }
          try buffer.withUnsafeBufferPointer { bytes in
            var sent = 0
            while sent < count {
              let n = output.write(bytes.baseAddress! + sent, maxLength: count - sent)
              if n <= 0 { throw output.streamError ?? failure("Write failed") }
              sent += n
            }
          }
        }
      } catch { writeError = error }
    }
    if let error = coordinatorError ?? writeError as NSError? { throw error }
  }
  private func validName(_ name: String) -> Bool { !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains("\0") }
  private func failure(_ message: String) -> NSError { NSError(domain: "file_kit", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
  private func flutterError(_ stage: String, _ error: Error) -> FlutterError {
    let native = error as NSError
    return FlutterError(code: "FILE_" + stage, message: native.localizedDescription, details: ["domain": native.domain, "nativeCode": native.code])
  }
  private func finish(_ value: Any?) {
    let callback = pending; pending = nil
    if let staging { try? FileManager.default.removeItem(at: staging) }
    staging = nil; callback?(value)
  }
}
#endif
