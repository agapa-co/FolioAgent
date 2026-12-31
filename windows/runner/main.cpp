#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {

bool FileExists(const std::wstring& path) {
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

// Activates an optional user-installed CUDA 12 backend pack stored outside the
// app install directory (%LOCALAPPDATA%\FolioAgent\native_backends\v1.1.0-6)
// so Windows app updates stay lightweight while preserving CUDA modules.
void ConfigureOptionalLlamaBackendDirectory() {
  if (::GetEnvironmentVariableW(L"LLAMADART_BACKEND_MODULE_DIR", nullptr, 0) >
          0 ||
      ::GetEnvironmentVariableW(L"LLAMADART_NATIVE_LIB_DIR", nullptr, 0) > 0) {
    return;
  }

  const DWORD local_app_data_len =
      ::GetEnvironmentVariableW(L"LOCALAPPDATA", nullptr, 0);
  if (local_app_data_len == 0) {
    return;
  }

  std::wstring local_app_data(local_app_data_len, L'\0');
  const DWORD written = ::GetEnvironmentVariableW(
      L"LOCALAPPDATA", &local_app_data[0], local_app_data_len);
  if (written == 0 || written >= local_app_data_len) {
    return;
  }
  local_app_data.resize(written);

  const std::wstring pack_dir =
      local_app_data + L"\\FolioAgent\\native_backends\\v1.1.0-6";
  if (FileExists(pack_dir + L"\\ggml-cuda.dll") &&
      FileExists(pack_dir + L"\\ggml-cpu.dll") &&
      FileExists(pack_dir + L"\\llama.dll") &&
      FileExists(pack_dir + L"\\ggml.dll")) {
    ::SetEnvironmentVariableW(L"LLAMADART_BACKEND_MODULE_DIR",
                              pack_dir.c_str());
  }
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ConfigureOptionalLlamaBackendDirectory();

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"FolioAgent", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
