#ifndef FILE_KIT_PLUGIN_C_API_H_
#define FILE_KIT_PLUGIN_C_API_H_
#include <flutter_plugin_registrar.h>
#ifdef FLUTTER_PLUGIN_IMPL
#define FILE_KIT_EXPORT __declspec(dllexport)
#else
#define FILE_KIT_EXPORT __declspec(dllimport)
#endif
#ifdef __cplusplus
extern "C" {
#endif
FILE_KIT_EXPORT void FileKitPluginCApiRegisterWithRegistrar(FlutterDesktopPluginRegistrarRef registrar);
#ifdef __cplusplus
}
#endif
#endif
