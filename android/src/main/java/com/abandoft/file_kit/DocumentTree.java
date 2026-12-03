package com.abandoft.file_kit;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.webkit.MimeTypeMap;

import java.io.*;
import java.util.*;

/** Writes only inside the tree selected through the system picker. Document IDs are opaque. */
final class DocumentTree {
  private final Context context;
  private final ContentResolver resolver;

  DocumentTree(Context context) {
    this.context = context;
    resolver = context.getContentResolver();
  }

  private static final class Child {
    final Uri uri;
    final String name;
    final boolean directory;

    Child(Uri uri, String name, boolean directory) {
      this.uri = uri;
      this.name = name;
      this.directory = directory;
    }
  }

  private Uri asDocument(Uri uri) {
    if (uri.getPathSegments().size() == 2 && "tree".equals(uri.getPathSegments().get(0))) {
      return DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri));
    }
    return uri;
  }

  private List<Child> children(Uri parent) throws IOException {
    Uri query = DocumentsContract.buildChildDocumentsUriUsingTree(parent, DocumentsContract.getDocumentId(parent));
    String[] columns = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE};
    List<Child> result = new ArrayList<>();
    try (Cursor rows = resolver.query(query, columns, null, null, null)) {
      if (rows == null) throw new IOException("Cannot list " + parent);
      while (rows.moveToNext()) {
        Uri child = DocumentsContract.buildDocumentUriUsingTree(parent, rows.getString(0));
        result.add(new Child(child, rows.getString(1), Document.MIME_TYPE_DIR.equals(rows.getString(2))));
      }
    }
    return result;
  }

  private Child find(List<Child> children, String name) throws IOException {
    Child found = null;
    for (Child child : children) {
      if (!name.equalsIgnoreCase(child.name)) continue;
      if (!name.equals(child.name) || found != null) throw new IOException("Ambiguous document name: " + name);
      found = child;
    }
    return found;
  }

  private Uri create(Uri parent, String name, String mime) throws IOException {
    if (name.isEmpty() || name.equals(".") || name.equals("..") || name.contains("/") || name.contains("\\")) {
      throw new IOException("Invalid document name");
    }
    List<Child> previous = children(parent);
    if (find(previous, name) != null) throw new IOException("Document already exists: " + name);
    Uri uri = DocumentsContract.createDocument(resolver, parent, mime, name);
    if (uri == null) throw new IOException("Provider could not create " + name);
    for (Child entry : previous) {
      if (entry.uri.equals(uri)) throw new IOException("Provider returned an existing document: " + name);
    }
    try {
      try (Cursor row = resolver.query(uri, new String[]{Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
        if (row == null || !row.moveToFirst() || !name.equals(row.getString(0))) {
          throw new IOException("Provider changed the name of " + name);
        }
      }
    } catch (Exception error) {
      remove(uri);
      throw error;
    }
    return uri;
  }

  Uri createFolder(Uri parent, String name) throws IOException {
    return create(asDocument(parent), name, Document.MIME_TYPE_DIR);
  }

  private void remove(Uri uri) throws IOException {
    if (!DocumentsContract.deleteDocument(resolver, uri)) throw new IOException("Cannot remove " + uri);
  }

  private void transfer(InputStream in, OutputStream out) throws IOException {
    if (in == null || out == null) throw new IOException("Provider did not open the document");
    byte[] buffer = new byte[128 * 1024];
    int count;
    while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
    out.flush();
  }

  private void write(File source, Uri destination) throws IOException {
    try (InputStream in = new FileInputStream(source); OutputStream out = resolver.openOutputStream(destination, "wt")) {
      transfer(in, out);
    }
  }

  private static final class Changes {
    final List<Child> created = new ArrayList<>();
    final Map<Uri, File> backups = new LinkedHashMap<>();
    int fileCount;
  }

  int install(Uri parent, File stage, Set<String> confirmed) throws IOException {
    if (!stage.isDirectory()) throw new IOException("Missing import staging directory");
    File recovery = new File(context.getCacheDir(), "file_kit_recovery_" + UUID.randomUUID());
    if (!recovery.mkdir()) throw new IOException("Cannot create a backup directory");
    Changes changes = new Changes();
    boolean keepBackup = false;
    try {
      installChildren(asDocument(parent), stage, "", confirmed, recovery, changes);
      return changes.fileCount;
    } catch (Exception failure) {
      List<Exception> errors = new ArrayList<>();
      for (Map.Entry<Uri, File> backup : changes.backups.entrySet()) {
        try { write(backup.getValue(), backup.getKey()); } catch (Exception error) { errors.add(error); }
      }
      Collections.reverse(changes.created);
      for (Child created : changes.created) {
        try {
          if (created.directory && !children(created.uri).isEmpty()) throw new IOException("Directory changed: " + created.name);
          remove(created.uri);
        } catch (Exception error) { errors.add(error); }
      }
      if (!errors.isEmpty()) {
        keepBackup = true;
        IOException error = new IOException("Import interrupted. Recovery files: " + recovery, failure);
        for (Exception item : errors) error.addSuppressed(item);
        throw error;
      }
      throw failure;
    } finally {
      if (!keepBackup) {
        File[] files = recovery.listFiles();
        if (files != null) for (File f : files) f.delete();
        recovery.delete();
      }
    }
  }

  private void installChildren(Uri parent, File stage, String prefix, Set<String> confirmed,
                               File recovery, Changes changes) throws IOException {
    File[] staged = stage.listFiles();
    if (staged == null) throw new IOException("Cannot list staged files");
    for (File file : staged) {
      String name = file.getName();
      String relative = prefix + name;
      Child existing = find(children(parent), name);
      boolean folder = file.isDirectory();
      if (existing != null && existing.directory != folder) throw new IOException("Conflicting document type: " + relative);
      Uri target;
      if (existing == null) {
        String extension = name.substring(name.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
        String type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension);
        target = create(parent, name, folder ? Document.MIME_TYPE_DIR : type == null ? "application/octet-stream" : type);
        changes.created.add(new Child(target, relative, folder));
      } else {
        target = existing.uri;
        if (!folder) {
          if (!confirmed.contains(relative)) throw new IOException("Confirm overwrite: " + relative);
          File backup = File.createTempFile("backup_", ".data", recovery);
          try (InputStream in = resolver.openInputStream(target); OutputStream out = new FileOutputStream(backup)) {
            transfer(in, out);
          }
          // Keep a manifest with the original document URI if provider access is lost during rollback.
          try (Writer manifest = new OutputStreamWriter(new FileOutputStream(new File(recovery, "manifest.jsonl"), true), "UTF-8")) {
            manifest.write("[" + org.json.JSONObject.quote(target.toString()) + "," +
                org.json.JSONObject.quote(relative) + "," + org.json.JSONObject.quote(backup.getName()) + "]\n");
          }
          changes.backups.put(target, backup);
        }
      }
      if (folder) installChildren(target, file, relative + "/", confirmed, recovery, changes);
      else { write(file, target); changes.fileCount++; }
    }
  }
}
