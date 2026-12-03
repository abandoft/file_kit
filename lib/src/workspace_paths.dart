/// Prefix for local staging and rollback directories created during an import.
const importStagingPrefix = '.file_kit-import-';

/// Recognizes recovery directories from current and earlier plugin names.
bool isImportStagingName(String name) =>
    name.startsWith(importStagingPrefix) ||
    name.startsWith('.file_manage-import-') ||
    name.startsWith('.filer-import-') ||
    name.startsWith('.godothub-import-');
