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

/// A group of file types offered by the system picker.
class XTypeGroup {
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
  final String? label;
  final List<String>? _extensions;
  List<String>? get extensions =>
      _extensions?.map((e) => e.replaceFirst(RegExp(r'^\.'), '')).toList();
  final List<String>? mimeTypes;
  final List<String>? uniformTypeIdentifiers;
  final List<String>? webWildCards;
  List<String>? get macUTIs => uniformTypeIdentifiers;
  bool get allowsAny => [
    extensions,
    mimeTypes,
    uniformTypeIdentifiers,
    webWildCards,
  ].every((group) => group == null || group.isEmpty);
  Map<String, Object?> toJSON() => {
    'label': label,
    'extensions': extensions,
    'mimeTypes': mimeTypes,
    'uniformTypeIdentifiers': uniformTypeIdentifiers,
    'webWildCards': webWildCards,
    'macUTIs': uniformTypeIdentifiers,
  };
}

/// A save destination returned by `getSaveLocation`.
class FileSaveLocation {
  const FileSaveLocation(this.path, {this.activeFilter});

  /// A local path, mobile document URI, or suggested browser download name.
  /// Pass this value directly to XFile.saveTo.
  final String path;
  final XTypeGroup? activeFilter;
}
