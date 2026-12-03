#include "include/file_kit/file_kit_plugin_c_api.h"
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>
#include <wrl/client.h>
#include <memory>
#include <string>
#include <vector>

namespace {
using flutter::EncodableValue;
using flutter::EncodableMap;
using flutter::EncodableList;
using Microsoft::WRL::ComPtr;
std::wstring Wide(const std::string& text) {
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring result(size, 0);
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text.data(), static_cast<int>(text.size()), result.data(), size);
  return result;
}
std::string Utf8(const wchar_t* text) {
  if (!text) return "";
  int size = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
  if (size <= 1) return "";
  std::string result(size, 0);
  WideCharToMultiByte(CP_UTF8, 0, text, -1, result.data(), size, nullptr, nullptr);
  result.resize(size - 1);
  return result;
}
const EncodableValue* Get(const EncodableMap& map, const char* key) {
  auto it = map.find(EncodableValue(key)); return it == map.end() ? nullptr : &it->second;
}
std::string String(const EncodableMap& map, const char* key) {
  const auto* value = Get(map, key); if (!value) return "";
  const auto* text = std::get_if<std::string>(value); return text ? *text : "";
}
bool Bool(const EncodableMap& map, const char* key) {
  const auto* value = Get(map, key); if (!value) return false;
  const auto* boolean = std::get_if<bool>(value); return boolean && *boolean;
}
std::string Path(IShellItem* item) {
  PWSTR path = nullptr;
  if (FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) return "";
  auto result = Utf8(path); CoTaskMemFree(path); return result;
}
class FileKitPlugin final : public flutter::Plugin {
 public:
  explicit FileKitPlugin(flutter::PluginRegistrarWindows* registrar) : registrar_(registrar) {
    channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(registrar->messenger(),
      "com.abandoft.file_kit", &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler([this](const auto& call, auto result) { Handle(call, std::move(result)); });
  }
 private:
  flutter::PluginRegistrarWindows* registrar_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  bool busy_ = false;
  void Handle(const flutter::MethodCall<EncodableValue>& call, std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
    const bool save = call.method_name() == "getSaveLocation";
    const bool directories = call.method_name() == "getDirectoryPaths";
    if (!save && !directories && call.method_name() != "openFiles") { result->NotImplemented(); return; }
    if (busy_) { result->Error("BUSY", "Another file dialog is open."); return; }
    busy_ = true;
    struct Reset { bool& flag; ~Reset() { flag = false; } } reset{busy_};
    const EncodableMap empty;
    const auto* data = call.arguments() ? std::get_if<EncodableMap>(call.arguments()) : nullptr;
    const auto& args = data ? *data : empty;
    const HRESULT initialized = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    struct Uninit { HRESULT hr; ~Uninit() { if (SUCCEEDED(hr)) CoUninitialize(); } } uninit{initialized};
    ComPtr<IFileDialog> dialog;
    HRESULT hr = CoCreateInstance(save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr,
      CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog));
    if (FAILED(hr)) { result->Error("PICKER_INIT", "Cannot create a system file dialog."); return; }
    FILEOPENDIALOGOPTIONS flags = 0;
    dialog->GetOptions(&flags);
    flags |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR;
    if (directories) flags |= FOS_PICKFOLDERS;
    else if (!save) flags |= FOS_FILEMUSTEXIST;
    if (save) flags |= FOS_OVERWRITEPROMPT;
    if (!save && Bool(args, "multiple")) flags |= FOS_ALLOWMULTISELECT;
    dialog->SetOptions(flags);
    auto name = Wide(String(args, "fileName"));
    if (!name.empty()) dialog->SetFileName(name.c_str());
    auto confirm = Wide(String(args, "confirmButtonText"));
    if (!confirm.empty()) dialog->SetOkButtonLabel(confirm.c_str());
    auto initial = Wide(String(args, "initialDirectory"));
    if (!initial.empty()) {
      ComPtr<IShellItem> folder;
      if (SUCCEEDED(SHCreateItemFromParsingName(initial.c_str(), nullptr, IID_PPV_ARGS(&folder)))) dialog->SetFolder(folder.Get());
    }
    std::vector<std::wstring> labels, patterns;
    std::vector<COMDLG_FILTERSPEC> filters;
    auto* raw_groups = Get(args, "groups");
    auto* groups = raw_groups ? std::get_if<EncodableList>(raw_groups) : nullptr;
    if (groups && !directories) {
      for (const auto& raw : *groups) {
        const auto* group = std::get_if<EncodableMap>(&raw); if (!group) continue;
        std::wstring pattern;
        auto* extensions_value = Get(*group, "extensions");
        auto* extensions = extensions_value ? std::get_if<EncodableList>(extensions_value) : nullptr;
        if (extensions) for (const auto& extension : *extensions) {
          if (const auto* text = std::get_if<std::string>(&extension)) {
            if (!pattern.empty()) pattern += L";";
            pattern += L"*." + Wide(*text);
          }
        }
        if (pattern.empty()) pattern = L"*.*";
        auto label = Wide(String(*group, "label"));
        labels.push_back(label.empty() ? pattern : label); patterns.push_back(pattern);
      }
      for (size_t i = 0; i < patterns.size(); ++i) filters.push_back({labels[i].c_str(), patterns[i].c_str()});
      if (!filters.empty()) dialog->SetFileTypes(static_cast<UINT>(filters.size()), filters.data());
    }
    auto* view = registrar_->GetView();
    HWND window = view ? GetAncestor(view->GetNativeWindow(), GA_ROOT) : nullptr;
    hr = dialog->Show(window);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      if (save) result->Success(); else result->Success(EncodableValue(EncodableList{}));
      return;
    }
    if (FAILED(hr)) { result->Error("PICKER_FAILED", "System file selection failed.", EncodableValue(static_cast<int64_t>(hr))); return; }
    if (save) {
      ComPtr<IShellItem> item;
      if (FAILED(dialog->GetResult(&item))) { result->Error("PICKER_RESULT", "No selected file."); return; }
      UINT index = 0; dialog->GetFileTypeIndex(&index);
      EncodableMap value{{EncodableValue("path"), EncodableValue(Path(item.Get()))}};
      if (!filters.empty() && index > 0) value[EncodableValue("filterIndex")] = EncodableValue(static_cast<int>(index - 1));
      result->Success(EncodableValue(value)); return;
    }
    ComPtr<IFileOpenDialog> open; dialog.As(&open);
    ComPtr<IShellItemArray> items; hr = open->GetResults(&items);
    if (FAILED(hr)) { result->Error("PICKER_RESULT", "Cannot read selected files."); return; }
    DWORD count = 0; items->GetCount(&count);
    EncodableList paths;
    for (DWORD i = 0; i < count; ++i) {
      ComPtr<IShellItem> item;
      if (SUCCEEDED(items->GetItemAt(i, &item))) { auto path = Path(item.Get()); if (!path.empty()) paths.emplace_back(path); }
    }
    result->Success(EncodableValue(paths));
  }
};
}
void FileKitPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows = flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<flutter::PluginRegistrarWindows>(registrar);
  windows->AddPlugin(std::make_unique<FileKitPlugin>(windows));
}
