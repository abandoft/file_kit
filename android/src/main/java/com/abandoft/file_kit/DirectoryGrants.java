package com.abandoft.file_kit;

import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import java.io.IOException;
import java.util.Map;

/** Keeps SAF tree URIs, including the distinction between owned and pre-existing grants. */
final class DirectoryGrants {
  private static final int READ = Intent.FLAG_GRANT_READ_URI_PERMISSION;
  private static final int WRITE = Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
  private final ContentResolver resolver;
  private final SharedPreferences saved;

  DirectoryGrants(Context context) {
    resolver = context.getContentResolver();
    saved = context.getSharedPreferences("file_kit_directory_grants", Context.MODE_PRIVATE);
  }

  private int persisted(Uri uri) {
    for (UriPermission permission : resolver.getPersistedUriPermissions()) {
      if (permission.getUri().equals(uri)) {
        return (permission.isReadPermission() ? READ : 0) | (permission.isWritePermission() ? WRITE : 0);
      }
    }
    return 0;
  }

  private void check(Uri uri, int flags) throws IOException {
    if ((persisted(uri) & flags) != flags) throw new SecurityException("Persistent access unavailable");
    Uri root = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri));
    String[] projection = {Document.COLUMN_MIME_TYPE, Document.COLUMN_FLAGS};
    try (Cursor cursor = resolver.query(root, projection, null, null, null)) {
      checkDirectory(cursor, (flags & WRITE) != 0);
    }
  }

  static void checkDirectory(Cursor cursor, boolean writable) throws IOException {
    if (cursor == null || !cursor.moveToFirst() ||
        !Document.MIME_TYPE_DIR.equals(cursor.getString(cursor.getColumnIndexOrThrow(Document.COLUMN_MIME_TYPE)))) {
      throw new IOException("Selected directory unavailable");
    }
    // A write URI grant alone does not mean the provider allows new children.
    int column = cursor.getColumnIndex(Document.COLUMN_FLAGS);
    if (writable && (column < 0 || (cursor.getInt(column) & Document.FLAG_DIR_SUPPORTS_CREATE) == 0)) {
      throw new SecurityException("Selected directory does not allow creating files");
    }
  }

  String save(String key, Uri uri, int offered, boolean writable) throws IOException {
    synchronized (DirectoryGrants.class) {
      int flags = READ | (writable ? WRITE : 0);
      if ((offered & flags) != flags) throw new SecurityException("Requested access was not granted");
      String old = saved.getString("uri:" + key, null);
      int before = persisted(uri);
      int owned = saved.getInt("owned:" + uri, 0) & before;
      int added = flags & ~before;
      if (added != 0) resolver.takePersistableUriPermission(uri, added);
      try {
        check(uri, flags);
        if (!saved.edit().putString("uri:" + key, uri.toString()).putInt("flags:" + key, flags)
            .putInt("owned:" + uri, owned | added).commit()) {
          throw new IOException("Cannot save directory grant");
        }
      } catch (IOException | RuntimeException failure) {
        release(uri, added);
        throw failure;
      }
      if (old != null) trim(old);
      return uri.toString();
    }
  }

  String restore(String key) throws IOException {
    synchronized (DirectoryGrants.class) {
      String uri = saved.getString("uri:" + key, null);
      if (uri != null) check(Uri.parse(uri), saved.getInt("flags:" + key, READ));
      return uri;
    }
  }

  Void revoke(String key) throws IOException {
    synchronized (DirectoryGrants.class) {
      String uri = saved.getString("uri:" + key, null);
      if (uri == null) return null;
      if (!saved.edit().remove("uri:" + key).remove("flags:" + key).commit()) {
        throw new IOException("Cannot forget directory grant");
      }
      trim(uri);
      return null;
    }
  }

  private void trim(String uri) {
    int needed = 0;
    for (Map.Entry<String, ?> item : saved.getAll().entrySet()) {
      if (item.getKey().startsWith("uri:") && uri.equals(item.getValue())) {
        needed |= saved.getInt("flags:" + item.getKey().substring(4), READ);
      }
    }
    int owned = saved.getInt("owned:" + uri, 0);
    release(Uri.parse(uri), owned & ~needed);
    if (needed == 0) saved.edit().remove("owned:" + uri).apply();
    else saved.edit().putInt("owned:" + uri, owned & needed).apply();
  }

  private void release(Uri uri, int flags) {
    int current = persisted(uri) & flags;
    if (current == 0) return;
    try { resolver.releasePersistableUriPermission(uri, current); }
    catch (SecurityException ignored) { /* Already revoked by the user. */ }
  }
}
