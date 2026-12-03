import Foundation
#if os(iOS)
import MobileCoreServices
#else
import CoreServices
#endif

/// UTIs are accepted by both the modern and legacy system picker APIs.
func fileTypeIdentifiers(_ args: [String: Any]) -> [String] {
  let groups = args["groups"] as? [[String: Any]] ?? []
  var result = [String]()
  for group in groups {
    let extensions = group["extensions"] as? [String] ?? []
    let mimes = group["mimeTypes"] as? [String] ?? []
    let identifiers = group["uniformTypeIdentifiers"] as? [String] ?? []
    if extensions.isEmpty && mimes.isEmpty && identifiers.isEmpty { return [] }
    result.append(contentsOf: identifiers)
    for ext in extensions {
      if let id = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, ext as CFString, nil) {
        result.append(id.takeRetainedValue() as String)
      }
    }
    for mime in mimes {
      if mime == "*/*" { return [] }
      if let family = ["image/*":"public.image", "audio/*":"public.audio", "video/*":"public.movie", "text/*":"public.text"][mime] {
        result.append(family)
      } else if let id = UTTypeCreatePreferredIdentifierForTag(kUTTagClassMIMEType, mime as CFString, nil) {
        result.append(id.takeRetainedValue() as String)
      }
    }
  }
  var seen = Set<String>()
  return result.filter { seen.insert($0).inserted }
}
