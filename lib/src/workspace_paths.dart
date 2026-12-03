const importStagingPrefix = '.file_kit-import-';

// Older installations may still have a recovery directory from an interrupted import.
bool isImportStagingName(String name) =>
    name.startsWith(importStagingPrefix) ||
    name.startsWith('.file_manage-import-') ||
    name.startsWith('.filer-import-') ||
    name.startsWith('.godothub-import-');
