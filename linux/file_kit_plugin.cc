#include "include/file_kit/file_kit_plugin.h"
#include <gtk/gtk.h>
#include <cstring>

typedef struct _FileKitPlugin {
  GObject parent_instance;
  FlPluginRegistrar* registrar;
  FlMethodCall* pending;
  GtkFileChooserNative* dialog;
  gboolean save;
} FileKitPlugin;
typedef struct _FileKitPluginClass { GObjectClass parent_class; } FileKitPluginClass;
G_DEFINE_TYPE(FileKitPlugin, file_kit_plugin, G_TYPE_OBJECT)

static FlValue* lookup(FlValue* map, const char* key) {
  return map && fl_value_get_type(map) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(map, key) : nullptr;
}
static const char* string(FlValue* map, const char* key) {
  FlValue* value = lookup(map, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_STRING ? fl_value_get_string(value) : nullptr;
}
static bool boolean(FlValue* map, const char* key, bool fallback = false) {
  FlValue* value = lookup(map, key);
  return value && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL ? fl_value_get_bool(value) : fallback;
}
static void response(GtkNativeDialog* dialog, gint code, gpointer data) {
  auto* self = static_cast<FileKitPlugin*>(data);
  if (!self->pending) return;
  FlValue* value = self->save ? fl_value_new_null() : fl_value_new_list();
  if (code == GTK_RESPONSE_ACCEPT) {
    if (self->save) {
      gchar* path = gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
      fl_value_unref(value);
      value = path ? fl_value_new_map() : fl_value_new_null();
      if (path) {
        fl_value_set_string_take(value, "path", fl_value_new_string(path));
        GtkFileFilter* selected = gtk_file_chooser_get_filter(GTK_FILE_CHOOSER(dialog));
        GSList* filters = gtk_file_chooser_list_filters(GTK_FILE_CHOOSER(dialog));
        gint index = g_slist_index(filters, selected);
        if (index >= 0) fl_value_set_string_take(value, "filterIndex", fl_value_new_int(index));
        g_slist_free(filters);
      }
      g_free(path);
    } else {
      GSList* paths = gtk_file_chooser_get_filenames(GTK_FILE_CHOOSER(dialog));
      for (auto* item = paths; item; item = item->next) fl_value_append_take(value, fl_value_new_string(static_cast<const gchar*>(item->data)));
      g_slist_free_full(paths, g_free);
    }
  }
  fl_method_call_respond_success(self->pending, value, nullptr);
  fl_value_unref(value);
  g_clear_object(&self->pending);
  gtk_native_dialog_destroy(dialog);
  g_clear_object(&self->dialog);
}
static void method(FlMethodChannel*, FlMethodCall* call, gpointer data) {
  auto* self = static_cast<FileKitPlugin*>(data);
  const char* name = fl_method_call_get_name(call);
  bool save = strcmp(name, "getSaveLocation") == 0;
  bool folders = strcmp(name, "getDirectoryPaths") == 0;
  if (!save && !folders && strcmp(name, "openFiles") != 0) { fl_method_call_respond_not_implemented(call, nullptr); return; }
  if (self->pending) { fl_method_call_respond_error(call, "BUSY", "Another file dialog is open.", nullptr, nullptr); return; }
  FlValue* args = fl_method_call_get_args(call);
  auto* view = fl_plugin_registrar_get_view(self->registrar);
  GtkWidget* top = view ? gtk_widget_get_toplevel(GTK_WIDGET(view)) : nullptr;
  GtkWindow* parent = top && GTK_IS_WINDOW(top) ? GTK_WINDOW(top) : nullptr;
  const char* confirm = string(args, "confirmButtonText");
  self->dialog = gtk_file_chooser_native_new(save ? "Save file" : folders ? "Select folder" : "Open file", parent,
    save ? GTK_FILE_CHOOSER_ACTION_SAVE : folders ? GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER : GTK_FILE_CHOOSER_ACTION_OPEN,
    confirm, nullptr);
  GtkFileChooser* chooser = GTK_FILE_CHOOSER(self->dialog);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  gtk_file_chooser_set_select_multiple(chooser, !save && boolean(args, "multiple"));
  gtk_file_chooser_set_create_folders(chooser, boolean(args, "canCreateDirectories", true));
  if (save) gtk_file_chooser_set_do_overwrite_confirmation(chooser, TRUE);
  const char* initial = string(args, "initialDirectory");
  if (initial) gtk_file_chooser_set_current_folder(chooser, initial);
  const char* filename = string(args, "fileName");
  if (save && filename) gtk_file_chooser_set_current_name(chooser, filename);
  FlValue* groups = lookup(args, "groups");
  if (!folders && groups && fl_value_get_type(groups) == FL_VALUE_TYPE_LIST) {
    for (size_t i = 0; i < fl_value_get_length(groups); i++) {
      FlValue* group = fl_value_get_list_value(groups, i);
      GtkFileFilter* filter = gtk_file_filter_new();
      const char* label = string(group, "label");
      gtk_file_filter_set_name(filter, label ? label : "Files");
      bool restricted = false;
      FlValue* extensions = lookup(group, "extensions");
      if (extensions && fl_value_get_type(extensions) == FL_VALUE_TYPE_LIST) {
        for (size_t j = 0; j < fl_value_get_length(extensions); j++) {
          FlValue* ext = fl_value_get_list_value(extensions, j);
          if (fl_value_get_type(ext) != FL_VALUE_TYPE_STRING) continue;
          gchar* pattern = g_strdup_printf("*.%s", fl_value_get_string(ext));
          gtk_file_filter_add_pattern(filter, pattern); g_free(pattern); restricted = true;
        }
      }
      FlValue* mimes = lookup(group, "mimeTypes");
      if (mimes && fl_value_get_type(mimes) == FL_VALUE_TYPE_LIST) {
        for (size_t j = 0; j < fl_value_get_length(mimes); j++) {
          FlValue* mime = fl_value_get_list_value(mimes, j);
          if (fl_value_get_type(mime) == FL_VALUE_TYPE_STRING) { gtk_file_filter_add_mime_type(filter, fl_value_get_string(mime)); restricted = true; }
        }
      }
      if (!restricted) gtk_file_filter_add_pattern(filter, "*");
      gtk_file_chooser_add_filter(chooser, filter);
    }
  }
  self->save = save;
  self->pending = FL_METHOD_CALL(g_object_ref(call));
  g_signal_connect(self->dialog, "response", G_CALLBACK(response), self);
  gtk_native_dialog_show(GTK_NATIVE_DIALOG(self->dialog));
}
static void dispose(GObject* object) {
  auto* self = reinterpret_cast<FileKitPlugin*>(object);
  if (self->dialog) { g_signal_handlers_disconnect_by_data(self->dialog, self); gtk_native_dialog_destroy(GTK_NATIVE_DIALOG(self->dialog)); }
  if (self->pending) fl_method_call_respond_error(self->pending, "WINDOW_CLOSED", "File dialog closed.", nullptr, nullptr);
  g_clear_object(&self->pending); g_clear_object(&self->dialog); g_clear_object(&self->registrar);
  G_OBJECT_CLASS(file_kit_plugin_parent_class)->dispose(object);
}
static void file_kit_plugin_class_init(FileKitPluginClass* klass) { G_OBJECT_CLASS(klass)->dispose = dispose; }
static void file_kit_plugin_init(FileKitPlugin*) {}
void file_kit_plugin_register_with_registrar(FlPluginRegistrar* registrar) {
  auto* plugin = reinterpret_cast<FileKitPlugin*>(g_object_new(file_kit_plugin_get_type(), nullptr));
  plugin->registrar = FL_PLUGIN_REGISTRAR(g_object_ref(registrar));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(fl_plugin_registrar_get_messenger(registrar),
    "com.abandoft.file_kit", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method, plugin, g_object_unref);
}
