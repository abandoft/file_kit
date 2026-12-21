package com.abandoft.file_kit;

import android.content.Context;
import android.database.Cursor;
import android.database.MatrixCursor;
import android.os.CancellationSignal;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsContract.Root;
import android.provider.DocumentsProvider;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.webkit.MimeTypeMap;
import java.io.*;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** Optional SAF provider. Registration belongs to the host application's manifest. */
public final class FileKitDocumentsProvider extends DocumentsProvider {
  private static final String[] ROOT_COLUMNS = {Root.COLUMN_ROOT_ID, Root.COLUMN_FLAGS,
      Root.COLUMN_ICON, Root.COLUMN_TITLE, Root.COLUMN_DOCUMENT_ID};
  private static final String[] COLUMNS = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
      Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS};

  @Override public boolean onCreate() { return true; }

  private String title() {
    Context context = getContext();
    return context.getApplicationInfo().loadLabel(context.getPackageManager()).toString();
  }

  private String authority() { return SharedWorkspaces.authority(getContext()); }

  @Override public Cursor queryRoots(String[] projection) throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    MatrixCursor rows = new MatrixCursor(projection == null ? ROOT_COLUMNS : projection);
    if (!state.roots.isEmpty()) {
      rows.newRow().add(Root.COLUMN_ROOT_ID, "workspaces")
          .add(Root.COLUMN_DOCUMENT_ID, state.container)
          .add(Root.COLUMN_TITLE, title())
          .add(Root.COLUMN_ICON, getContext().getApplicationInfo().icon)
          .add(Root.COLUMN_FLAGS, Root.FLAG_LOCAL_ONLY | Root.FLAG_SUPPORTS_IS_CHILD |
              (state.readOnly ? 0 : Root.FLAG_SUPPORTS_CREATE));
    }
    rows.setNotificationUri(getContext().getContentResolver(), DocumentsContract.buildRootsUri(authority()));
    return rows;
  }

  private static String mime(File file) {
    if (file == null || file.isDirectory()) return Document.MIME_TYPE_DIR;
    String name = file.getName();
    int dot = name.lastIndexOf('.');
    String type = dot < 0 ? null : MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substring(dot + 1).toLowerCase(Locale.ROOT));
    return type != null ? type : "application/octet-stream";
  }

  private void add(MatrixCursor cursor, SharedWorkspaces state, String id, File file) {
    SharedWorkspaces.Root workspace = state.roots.get(id);
    String name = file == null ? title() : workspace != null ? workspace.name : file.getName();
    int flags = 0;
    if (file == null) {
      flags = Document.FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE;
    } else if (!state.readOnly) {
      if (file.canWrite()) {
        flags |= file.isDirectory() ? Document.FLAG_DIR_SUPPORTS_CREATE : Document.FLAG_SUPPORTS_WRITE;
      }
      if (workspace == null && file.getParentFile().canWrite()) {
        flags |= Document.FLAG_SUPPORTS_DELETE | Document.FLAG_SUPPORTS_RENAME;
      }
    }
    cursor.newRow().add(Document.COLUMN_DOCUMENT_ID, id).add(Document.COLUMN_DISPLAY_NAME, name)
        .add(Document.COLUMN_MIME_TYPE, mime(file)).add(Document.COLUMN_FLAGS, flags)
        .add(Document.COLUMN_SIZE, file == null || file.isDirectory() ? null : file.length())
        .add(Document.COLUMN_LAST_MODIFIED, file == null ? null : file.lastModified());
  }

  @Override public Cursor queryDocument(String id, String[] projection) throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    MatrixCursor rows = new MatrixCursor(projection == null ? COLUMNS : projection);
    add(rows, state, id, id.equals(state.container) ? null : state.resolve(id));
    return rows;
  }

  @Override public Cursor queryChildDocuments(String parent, String[] projection, String sortOrder)
      throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    MatrixCursor rows = new MatrixCursor(projection == null ? COLUMNS : projection);
    if (state.container.equals(parent)) {
      for (String token : state.roots.keySet()) {
        try { add(rows, state, token, state.resolve(token)); }
        catch (FileNotFoundException ignored) { /* Offline or removed. */ }
      }
    } else {
      File[] files = state.resolve(parent).listFiles();
      if (files == null) throw new FileNotFoundException("Directory unavailable");
      for (File file : files) {
        try {
          SharedWorkspaces.validateName(file.getName());
          SharedWorkspaces.checkEntry(file);
          add(rows, state, parent + "/" + file.getName(), file);
        } catch (FileNotFoundException ignored) { /* Skip links and vanished entries. */ }
      }
    }
    rows.setNotificationUri(getContext().getContentResolver(),
        DocumentsContract.buildChildDocumentsUri(authority(), parent));
    return rows;
  }

  // DocumentsUI reconstructs the breadcrumb trail when opening a directory URI.
  // A tree grant may only see the portion underneath its granted parent.
  @android.annotation.TargetApi(26)
  @Override public DocumentsContract.Path findDocumentPath(String parent, String child)
      throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    List<String> trail = new ArrayList<>();
    trail.add(state.container);
    if (!state.container.equals(child)) {
      state.resolve(child);
      for (int i = child.indexOf('/'); i >= 0; i = child.indexOf('/', i + 1)) {
        trail.add(child.substring(0, i));
      }
      trail.add(child);
    }
    if (parent == null) return new DocumentsContract.Path("workspaces", trail);
    int start = trail.indexOf(parent);
    if (start < 0) throw new FileNotFoundException("Document is outside the granted tree");
    return new DocumentsContract.Path(null, trail.subList(start, trail.size()));
  }

  @Override public boolean isChildDocument(String parent, String child) {
    try {
      SharedWorkspaces state = SharedWorkspaces.load(getContext());
      state.resolve(child);
      return parent.equals(state.container) ||
          (child.startsWith(parent + "/") && state.resolve(parent).isDirectory());
    } catch (FileNotFoundException ignored) { return false; }
  }

  private static void requireWrite(SharedWorkspaces state) {
    if (state.readOnly) throw new SecurityException("Workspace is read-only");
  }

  @Override public ParcelFileDescriptor openDocument(String id, String mode, CancellationSignal signal)
      throws FileNotFoundException {
    if (signal != null) signal.throwIfCanceled();
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    File file = state.resolve(id);
    if (!file.isFile()) throw new FileNotFoundException("Expected a file");
    int parsed = ParcelFileDescriptor.parseMode(mode);
    int flags = OsConstants.O_RDONLY;
    if (parsed != ParcelFileDescriptor.MODE_READ_ONLY) {
      requireWrite(state);
      flags = (parsed & ParcelFileDescriptor.MODE_READ_WRITE) == ParcelFileDescriptor.MODE_READ_WRITE
          ? OsConstants.O_RDWR : OsConstants.O_WRONLY;
      if ((parsed & ParcelFileDescriptor.MODE_TRUNCATE) != 0) flags |= OsConstants.O_TRUNC;
      if ((parsed & ParcelFileDescriptor.MODE_APPEND) != 0) flags |= OsConstants.O_APPEND;
    }
    try {
      FileDescriptor fd = Os.open(file.getPath(), flags | OsConstants.O_NOFOLLOW, 0);
      try { return ParcelFileDescriptor.dup(fd); }
      finally { Os.close(fd); }
    } catch (IOException | ErrnoException error) {
      throw new FileNotFoundException("Cannot open document");
    }
  }

  private void changed(String parent) {
    getContext().getContentResolver().notifyChange(
        DocumentsContract.buildChildDocumentsUri(authority(), parent), null);
  }

  private static File target(File parent, String name) throws FileNotFoundException {
    SharedWorkspaces.validateName(name);
    File file = new File(parent, name);
    try {
      Os.lstat(file.getPath());
      throw new FileNotFoundException("Name already exists");
    } catch (ErrnoException e) {
      if (e.errno != OsConstants.ENOENT) throw new FileNotFoundException("Invalid destination");
    }
    return file;
  }

  @Override public synchronized String createDocument(String parent, String type, String name)
      throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    requireWrite(state);
    File file = target(state.resolve(parent), name);
    try {
      if (!(Document.MIME_TYPE_DIR.equals(type) ? file.mkdir() : file.createNewFile())) {
        throw new FileNotFoundException();
      }
    } catch (IOException e) { throw new FileNotFoundException("Cannot create document"); }
    changed(parent);
    return parent + "/" + name;
  }

  private static String parentId(String id) {
    int slash = id.lastIndexOf('/');
    if (slash < 0) throw new SecurityException("Cannot modify workspace roots");
    return id.substring(0, slash);
  }

  @Override public synchronized String renameDocument(String id, String name) throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    requireWrite(state);
    String parent = parentId(id);
    File file = state.resolve(id);
    if (file.getName().equals(name)) return null;
    if (!file.renameTo(target(file.getParentFile(), name))) {
      throw new FileNotFoundException("Cannot rename document");
    }
    changed(parent);
    return parent + "/" + name;
  }

  @Override public synchronized void deleteDocument(String id) throws FileNotFoundException {
    SharedWorkspaces state = SharedWorkspaces.load(getContext());
    requireWrite(state);
    String parent = parentId(id);
    File top = state.resolve(id);
    // Reject unsupported entries before removing any siblings. The reverse order
    // below visits children before parents, including deeply nested projects.
    List<File> tree = new ArrayList<>();
    tree.add(top);
    for (int i = 0; i < tree.size(); i++) {
      File dir = tree.get(i);
      if (!dir.isDirectory()) continue;
      File[] children = dir.listFiles();
      if (children == null || !dir.canWrite()) throw new FileNotFoundException("Directory unavailable");
      for (File child : children) {
        SharedWorkspaces.checkEntry(child);
        tree.add(child);
      }
    }
    for (int i = tree.size() - 1; i >= 0; i--) {
      File file = tree.get(i);
      if (!file.delete()) throw new FileNotFoundException("Cannot delete document");
      // DocumentsProvider revokes the requested ID. Descendants are our responsibility.
      if (i > 0) revokeDocumentPermission(id + file.getPath().substring(top.getPath().length()));
    }
    changed(parent);
  }
}
