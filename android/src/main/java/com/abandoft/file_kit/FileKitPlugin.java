package com.abandoft.file_kit;

import android.app.Activity;
import android.content.ClipDescription;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.provider.OpenableColumns;
import android.webkit.MimeTypeMap;
import java.io.*;
import java.util.*;
import java.util.concurrent.*;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/** System SAF implementation. No all-files/media/storage permissions needed. */
public final class FileKitPlugin implements FlutterPlugin, ActivityAware,
    MethodChannel.MethodCallHandler, PluginRegistry.ActivityResultListener {
  private static final int REQUEST = 50761;
  private Context context;
  private ActivityPluginBinding activityBinding;
  private MethodChannel channel;
  private final Handler main = new Handler(Looper.getMainLooper());
  private final ExecutorService io = Executors.newSingleThreadExecutor();
  private final Set<String> owned = Collections.synchronizedSet(new HashSet<>());
  private final Map<Long, DocumentReader> readers = new HashMap<>();
  private long nextReader;
  private Pending pending;
  private static final class Pending {
    final MethodCall call; final MethodChannel.Result result;
    Pending(MethodCall call, MethodChannel.Result result) { this.call = call; this.result = result; }
  }
  @Override public void onAttachedToEngine(FlutterPluginBinding binding) {
    context = binding.getApplicationContext();
    channel = new MethodChannel(binding.getBinaryMessenger(), "com.abandoft.file_kit");
    channel.setMethodCallHandler(this);
  }
  @Override public void onDetachedFromEngine(FlutterPluginBinding binding) {
    abort(); channel.setMethodCallHandler(null); channel = null;
    io.execute(() -> {
      for (DocumentReader reader : readers.values()) try { reader.close(); } catch (IOException ignored) {}
      readers.clear();
      for (String path : new ArrayList<>(owned)) release(path);
    });
  }
  @Override public void onAttachedToActivity(ActivityPluginBinding binding) {
    activityBinding = binding; binding.addActivityResultListener(this);
  }
  @Override public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) { onAttachedToActivity(binding); }
  @Override public void onDetachedFromActivityForConfigChanges() { detach(); }
  @Override public void onDetachedFromActivity() { detach(); abort(); }
  private void detach() {
    if (activityBinding != null) activityBinding.removeActivityResultListener(this);
    activityBinding = null;
  }
  private void abort() {
    if (pending != null) { Pending old = pending; pending = null; old.result.error("ACTIVITY_GONE", "File dialog closed with the activity.", null); }
  }
  @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
    switch (call.method) {
      case "getStorageCapabilities": worker(result, () -> {
        Map<String, Boolean> caps = new HashMap<>();
        caps.put("pickDirectory", true);
        caps.put("persistDirectory", true);
        caps.put("shareWorkspaces", SharedWorkspaces.enabled(context));
        caps.put("openInFileManager", true);
        return caps;
      }); return;
      case "setSharedWorkspaces": worker(result, () -> SharedWorkspaces.replace(context,
          call.argument("workspaces"), Boolean.TRUE.equals(call.argument("readOnly")))); return;
      case "getSharedWorkspaces": worker(result, () -> SharedWorkspaces.load(context).entries()); return;
      case "restoreDirectoryAccess": worker(result, () ->
          new DirectoryGrants(context).restore(call.argument("key"))); return;
      case "revokeDirectoryAccess": worker(result, () ->
          new DirectoryGrants(context).revoke(call.argument("key"))); return;
      case "releaseDirectoryAccess": result.success(null); return;
      case "openInFileManager": openDirectory(call.argument("path"), result); return;
      case "openDocumentRead": worker(result, () -> {
        InputStream stream = context.getContentResolver().openInputStream(documentUri(Uri.parse(call.argument("uri"))));
        if (stream == null) throw new IOException("Cannot open document");
        long handle = ++nextReader;
        Number start = call.argument("start"), end = call.argument("end");
        readers.put(handle, new DocumentReader(stream, start.longValue(), end == null ? null : end.longValue()));
        return handle;
      }); return;
      case "readDocumentChunk": worker(result, () -> {
        Number handle = call.argument("handle");
        DocumentReader reader = readers.get(handle.longValue());
        if (reader == null) throw new IOException("File stream is closed");
        return reader.next();
      }); return;
      case "closeDocumentRead": worker(result, () -> {
        Number handle = call.argument("handle");
        DocumentReader reader = readers.remove(handle.longValue());
        if (reader != null) reader.close();
        return null;
      }); return;
      case "createDocumentFolder": worker(result, () ->
          new DocumentTree(context).createFolder(Uri.parse(call.argument("uri")), call.argument("name")).toString()); return;
      case "installDocumentFiles": worker(result, () ->
          new DocumentTree(context).install(Uri.parse(call.argument("uri")), new File((String)call.argument("staging")),
              new HashSet<String>(call.argument("confirmed")))); return;
      case "documentInfo": worker(result, () -> documentInfo(Uri.parse(call.argument("uri")),
          Boolean.TRUE.equals(call.argument("checkReadable")))); return;
      case "listDirectory": worker(result, () -> listDirectory(Uri.parse(call.argument("uri")))); return;
      case "releasePickedFiles": worker(result, () -> {
        List<String> paths = call.argument("paths");
        if (paths != null) for (String path : paths) release(path);
        return null;
      }); return;
      case "materialize": worker(result, () -> materialize(Uri.parse(call.argument("uri")))); return;
      case "copyFile": worker(result, () -> { copy(call.argument("sourcePath"), Uri.parse(call.argument("destination"))); return null; }); return;
      case "openFiles": case "getDirectoryPaths": case "pickPersistentDirectory":
      case "getSaveLocation": case "saveFile": break;
      default: result.notImplemented(); return;
    }
    if (pending != null) { result.error("BUSY", "Another file dialog is open.", null); return; }
    if (activityBinding == null) { result.error("NO_ACTIVITY", "No foreground activity.", null); return; }
    try {
      Intent intent;
      boolean persistent = call.method.equals("pickPersistentDirectory");
      if (call.method.equals("getDirectoryPaths") || persistent) {
        intent = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);
      } else if (call.method.equals("openFiles")) {
        intent = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE);
        List<String> mimes = mimeTypes(call);
        intent.setType(mimes.size() == 1 ? mimes.get(0) : "*/*");
        if (mimes.size() > 1) intent.putExtra(Intent.EXTRA_MIME_TYPES, mimes.toArray(new String[0]));
        intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, Boolean.TRUE.equals(call.argument("multiple")));
      } else {
        String name = call.argument("fileName");
        if (name == null) name = "untitled";
        validName(name);
        if (call.method.equals("saveFile") && !new File((String)call.argument("sourcePath")).isFile()) throw new IOException("Source file is unavailable.");
        intent = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
          .setType(mime(name)).putExtra(Intent.EXTRA_TITLE, name);
      }
      intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
      if (!persistent || Boolean.TRUE.equals(call.argument("writable"))) {
        intent.addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
      }
      String initial = call.argument("initialDirectory");
      if (Build.VERSION.SDK_INT >= 26 && initial != null) {
        Uri location = initialDirectoryUri(initial);
        if (location != null) intent.putExtra(DocumentsContract.EXTRA_INITIAL_URI, location);
      }
      pending = new Pending(call, result);
      activityBinding.getActivity().startActivityForResult(intent, REQUEST);
    } catch (Exception error) { pending = null; error(result, "PICKER", error); }
  }
  @Override public boolean onActivityResult(int request, int code, Intent data) {
    if (request != REQUEST || pending == null) return false;
    final Pending operation = pending;
    if (code != Activity.RESULT_OK || data == null) { finish(operation, operation.call.method.equals("openFiles") || operation.call.method.equals("getDirectoryPaths") ? Collections.emptyList() : null, null); return true; }
    final List<Uri> uris = new ArrayList<>();
    if (data.getClipData() != null) for (int i=0; i<data.getClipData().getItemCount(); i++) uris.add(data.getClipData().getItemAt(i).getUri());
    else if (data.getData() != null) uris.add(data.getData());
    final int flags = data.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
    io.execute(() -> {
      final List<String> copies = new ArrayList<>();
      try {
        if (operation.call.method.equals("getDirectoryPaths") || operation.call.method.equals("getSaveLocation")) {
          for (Uri uri : uris) try { context.getContentResolver().takePersistableUriPermission(uri, flags); } catch (SecurityException ignored) { /* Some providers grant session access only. */ }
        }
        Object answer;
        switch (operation.call.method) {
          case "pickPersistentDirectory":
            answer = uris.isEmpty() ? null : new DirectoryGrants(context).save(
                operation.call.argument("key"), uris.get(0), flags,
                Boolean.TRUE.equals(operation.call.argument("writable")));
            break;
          case "openFiles":
            List<Map<String, Object>> files = new ArrayList<>();
            for (Uri uri : uris) {
              Map<String, Object> info = documentInfo(uri, false);
              if (info == null) info = new HashMap<>();
              info.put("uri", uri.toString());
              info.put("mimeType", context.getContentResolver().getType(uri));
              if (!acceptsFile(operation.call, (String)info.get("name"), (String)info.get("mimeType"))) {
                throw new IOException("The selected document does not match the requested file types.");
              }
              if (!Boolean.TRUE.equals(operation.call.argument("preferStreaming"))) {
                String path = materialize(uri);
                copies.add(path);
                info.put("path", path);
              }
              files.add(info);
            }
            answer = files; break;
          case "getDirectoryPaths":
            List<String> directories = new ArrayList<>();
            for (Uri uri : uris) {
              String path = Boolean.TRUE.equals(operation.call.argument("preferLocalPath")) ? readableDirectoryPath(uri) : null;
              directories.add(path == null ? uri.toString() : path);
            }
            answer = directories; break;
          case "saveFile":
            if (uris.isEmpty()) { answer = null; break; }
            copy(operation.call.argument("sourcePath"), uris.get(0)); answer = uris.get(0).toString(); break;
          default: answer = uris.isEmpty() ? null : uris.get(0).toString();
        }
        main.post(() -> {
          if (pending != operation) { io.execute(() -> { for (String path : copies) release(path); }); return; }
          pending = null;
          operation.result.success(answer);
        });
      } catch (Exception failure) { for (String path : copies) release(path); finish(operation, null, failure); }
    });
    return true;
  }
  private void finish(Pending operation, Object value, Exception failure) {
    main.post(() -> { if (pending != operation) return; pending = null;
      if (failure == null) operation.result.success(value); else error(operation.result, "IO", failure);
    });
  }
  private void worker(MethodChannel.Result result, Callable<Object> action) {
    io.execute(() -> { try { Object value=action.call(); main.post(() -> result.success(value)); }
      catch (Exception failure) { main.post(() -> error(result, "IO", failure)); } });
  }
  private void error(MethodChannel.Result result, String stage, Exception failure) {
    result.error(failure instanceof SecurityException ? "PERMISSION_DENIED" : "FILE_" + stage,
      failure.getMessage(), failure.getClass().getSimpleName());
  }
  private void openDirectory(String path, MethodChannel.Result result) {
    io.execute(() -> {
      try {
        Uri uri;
        if (path.startsWith("content://")) {
          uri = documentUri(Uri.parse(path));
          if (!DocumentsContract.Document.MIME_TYPE_DIR.equals(context.getContentResolver().getType(uri))) {
            main.post(() -> result.success(false));
            return;
          }
        } else {
          uri = SharedWorkspaces.enabled(context)
              ? SharedWorkspaces.load(context).directoryUri(context, path) : null;
        }
        main.post(() -> {
          if (uri == null || activityBinding == null) { result.success(false); return; }
          try {
            // Files may otherwise resume an old window that navigated away from this URI.
            activityBinding.getActivity().startActivity(new Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT | Intent.FLAG_ACTIVITY_MULTIPLE_TASK |
                    Intent.FLAG_GRANT_READ_URI_PERMISSION));
            result.success(true);
          } catch (android.content.ActivityNotFoundException | SecurityException unavailable) {
            result.success(false);
          }
        });
      } catch (IOException | IllegalArgumentException | SecurityException unavailable) {
        main.post(() -> result.success(false));
      }
    });
  }
  private Uri initialDirectoryUri(String initial) throws IOException {
    Uri uri = Uri.parse(initial);
    if ("content".equals(uri.getScheme())) return documentUri(uri);
    if (uri.getScheme() != null && !"file".equals(uri.getScheme())) return null;
    String path = uri.getScheme() == null ? initial : uri.getPath();
    if (path == null || !new File(path).isAbsolute()) return null;
    String dir = new File(path).getCanonicalPath();
    String base = android.os.Environment.getExternalStorageDirectory().getCanonicalPath();
    if (!dir.equals(base) && !dir.startsWith(base + File.separator)) return null;
    String relative = dir.equals(base) ? "" : dir.substring(base.length() + 1);
    return DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "primary:" + relative);
  }

  private String readableDirectoryPath(Uri uri) throws IOException {
    if (!"com.android.externalstorage.documents".equals(uri.getAuthority())) return null;
    String id = DocumentsContract.getTreeDocumentId(uri);
    if (!id.startsWith("primary:")) return null;
    File base = android.os.Environment.getExternalStorageDirectory().getCanonicalFile();
    File dir = new File(base, id.substring("primary:".length())).getCanonicalFile();
    if (!dir.equals(base) && !dir.getPath().startsWith(base.getPath() + File.separator)) return null;
    String[] localNames = dir.list();
    if (localNames == null) return null;
    Set<String> visible = new HashSet<>(Arrays.asList(localNames));
    // Scoped storage can make a real directory look empty to java.io.File.
    try {
      for (Map<String, Object> entry : listDirectory(uri)) {
        if (!visible.contains(entry.get("name"))) return null;
      }
    } catch (IOException | SecurityException unavailable) {
      return null;
    }
    return dir.getPath();
  }

  private Uri documentUri(Uri uri) {
    List<String> segments = uri.getPathSegments();
    if (segments.size() == 2 && "tree".equals(segments.get(0))) {
      return DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri));
    }
    return uri;
  }

  private Map<String, Object> documentInfo(Uri original, boolean checkReadable) throws IOException {
    Uri uri = documentUri(original);
    ContentResolver resolver = context.getContentResolver();
    try (Cursor cursor = resolver.query(uri, null, null, null, null)) {
      if (cursor == null || !cursor.moveToFirst()) return null;
      int name = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
      Map<String, Object> info = new HashMap<>();
      info.put("name", name < 0 ? null : cursor.getString(name));
      boolean directory = DocumentsContract.Document.MIME_TYPE_DIR.equals(resolver.getType(uri));
      info.put("isDirectory", directory);
      int size = cursor.getColumnIndex(OpenableColumns.SIZE);
      int modified = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED);
      if (size >= 0 && !cursor.isNull(size) && cursor.getLong(size) >= 0) info.put("size", cursor.getLong(size));
      if (modified >= 0 && !cursor.isNull(modified) && cursor.getLong(modified) > 0) info.put("modifiedMillis", cursor.getLong(modified));
      if (checkReadable) {
        if (directory) {
          info.put("canRead", true);
        } else {
          try (InputStream input = resolver.openInputStream(uri)) {
            info.put("canRead", input != null);
          } catch (FileNotFoundException | SecurityException denied) {
            info.put("canRead", false);
          }
        }
      }
      return info;
    } catch (SecurityException denied) { return null; }
  }

  private List<Map<String, Object>> listDirectory(Uri original) throws IOException {
    Uri parent = documentUri(original);
    String id = DocumentsContract.getDocumentId(parent);
    boolean tree = "tree".equals(parent.getPathSegments().get(0));
    Uri children = tree ? DocumentsContract.buildChildDocumentsUriUsingTree(parent, id)
        : DocumentsContract.buildChildDocumentsUri(parent.getAuthority(), id);
    String[] columns = {DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE};
    List<Map<String, Object>> entries = new ArrayList<>();
    try (Cursor cursor = context.getContentResolver().query(children, columns, null, null, null)) {
      if (cursor == null) throw new IOException("Cannot list selected directory");
      while (cursor.moveToNext()) {
        String childId = cursor.getString(0);
        Uri child = tree ? DocumentsContract.buildDocumentUriUsingTree(parent, childId)
            : DocumentsContract.buildDocumentUri(parent.getAuthority(), childId);
        Map<String, Object> entry = new HashMap<>();
        entry.put("uri", child.toString());
        entry.put("name", cursor.getString(1));
        entry.put("mimeType", cursor.getString(2));
        entry.put("isDirectory", DocumentsContract.Document.MIME_TYPE_DIR.equals(cursor.getString(2)));
        entries.add(entry);
      }
    }
    return entries;
  }

  private String materialize(Uri uri) throws IOException {
    String name = null;
    try (Cursor cursor = context.getContentResolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
      if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
    }
    if (name == null || name.isEmpty()) name = "document";
    validName(name);
    File folder = new File(context.getCacheDir(), "file_kit_pick_" + UUID.randomUUID());
    if (!folder.mkdir()) throw new IOException("Cannot create import cache.");
    File file = new File(folder, name);
    try (InputStream input = context.getContentResolver().openInputStream(uri); FileOutputStream output = new FileOutputStream(file)) {
      if (input == null) throw new IOException("Cannot open selected document.");
      transfer(input, output); output.getFD().sync();
      owned.add(file.getAbsolutePath()); return file.getAbsolutePath();
    } catch (Exception error) { file.delete(); folder.delete(); throw error; }
  }
  private void copy(String sourcePath, Uri target) throws IOException {
    File source = new File(sourcePath);
    try (InputStream input = new FileInputStream(source); OutputStream output = context.getContentResolver().openOutputStream(target, "wt")) {
      if (output == null) throw new IOException("Cannot open destination document.");
      long bytes = transfer(input, output); output.flush();
      if (bytes != source.length()) throw new IOException("Incomplete file copy.");
    }
  }
  private long transfer(InputStream input, OutputStream output) throws IOException {
    byte[] buffer = new byte[1024 * 1024]; long total = 0; int read;
    while ((read = input.read(buffer)) != -1) { output.write(buffer, 0, read); total += read; }
    return total;
  }
  private void release(String path) {
    if (!owned.remove(path)) return;
    File file = new File(path); if (file.delete()) file.getParentFile().delete();
  }
  private void validName(String name) {
    if (name.isEmpty() || name.equals(".") || name.equals("..") || name.matches(".*[\\\\/\\x00-\\x1f].*")) throw new IllegalArgumentException("Invalid file name.");
  }
  private String mime(String name) {
    int dot = name.lastIndexOf('.');
    String type = dot < 0 ? null : MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substring(dot+1).toLowerCase(Locale.ROOT));
    return type == null ? "application/octet-stream" : type;
  }
  private List<String> mimeTypes(MethodCall call) {
    List<Map<String,Object>> groups = call.argument("groups");
    Set<String> result = new LinkedHashSet<>();
    if (groups != null) for (Map<String,Object> group : groups) {
      List<?> mimes = (List<?>)group.get("mimeTypes"); List<?> extensions = (List<?>)group.get("extensions");
      if ((mimes == null || mimes.isEmpty()) && (extensions == null || extensions.isEmpty())) return Collections.emptyList();
      if (mimes != null) for (Object item : mimes) result.add(item.toString());
      if (extensions != null) for (Object item : extensions) {
        String type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(item.toString().toLowerCase(Locale.ROOT));
        // A custom suffix can have any provider-defined MIME type. Leave the
        // chooser open to it and check the result's display name after selection.
        if (type == null) return Collections.emptyList();
        result.add(type);
      }
    }
    return new ArrayList<>(result);
  }

  private boolean acceptsFile(MethodCall call, String displayName, String mime) {
    List<Map<String,Object>> groups = call.argument("groups");
    if (groups == null || groups.isEmpty()) return true;
    String name = displayName == null ? "" : displayName.toLowerCase(Locale.ROOT);
    for (Map<String,Object> group : groups) {
      List<?> mimes = (List<?>)group.get("mimeTypes");
      List<?> extensions = (List<?>)group.get("extensions");
      if ((mimes == null || mimes.isEmpty()) && (extensions == null || extensions.isEmpty())) return true;
      if (mimes != null) for (Object value : mimes) {
        String filter = value.toString();
        if ("*/*".equals(filter) || (mime != null && ClipDescription.compareMimeTypes(
            Intent.normalizeMimeType(mime), filter.toLowerCase(Locale.ROOT)))) return true;
      }
      if (extensions != null) for (Object value : extensions) {
        String extension = value.toString().toLowerCase(Locale.ROOT);
        if (name.endsWith("." + extension)) return true;
        String knownType = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension);
        if (knownType != null && knownType.equalsIgnoreCase(mime)) return true;
      }
    }
    return false;
  }
}
