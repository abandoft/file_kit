#include <napi/native_api.h>
#include <dlfcn.h>
#include <string>

// The cloud disk NDK is optional, including on phones running the same OS version.
#if __has_include(<filemanagement/clouddiskmanager/oh_cloud_disk_manager.h>)
#include <filemanagement/clouddiskmanager/oh_cloud_disk_manager.h>
#define FILE_KIT_HAS_DISK 1
#endif

namespace {
constexpr int kUnavailable = 801;
constexpr int kBadArgument = 34400001;

#if FILE_KIT_HAS_DISK
struct CloudApi {
  void *library = dlopen("libohclouddiskmanager.so", RTLD_NOW | RTLD_LOCAL);

  template <class T> T symbol(const char *name) {
    return library ? reinterpret_cast<T>(dlsym(library, name)) : nullptr;
  }

  using RootFn = CloudDisk_ErrorCode (*)(const CloudDisk_SyncFolder *);
  using PathFn = CloudDisk_ErrorCode (*)(CloudDisk_SyncFolderPath);
  using AliasFn = CloudDisk_ErrorCode (*)(CloudDisk_SyncFolderPath, const char *, size_t);
  using ListFn = CloudDisk_ErrorCode (*)(CloudDisk_SyncFolder **, size_t *);

  RootFn add = symbol<RootFn>("OH_CloudDisk_RegisterSyncFolder");
  PathFn remove = symbol<PathFn>("OH_CloudDisk_UnregisterSyncFolder");
  PathFn activate = symbol<PathFn>("OH_CloudDisk_ActiveSyncFolder");
  PathFn deactivate = symbol<PathFn>("OH_CloudDisk_DeactiveSyncFolder");
  AliasFn rename = symbol<AliasFn>("OH_CloudDisk_UpdateCustomAlias");
  ListFn list = symbol<ListFn>("OH_CloudDisk_GetSyncFolders");
};

const CloudApi &api() {
  static const CloudApi loaded;
  return loaded;
}

struct Roots {
  CloudDisk_SyncFolder *items = nullptr;
  size_t count = 0;
  ~Roots() {
    // OH_CloudDisk_GetSyncFolders transfers ownership of both strings per item.
    for (size_t i = 0; items && i < count; ++i) {
      delete[] items[i].path.value;
      delete[] items[i].displayNameInfo.customAlias;
    }
    delete[] items;
  }
};

bool getText(napi_env env, napi_value value, std::string &out) {
  size_t length = 0;
  if (napi_get_value_string_utf8(env, value, nullptr, 0, &length) != napi_ok) return false;
  out.resize(length);
  return napi_get_value_string_utf8(env, value, out.data(), length + 1, &length) == napi_ok &&
         out.find('\0') == std::string::npos;
}

void putText(napi_env env, napi_value obj, const char *name, const char *value, size_t length) {
  napi_value text;
  napi_create_string_utf8(env, value ? value : "", value ? length : 0, &text);
  napi_set_named_property(env, obj, name, text);
}

int listRoots(napi_env env, napi_value array) {
  Roots roots;
  auto code = api().list(&roots.items, &roots.count);
  if (code != CLOUD_DISK_OK) return code;
  for (size_t i = 0; i < roots.count; ++i) {
    const auto &root = roots.items[i];
    const auto &display = root.displayNameInfo;
    napi_value entry, id, active;
    napi_create_object(env, &entry);
    putText(env, entry, "path", root.path.value, root.path.length);
    putText(env, entry, "alias", display.customAlias, display.customAliasLength);
    napi_create_uint32(env, display.displayNameResId, &id);
    napi_set_named_property(env, entry, "displayNameResId", id);
    napi_get_boolean(env, root.state == ACTIVE, &active);
    napi_set_named_property(env, entry, "active", active);
    napi_set_element(env, array, static_cast<uint32_t>(i), entry);
  }
  return CLOUD_DISK_OK;
}

int run(napi_env env, napi_callback_info info, napi_value array) {
  napi_value args[5];
  size_t count = 5;
  std::string op, path, alias;
  bool active;
  uint32_t id;
  if (napi_get_cb_info(env, info, &count, args, nullptr, nullptr) != napi_ok || count != 5 ||
      !getText(env, args[0], op) || !getText(env, args[1], path) ||
      napi_get_value_uint32(env, args[2], &id) != napi_ok || !getText(env, args[3], alias) ||
      napi_get_value_bool(env, args[4], &active) != napi_ok) return kBadArgument;

  if (op == "list") return listRoots(env, array);
  if (path.empty() || path[0] != '/' || alias.size() > 255) return kBadArgument;
  CloudDisk_SyncFolderPath location{path.data(), path.size()};
  if (op == "register") {
    CloudDisk_SyncFolder folder{location, active ? ACTIVE : INACTIVE, {id, alias.data(), alias.size()}};
    return api().add(&folder);
  }
  if (op == "unregister") return api().remove(location);
  if (op == "activate") return api().activate(location);
  if (op == "deactivate") return api().deactivate(location);
  if (op == "rename") return api().rename(location, alias.data(), alias.size());
  return kBadArgument;
}
#endif

bool supported() {
#if FILE_KIT_HAS_DISK
  const auto &disk = api();
  return disk.add && disk.remove && disk.activate && disk.deactivate && disk.rename && disk.list;
#else
  return false;
#endif
}

napi_value available(napi_env env, napi_callback_info) {
  napi_value value;
  napi_get_boolean(env, supported(), &value);
  return value;
}

napi_value execute(napi_env env, napi_callback_info info) {
  napi_value reply, array, code;
  napi_create_object(env, &reply);
  napi_create_array(env, &array);
  int status = kUnavailable;
#if FILE_KIT_HAS_DISK
  if (supported()) status = run(env, info, array);
#endif
  napi_create_int32(env, status, &code);
  napi_set_named_property(env, reply, "code", code);
  napi_set_named_property(env, reply, "roots", array);
  return reply;
}

napi_value init(napi_env env, napi_value exports) {
  napi_property_descriptor methods[] = {
      {"available", nullptr, available, nullptr, nullptr, nullptr, napi_default, nullptr},
      {"execute", nullptr, execute, nullptr, nullptr, nullptr, napi_default, nullptr}};
  napi_define_properties(env, exports, 2, methods);
  return exports;
}
}  // namespace

static napi_module module = {1, 0, nullptr, init, "file_kit_cloud", nullptr, {0}};

extern "C" __attribute__((constructor)) void RegisterFileKitCloud() {
  napi_module_register(&module);
}
