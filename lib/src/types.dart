export 'file_io.dart'
    if (dart.library.js_interop) 'file_web.dart'
    show FileSystemXFile, FileSystemXDirectory;
export 'x_entity.dart'
    show
        XEntity,
        XFile,
        XDirectory,
        ScopedStorageXFile,
        ScopedStorageXDirectory;

/// A file type filter offered by the system picker.
///
/// Supply the representations your target platforms understand. For example,
/// JPEG files use the extension `jpg`, MIME type `image/jpeg` and Apple type
/// identifier `public.jpeg`. An empty group allows every file type.
///
/// Windows uses extensions. Android, Linux and OHOS accept extensions or MIME
/// types. Apple pickers also accept type identifiers. Browsers accept extensions,
/// MIME types and [webWildCards].
class XTypeGroup {
  /// Creates a filter with an optional display [label].
  ///
  /// [macUTIs] is the older spelling of [uniformTypeIdentifiers]. Supply at
  /// most one of those arguments.
  const XTypeGroup({
    this.label,
    List<String>? extensions,
    this.mimeTypes,
    List<String>? uniformTypeIdentifiers,
    this.webWildCards,
    List<String>? macUTIs,
  }) : assert(uniformTypeIdentifiers == null || macUTIs == null),
       _extensions = extensions,
       uniformTypeIdentifiers = uniformTypeIdentifiers ?? macUTIs;

  /// The name shown by pickers that display a menu of file types.
  final String? label;
  final List<String>? _extensions;

  /// Filename extensions with the leading dot removed, for example `zip`.
  List<String>? get extensions =>
      _extensions?.map((e) => e.replaceFirst(RegExp(r'^\.'), '')).toList();

  /// MIME types accepted by the group, for example `application/zip`.
  final List<String>? mimeTypes;

  /// Apple Uniform Type Identifiers, for example `public.plain-text`.
  final List<String>? uniformTypeIdentifiers;

  /// Additional values for a browser file input's `accept` attribute, such as `image/*`.
  final List<String>? webWildCards;

  /// The [uniformTypeIdentifiers] under the legacy macOS property name.
  List<String>? get macUTIs => uniformTypeIdentifiers;

  /// Whether every filter list is empty or omitted, allowing any file type.
  bool get allowsAny => [
    extensions,
    mimeTypes,
    uniformTypeIdentifiers,
    webWildCards,
  ].every((group) => group == null || group.isEmpty);

  /// Encodes this group for the platform picker, including the legacy UTI key.
  Map<String, Object?> toJSON() => {
    'label': label,
    'extensions': extensions,
    'mimeTypes': mimeTypes,
    'uniformTypeIdentifiers': uniformTypeIdentifiers,
    'webWildCards': webWildCards,
    'macUTIs': uniformTypeIdentifiers,
  };
}

/// The destination chosen by a save dialog, or a suggested download on web.
class FileSaveLocation {
  /// Creates a destination with an optional file type selected by the user.
  const FileSaveLocation(this.path, {this.activeFilter});

  /// A local path, mobile document URI, or suggested browser download name.
  /// Pass this value directly to `XFile.saveTo`.
  final String path;

  /// The original [XTypeGroup] selected in the dialog, if the picker reports it.
  final XTypeGroup? activeFilter;
}
