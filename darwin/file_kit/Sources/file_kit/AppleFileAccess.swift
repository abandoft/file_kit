import Foundation
import Photos
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// Manages individual scope acquisitions and cancellable PhotoKit resource reads.
final class AppleFileAccess {
  private var scopes: [URL: [URL]] = [:]
  private var picked: [URL: [URL]] = [:]
  private var readers: [Int: PhotoReader] = [:]
  private var sequence = 0

  deinit {
    for urls in scopes.values { for url in urls { url.stopAccessingSecurityScopedResource() } }
    for urls in picked.values { for url in urls { url.stopAccessingSecurityScopedResource() } }
    for reader in readers.values { reader.close() }
  }

  func retainPicked(_ url: URL) {
    if url.startAccessingSecurityScopedResource() {
      picked[url.standardizedFileURL, default: []].append(url)
    }
  }

  func releasePicked(_ path: String) {
    let url = path.hasPrefix("file:") ? URL(string: path) : URL(fileURLWithPath: path)
    guard let key = url?.standardizedFileURL else { return }
    picked[key]?.popLast()?.stopAccessingSecurityScopedResource()
    if picked[key]?.isEmpty == true { picked.removeValue(forKey: key) }
  }

  func handle(_ method: String, _ args: [String: Any], _ result: @escaping FlutterResult,
              selectedURLs: Set<URL>) -> Bool {
    if method == "startSecurityScope" || method == "stopSecurityScope" {
      guard let raw = args["uri"] as? String, let url = URL(string: raw), url.isFileURL else {
        result(FlutterError(code: "ARGUMENT", message: "Expected a file URL", details: nil)); return true
      }
      let key = url.standardizedFileURL
      if method == "startSecurityScope" {
        let original = picked[key]?.last ?? selectedURLs.first { $0.standardizedFileURL == key } ?? url
        let granted = original.startAccessingSecurityScopedResource()
        if granted { scopes[key, default: []].append(original) }
        result(granted)
      } else {
        scopes[key]?.popLast()?.stopAccessingSecurityScopedResource()
        if scopes[key]?.isEmpty == true { scopes.removeValue(forKey: key) }
        result(nil)
      }
      return true
    }
    if method == "closeDocumentRead" || method == "readDocumentChunk" {
      guard let handle = args["handle"] as? Int else { return false }
      if method == "closeDocumentRead" {
        readers.removeValue(forKey: handle)?.close()
        result(nil)
      } else if let reader = readers[handle] {
        DispatchQueue.global(qos: .userInitiated).async {
          do {
            let bytes = try reader.next()
            DispatchQueue.main.async { result(bytes.map { FlutterStandardTypedData(bytes: $0) }) }
          } catch { DispatchQueue.main.async { result(Self.failure(error)) } }
        }
      } else {
        result(FlutterError(code: "FILE_READ", message: "Unknown file stream", details: nil))
      }
      return true
    }
    guard method == "documentInfo" || method == "openDocumentRead",
          let uri = args["uri"] as? String, uri.hasPrefix("photokit:"),
          let id = String(uri.dropFirst("photokit:".count)).removingPercentEncoding else { return false }
    let query = { [self] in
      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
      guard let asset, let resource = PHAssetResource.assetResources(for: asset).first else {
        result(method == "documentInfo" ? nil : FlutterError(code: "FILE_READ", message: "Photo asset unavailable", details: nil))
        return
      }
      if method == "documentInfo" {
        var info: [String: Any] = ["name": resource.originalFilename, "isDirectory": false, "canRead": true]
        if let modified = asset.modificationDate { info["modifiedMillis"] = Int64(modified.timeIntervalSince1970 * 1000) }
        result(info)
      } else {
        let reader = PhotoReader(start: (args["start"] as? NSNumber)?.int64Value ?? 0,
                                 end: (args["end"] as? NSNumber)?.int64Value)
        sequence += 1
        readers[sequence] = reader
        result(sequence)
        DispatchQueue.global(qos: .userInitiated).async { reader.start(resource) }
      }
    }
    func authorized(_ status: PHAuthorizationStatus) -> Bool {
      if #available(iOS 14, macOS 11, *), status == .limited { return true }
      return status == .authorized
    }
    func denied() {
      result(method == "documentInfo" ? nil : FlutterError(
        code: "PERMISSION_DENIED", message: "Reading this asset requires Photos access", details: nil))
    }
    let status: PHAuthorizationStatus
    if #available(iOS 14, macOS 11, *) { status = PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    else { status = PHPhotoLibrary.authorizationStatus() }
    if authorized(status) { query() }
    else if status == .notDetermined, Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") != nil {
      let completion: (PHAuthorizationStatus) -> Void = { status in
        DispatchQueue.main.async {
          if authorized(status) { query() }
          else { denied() }
        }
      }
      if #available(iOS 14, macOS 11, *) { PHPhotoLibrary.requestAuthorization(for: .readWrite, handler: completion) }
      else { PHPhotoLibrary.requestAuthorization(completion) }
    } else {
      denied()
    }
    return true
  }

  private static func failure(_ error: Error) -> FlutterError {
    FlutterError(code: "FILE_READ", message: error.localizedDescription, details: nil)
  }
}

private final class PhotoReader {
  private let condition = NSCondition()
  private let manager = PHAssetResourceManager.default()
  private var request: PHAssetResourceDataRequestID?
  private var skip: Int64
  private var remaining: Int64?
  private var chunk: Data?
  private var done = false
  private var error: Error?

  init(start: Int64, end: Int64?) {
    skip = start
    remaining = end.map { $0 - start }
  }

  func start(_ resource: PHAssetResource) {
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = true
    let id = manager.requestData(for: resource, options: options, dataReceivedHandler: { [weak self] data in
      self?.offer(data)
    }, completionHandler: { [weak self] error in
      guard let self else { return }
      condition.lock()
      if !done { self.error = error; done = true }
      condition.broadcast()
      condition.unlock()
    })
    condition.lock()
    request = id
    let cancel = done
    condition.unlock()
    if cancel { manager.cancelDataRequest(id) }
  }

  private func offer(_ data: Data) {
    condition.lock()
    defer { condition.unlock() }
    var offset = min(Int64(data.count), skip)
    skip -= offset
    while offset < Int64(data.count) && !done {
      while chunk != nil && !done { condition.wait() }
      if done { return }
      let count = min(Int64(data.count) - offset, min(256 * 1024, remaining ?? Int64.max))
      if count > 0 {
        let start = data.startIndex + Int(offset)
        chunk = data.subdata(in: start..<(start + Int(count)))
        offset += count
        if let left = remaining { remaining = left - count }
      }
      if remaining == 0 {
        done = true
        if let id = request { DispatchQueue.global().async { self.manager.cancelDataRequest(id) } }
      }
      condition.broadcast()
    }
  }

  func next() throws -> Data? {
    condition.lock()
    defer { condition.unlock() }
    while chunk == nil && !done { condition.wait() }
    if let data = chunk {
      chunk = nil
      condition.broadcast()
      return data
    }
    if let error { throw error }
    return nil
  }

  func close() {
    condition.lock()
    done = true
    chunk = nil
    let id = request
    condition.broadcast()
    condition.unlock()
    if let id { manager.cancelDataRequest(id) }
  }
}
