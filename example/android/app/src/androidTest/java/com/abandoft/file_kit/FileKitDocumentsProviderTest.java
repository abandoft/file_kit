package com.abandoft.file_kit;

import android.content.Context;
import android.content.ContextWrapper;
import android.content.pm.ProviderInfo;
import android.database.Cursor;
import android.net.Uri;
import android.os.ParcelFileDescriptor;
import android.provider.DocumentsContract.Document;
import android.provider.DocumentsContract.Root;
import android.system.Os;
import androidx.test.platform.app.InstrumentationRegistry;
import java.io.*;
import java.util.*;
import org.junit.*;
import static org.junit.Assert.*;

/** Exercises the provider without starting a Flutter engine or changing saved demo shares. */
public final class FileKitDocumentsProviderTest {
  private Context context;
  private File scratch, directory;
  private FileKitDocumentsProvider provider;
  private final Set<Uri> revoked = new HashSet<>();

  @Before public void setup() throws Exception {
    Context app = InstrumentationRegistry.getInstrumentation().getTargetContext();
    scratch = new File(app.getCacheDir(), UUID.randomUUID().toString());
    directory = new File(scratch, "project");
    assertTrue(directory.mkdirs());
    context = new ContextWrapper(app) {
      @Override public File getNoBackupFilesDir() { return scratch; }
      @Override public void revokeUriPermission(Uri uri, int flags) { revoked.add(uri); }
    };
    assertTrue(SharedWorkspaces.enabled(context));
    provider = attach();
  }

  private FileKitDocumentsProvider attach() {
    ProviderInfo info = context.getPackageManager()
        .resolveContentProvider(SharedWorkspaces.authority(context), 0);
    FileKitDocumentsProvider instance = new FileKitDocumentsProvider();
    instance.attachInfo(context, info);
    return instance;
  }

  @After public void teardown() {
    if (scratch != null) clean(scratch);
  }

  private void clean(File file) {
    if (file.isDirectory()) for (File entry : file.listFiles()) clean(entry);
    assertTrue(file.delete());
  }

  private Map<String, String> entry(String id, File dir) {
    Map<String, String> item = new HashMap<>();
    item.put("id", id);
    item.put("name", "素材");
    item.put("path", dir.getPath());
    return item;
  }

  private String publish(File dir, boolean readOnly) throws Exception {
    SharedWorkspaces.replace(context, Collections.singletonList(entry("demo", dir)), readOnly);
    try (Cursor roots = provider.queryRoots(new String[]{Root.COLUMN_DOCUMENT_ID})) {
      assertTrue(roots.moveToFirst());
      try (Cursor children = provider.queryChildDocuments(roots.getString(0),
          new String[]{Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME}, (String) null)) {
        assertTrue(children.moveToFirst());
        assertEquals("素材", children.getString(1));
        return children.getString(0);
      }
    }
  }

  @Test public void coldStartEditsAndReadOnly() throws Exception {
    try (Cursor roots = provider.queryRoots(null)) { assertEquals(0, roots.getCount()); }
    String root = publish(directory, false);
    provider = attach();
    String folder = provider.createDocument(root, Document.MIME_TYPE_DIR, "textures");
    String id = provider.createDocument(folder, "text/plain", "a.txt");
    try (OutputStream stream = new ParcelFileDescriptor.AutoCloseOutputStream(
        provider.openDocument(id, "wt", null))) {
      stream.write(42);
    }
    String renamed = provider.renameDocument(id, "b.txt");
    assertTrue(provider.isChildDocument(root, renamed));
    if (android.os.Build.VERSION.SDK_INT >= 26) {
      assertEquals("workspaces", provider.findDocumentPath(null, renamed).getRootId());
      assertEquals(Arrays.asList(root, folder, renamed),
          provider.findDocumentPath(root, renamed).getPath());
      assertThrows(FileNotFoundException.class,
          () -> provider.findDocumentPath(root + "/text", renamed));
    }
    assertFalse(provider.isChildDocument(root + "/text", renamed));
    assertEquals(root, publish(directory, true));
    try (InputStream stream = new ParcelFileDescriptor.AutoCloseInputStream(
        provider.openDocument(renamed, "r", null))) {
      assertEquals(42, stream.read());
    }
    assertThrows(SecurityException.class, () -> provider.openDocument(renamed, "rw", null));
    assertThrows(SecurityException.class, () -> provider.deleteDocument(folder));
    assertThrows(SecurityException.class, () -> provider.renameDocument(renamed, "c"));
    assertThrows(SecurityException.class, () -> provider.createDocument(folder, "text/plain", "c"));
    publish(directory, false);
    assertThrows(SecurityException.class, () -> provider.deleteDocument(root));
    assertThrows(SecurityException.class, () -> provider.renameDocument(root, "bad"));
    provider.deleteDocument(folder);
    assertFalse(new File(directory, "textures").exists());
    assertTrue(revoked.contains(android.provider.DocumentsContract.buildDocumentUri(
        SharedWorkspaces.authority(context), renamed)));
  }

  @Test public void overlappingRootsDoNotReplaceExistingShares() throws Exception {
    String root = publish(directory, true);
    File nested = new File(directory, "textures");
    assertTrue(nested.mkdir());
    for (File conflict : Arrays.asList(nested, new File(directory, "."), directory.getCanonicalFile())) {
      assertThrows(IllegalArgumentException.class, () -> SharedWorkspaces.replace(context,
          Arrays.asList(entry("inner", conflict), entry("outer", directory)), false));
    }
    SharedWorkspaces current = SharedWorkspaces.load(context);
    assertTrue(current.readOnly);
    assertEquals(directory.getCanonicalFile(), current.resolve(root));
    File sibling = new File(scratch, "project2");
    assertTrue(sibling.mkdir());
    SharedWorkspaces.replace(context, Arrays.asList(entry("demo", directory), entry("two", sibling)), true);
    assertEquals(2, SharedWorkspaces.load(context).entries().size());
  }

  @Test public void writableGrantsRequireDirectoryCreateSupport() throws Exception {
    String root = publish(directory, true);
    try (Cursor row = provider.queryDocument(root, null)) {
      DirectoryGrants.checkDirectory(row, false);
      assertThrows(SecurityException.class, () -> DirectoryGrants.checkDirectory(row, true));
    }
    publish(directory, false);
    try (Cursor row = provider.queryDocument(root, null)) {
      DirectoryGrants.checkDirectory(row, true);
    }
  }

  @Test public void unsupportedChildDoesNotCausePartialDeletion() throws Exception {
    String root = publish(directory, false);
    String folder = provider.createDocument(root, Document.MIME_TYPE_DIR, "folder");
    provider.createDocument(folder, "text/plain", "keep.txt");
    File target = new File(scratch, "outside");
    assertTrue(target.createNewFile());
    Os.symlink(target.getPath(), new File(directory, "folder/link").getPath());
    assertThrows(FileNotFoundException.class, () -> provider.deleteDocument(folder));
    assertTrue(new File(directory, "folder/keep.txt").exists());
    assertTrue(target.exists());
  }

  @Test public void containmentAndRevocation() throws Exception {
    String root = publish(directory, false);
    File outside = new File(scratch, "private.txt");
    assertTrue(outside.createNewFile());
    Os.symlink(outside.getPath(), new File(directory, "link").getPath());
    assertThrows(FileNotFoundException.class, () -> provider.queryDocument(root + "/../private.txt", null));
    assertThrows(FileNotFoundException.class, () -> provider.openDocument(root + "/link", "r", null));
    assertThrows(FileNotFoundException.class,
        () -> provider.createDocument(root, "text/plain", "../invalid"));
    try (Cursor children = provider.queryChildDocuments(root, null, (String) null)) {
      assertEquals(0, children.getCount());
    }
    String file = provider.createDocument(root, "text/plain", "keep.txt");
    assertThrows(FileNotFoundException.class,
        () -> provider.createDocument(root, "text/plain", "keep.txt"));
    File other = new File(scratch, "other");
    assertTrue(other.mkdir());
    assertNotEquals(root, publish(other, false));
    assertThrows(FileNotFoundException.class, () -> provider.queryDocument(file, null));
    String current = publish(directory, false);
    assertNotEquals(root, current);
    SharedWorkspaces.replace(context, Collections.emptyList(), false);
    assertThrows(FileNotFoundException.class, () -> provider.queryDocument(current, null));
    assertTrue(new File(directory, "keep.txt").exists());
    assertTrue(outside.exists());
  }
}
