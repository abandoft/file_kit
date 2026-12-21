package com.abandoft.file_kit;

import android.content.Context;
import android.content.Intent;
import android.content.pm.ProviderInfo;
import android.content.pm.ResolveInfo;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;
import android.util.AtomicFile;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import org.json.*;

/** Private, non-backed-up registry shared with the provider before Flutter starts. */
final class SharedWorkspaces {
  static final class Root {
    final String id, name, token;
    final File dir;
    Root(String id, String name, String token, File dir) {
      this.id = id;
      this.name = name;
      this.token = token;
      this.dir = dir;
    }
  }

  final Map<String, Root> roots = new LinkedHashMap<>();
  boolean readOnly = true;
  String container = UUID.randomUUID().toString();

  static String authority(Context context) {
    return context.getPackageName() + ".file_kit.documents";
  }

  static boolean enabled(Context context) {
    // A provider with the right authority but no SAF intent filter is invisible to Files.
    Intent intent = new Intent(DocumentsContract.PROVIDER_INTERFACE).setPackage(context.getPackageName());
    for (ResolveInfo match : context.getPackageManager().queryIntentContentProviders(intent, 0)) {
      ProviderInfo info = match.providerInfo;
      if (info != null && authority(context).equals(info.authority) &&
          FileKitDocumentsProvider.class.getName().equals(info.name) && info.exported &&
          info.grantUriPermissions && "android.permission.MANAGE_DOCUMENTS".equals(info.readPermission)
          && "android.permission.MANAGE_DOCUMENTS".equals(info.writePermission)) return true;
    }
    return false;
  }

  private static AtomicFile registry(Context context) {
    return new AtomicFile(new File(context.getNoBackupFilesDir(), "file_kit_workspaces.json"));
  }

  static synchronized SharedWorkspaces load(Context context) throws FileNotFoundException {
    SharedWorkspaces result = new SharedWorkspaces();
    try {
      JSONObject state = new JSONObject(new String(registry(context).readFully(), StandardCharsets.UTF_8));
      result.readOnly = state.getBoolean("readOnly");
      result.container = state.getString("container");
      JSONArray entries = state.getJSONArray("roots");
      for (int i = 0; i < entries.length(); i++) {
        JSONObject item = entries.getJSONObject(i);
        String token = item.getString("token");
        result.roots.put(token, new Root(item.getString("id"), item.getString("name"), token,
            new File(item.getString("path"))));
      }
    } catch (FileNotFoundException absent) {
      return result;
    } catch (IOException | JSONException error) {
      throw new FileNotFoundException("Cannot read file_kit workspace registry");
    }
    return result;
  }

  List<Map<String, String>> entries() {
    List<Map<String, String>> entries = new ArrayList<>();
    for (Root root : roots.values()) {
      Map<String, String> entry = new HashMap<>();
      entry.put("id", root.id);
      entry.put("name", root.name);
      entry.put("path", root.dir.getPath());
      entries.add(entry);
    }
    return entries;
  }

  static synchronized Void replace(Context context, List<Map<String, String>> entries,
      boolean readOnly) throws IOException, JSONException {
    if (!entries.isEmpty() && !enabled(context)) {
      throw new IllegalStateException("Register FileKitDocumentsProvider in AndroidManifest.xml first.");
    }
    SharedWorkspaces old = load(context);
    Map<String, Root> previous = new HashMap<>();
    for (Root root : old.roots.values()) previous.put(root.id, root);
    File appData = new File(context.getApplicationInfo().dataDir).getCanonicalFile();
    Set<File> reserved = new HashSet<>(Arrays.asList(appData,
        context.getNoBackupFilesDir().getCanonicalFile(), context.getFilesDir().getCanonicalFile(),
        context.getCacheDir().getCanonicalFile(), context.getCodeCacheDir().getCanonicalFile(),
        android.os.Environment.getExternalStorageDirectory().getCanonicalFile()));
    Set<File> directories = new HashSet<>();
    Set<String> ids = new HashSet<>();
    Set<String> tokens = new HashSet<>();
    JSONArray roots = new JSONArray();
    for (Map<String, String> entry : entries) {
      String id = entry.get("id"), name = entry.get("name");
      File requested = new File(entry.get("path"));
      validateName(name);
      File dir = requested.getCanonicalFile();
      if (id == null || id.trim().isEmpty() || !ids.add(id) || !requested.isAbsolute() ||
          dir.getParentFile() == null || !dir.isDirectory() || !dir.canRead() ||
          appData.getPath().startsWith(dir + "/") || reserved.contains(dir) || !directories.add(dir)) {
        throw new IllegalArgumentException("Expected a unique id and dedicated, readable directory");
      }
      checkEntry(requested);
      Root before = previous.get(id);
      String token = before != null && before.dir.equals(dir) ? before.token : UUID.randomUUID().toString();
      tokens.add(token);
      roots.put(new JSONObject().put("id", id).put("name", name)
          .put("path", dir.getPath()).put("token", token));
    }
    // Otherwise a protected root could be renamed or deleted through its parent.
    for (File dir : directories) {
      for (File parent = dir.getParentFile(); parent != null; parent = parent.getParentFile()) {
        if (directories.contains(parent)) {
          throw new IllegalArgumentException("Shared workspaces must not overlap");
        }
      }
    }
    // A grant for the virtual container must never include newly added roots.
    String container = tokens.equals(old.roots.keySet()) ? old.container : UUID.randomUUID().toString();
    JSONObject state = new JSONObject().put("readOnly", readOnly).put("container", container)
        .put("roots", roots);
    AtomicFile file = registry(context);
    FileOutputStream stream = file.startWrite();
    try {
      stream.write(state.toString().getBytes(StandardCharsets.UTF_8));
      file.finishWrite(stream);
    } catch (IOException error) {
      file.failWrite(stream);
      throw error;
    }
    String authority = authority(context);
    context.getContentResolver().notifyChange(DocumentsContract.buildRootsUri(authority), null);
    for (String parent : new HashSet<>(Arrays.asList(old.container, container))) {
      context.getContentResolver().notifyChange(
          DocumentsContract.buildChildDocumentsUri(authority, parent), null);
    }
    return null;
  }

  static void validateName(String name) throws FileNotFoundException {
    if (name == null || name.trim().isEmpty() || ".".equals(name) || "..".equals(name) ||
        name.indexOf('/') >= 0 || name.indexOf('\\') >= 0 || name.indexOf('\0') >= 0) {
      throw new FileNotFoundException("Invalid document name");
    }
  }

  static void checkEntry(File file) throws FileNotFoundException {
    try {
      int mode = Os.lstat(file.getPath()).st_mode;
      if (!OsConstants.S_ISDIR(mode) && !OsConstants.S_ISREG(mode)) {
        throw new FileNotFoundException("Links and special files cannot be shared");
      }
    } catch (ErrnoException e) {
      throw new FileNotFoundException("Document unavailable");
    }
  }

  File resolve(String documentId) throws FileNotFoundException {
    String[] parts = documentId.split("/", -1);
    Root root = roots.get(parts[0]);
    if (root == null) throw new FileNotFoundException("Unknown workspace");
    File file = root.dir;
    checkEntry(file);
    if (!file.isDirectory()) throw new FileNotFoundException("Workspace unavailable");
    for (int i = 1; i < parts.length; i++) {
      validateName(parts[i]);
      file = new File(file, parts[i]);
      checkEntry(file);
    }
    try {
      if (!file.getCanonicalFile().equals(file)) throw new FileNotFoundException();
    } catch (IOException e) {
      throw new FileNotFoundException("Document outside workspace");
    }
    return file;
  }

  Uri directoryUri(Context context, String path) throws IOException {
    File dir = new File(path);
    if (!dir.isAbsolute() || !dir.isDirectory()) return null;
    String canonical = dir.getCanonicalPath();
    for (Root root : roots.values()) {
      String base = root.dir.getPath();
      if (canonical.equals(base) || canonical.startsWith(base + "/")) {
        String id = root.token + canonical.substring(base.length());
        resolve(id);
        return DocumentsContract.buildDocumentUri(authority(context), id);
      }
    }
    return null;
  }
}
