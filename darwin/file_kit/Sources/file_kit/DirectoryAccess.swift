import Foundation
#if os(iOS)
import Flutter
#else
import Cocoa
import FlutterMacOS
#endif

/// Each successful scope acquisition has exactly one matching stop, even if two
/// keys refer to the same URL. Bookmark resolution can contact a file provider.
final class DirectoryAccess {
  private let queue = DispatchQueue(label: "com.abandoft.file_kit.directories", qos: .userInitiated)
  private var active = [String: URL]()
  private let defaults = UserDefaults.standard

  deinit {
    for url in active.values { url.stopAccessingSecurityScopedResource() }
  }

  private func name(_ key: String) -> String { "com.abandoft.file_kit.bookmark." + key }

  func handle(_ method: String, _ args: [String: Any], _ result: @escaping FlutterResult) -> Bool {
    switch method {
    case "getStorageCapabilities":
      var caps: [String: Any] = ["pickDirectory": true, "persistDirectory": true]
      #if os(iOS)
      if Bundle.main.object(forInfoDictionaryKey: "UIFileSharingEnabled") as? Bool == true,
         Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool == true {
        caps["sharedDocumentsPath"] = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path
      }
      #else
      caps["openInFileManager"] = true
      #endif
      result(caps)
    case "openInFileManager":
      #if os(iOS)
      result(false)
      #else
      var directory: ObjCBool = false
      guard let path = args["path"] as? String, path.hasPrefix("/"),
            FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue else {
        result(false)
        return true
      }
      result(NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)))
      #endif
    case "restoreDirectoryAccess", "releaseDirectoryAccess", "revokeDirectoryAccess":
      perform(args, result) { [self] key in
        if method == "restoreDirectoryAccess" {
          guard let saved = defaults.dictionary(forKey: name(key)),
                let bookmark = saved["data"] as? Data else { return nil }
          var stale = false
          #if os(macOS)
          let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
          #else
          let options: URL.BookmarkResolutionOptions = [.withoutUI]
          #endif
          let url = try URL(resolvingBookmarkData: bookmark, options: options,
                            relativeTo: nil, bookmarkDataIsStale: &stale)
          return try acquire(url, key, writable: saved["writable"] as? Bool ?? true, save: stale)
        }
        active.removeValue(forKey: key)?.stopAccessingSecurityScopedResource()
        if method == "revokeDirectoryAccess" { defaults.removeObject(forKey: name(key)) }
        return nil
      }
    default:
      return false
    }
    return true
  }

  func save(_ url: URL?, _ args: [String: Any], _ result: @escaping FlutterResult) {
    guard let url else { result(nil); return }
    perform(args, result) { [self] key in
      try acquire(url, key, writable: args["writable"] as? Bool ?? true, save: true)
    }
  }

  private func perform(_ args: [String: Any], _ result: @escaping FlutterResult,
                       action: @escaping (String) throws -> String?) {
    guard let key = args["key"] as? String, !key.isEmpty else {
      result(FlutterError(code: "ARGUMENT", message: "Missing directory key", details: nil))
      return
    }
    queue.async {
      do {
        let path = try action(key)
        DispatchQueue.main.async { result(path) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "FILE_DIRECTORY_ACCESS", message: error.localizedDescription,
                              details: (error as NSError).code))
        }
      }
    }
  }

  private func acquire(_ url: URL, _ key: String, writable: Bool, save: Bool) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    do {
      let properties = try url.resourceValues(forKeys: [.isDirectoryKey, .isReadableKey, .isWritableKey])
      guard url.isFileURL, properties.isDirectory == true, properties.isReadable == true,
            !writable || properties.isWritable == true else {
        throw CocoaError(writable ? .fileWriteNoPermission : .fileReadNoPermission)
      }
      if save {
        #if os(macOS)
        var options: URL.BookmarkCreationOptions = [.withSecurityScope]
        if !writable { options.insert(.securityScopeAllowOnlyReadAccess) }
        #else
        let options: URL.BookmarkCreationOptions = [.minimalBookmark]
        #endif
        let data = try url.bookmarkData(options: options, includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(["data": data, "writable": writable], forKey: name(key))
      }
      active.removeValue(forKey: key)?.stopAccessingSecurityScopedResource()
      if scoped { active[key] = url }
      return url.path
    } catch {
      if scoped { url.stopAccessingSecurityScopedResource() }
      throw error
    }
  }
}
