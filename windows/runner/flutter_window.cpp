#include "flutter_window.h"

#include <dwmapi.h>
#include <shellapi.h>

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_BORDER_COLOR
#define DWMWA_BORDER_COLOR 34
#endif
#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif
#ifndef DWMWA_TEXT_COLOR
#define DWMWA_TEXT_COLOR 36
#endif

namespace {
COLORREF ArgbToColorRef(int64_t argb) {
  const BYTE r = static_cast<BYTE>((argb >> 16) & 0xFF);
  const BYTE g = static_cast<BYTE>((argb >> 8) & 0xFF);
  const BYTE b = static_cast<BYTE>(argb & 0xFF);
  return RGB(r, g, b);
}

int64_t LookupInt64(const flutter::EncodableMap& map, const char* key, int64_t fallback) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* v32 = std::get_if<int32_t>(&it->second)) return *v32;
  if (const auto* v64 = std::get_if<int64_t>(&it->second)) return *v64;
  return fallback;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  drop_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(),
      "dev.folioagent.app/desktop_drop",
      &flutter::StandardMethodCodec::GetInstance());
  DragAcceptFiles(GetHandle(), TRUE);

  power_assertion_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.folioagent.app/power_assertion",
          &flutter::StandardMethodCodec::GetInstance());
  power_assertion_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "setKeepAwake") {
          bool active = false;
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto it = map->find(flutter::EncodableValue("active"));
            if (it != map->end()) {
              if (const auto* b = std::get_if<bool>(&it->second)) {
                active = *b;
              }
            }
          }
          const EXECUTION_STATE flags =
              active ? (ES_CONTINUOUS | ES_SYSTEM_REQUIRED) : ES_CONTINUOUS;
          const EXECUTION_STATE prev = SetThreadExecutionState(flags);
          result->Success(flutter::EncodableValue(prev != 0));
          return;
        }
        result->NotImplemented();
      });

  window_chrome_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "dev.folioagent.app/window_chrome",
          &flutter::StandardMethodCodec::GetInstance());
  window_chrome_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto* map = std::get_if<flutter::EncodableMap>(call.arguments());
        if (call.method_name() == "applyChromeStyle" && map != nullptr) {
          auto dark_it = map->find(flutter::EncodableValue("isDark"));
          if (dark_it != map->end()) {
            if (const auto* b = std::get_if<bool>(&dark_it->second)) {
              chrome_is_dark_ = *b;
            }
          }
          chrome_caption_color_ = ArgbToColorRef(
              LookupInt64(*map, "backgroundArgb", chrome_is_dark_ ? 0xFF111113 : 0xFFFFFFFF));
          chrome_text_color_ = ArgbToColorRef(
              LookupInt64(*map, "foregroundArgb", chrome_is_dark_ ? 0xFFF2F2F4 : 0xFF121214));
          chrome_border_color_ = ArgbToColorRef(
              LookupInt64(*map, "borderArgb", chrome_is_dark_ ? 0xFF2B2B30 : 0xFFE4E4E9));
          has_chrome_style_ = true;
          ApplyDwmChromeStyle();
          result->Success();
          return;
        }
        if (call.method_name() == "setWindowTitle" && map != nullptr) {
          auto it = map->find(flutter::EncodableValue("title"));
          if (it != map->end()) {
            if (const auto* title = std::get_if<std::string>(&it->second)) {
              int len = MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, nullptr, 0);
              if (len > 0) {
                std::wstring wide(len, L'\0');
                MultiByteToWideChar(CP_UTF8, 0, title->c_str(), -1, wide.data(), len);
                SetWindowTextW(GetHandle(), wide.c_str());
              }
            }
          }
          result->Success();
          return;
        }
        if (call.method_name() == "showWindowMenu") {
          HWND hwnd = GetHandle();
          HMENU menu = GetSystemMenu(hwnd, FALSE);
          if (menu != nullptr) {
            POINT pt{};
            GetCursorPos(&pt);
            const UINT cmd = TrackPopupMenu(
                menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hwnd, nullptr);
            if (cmd != 0) {
              PostMessage(hwnd, WM_SYSCOMMAND, cmd, 0);
            }
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::ApplyDwmChromeStyle() {
  if (!has_chrome_style_) return;
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) return;
  BOOL dark = chrome_is_dark_ ? TRUE : FALSE;
  DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, &chrome_caption_color_, sizeof(chrome_caption_color_));
  DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, &chrome_text_color_, sizeof(chrome_text_color_));
  DwmSetWindowAttribute(hwnd, DWMWA_BORDER_COLOR, &chrome_border_color_, sizeof(chrome_border_color_));
}

void FlutterWindow::OnDestroy() {
  SetThreadExecutionState(ES_CONTINUOUS);
  if (window_chrome_channel_) {
    window_chrome_channel_ = nullptr;
  }
  if (power_assertion_channel_) {
    power_assertion_channel_ = nullptr;
  }
  if (drop_channel_) {
    drop_channel_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_DWMCOLORIZATIONCOLORCHANGED:
      ApplyDwmChromeStyle();
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_DROPFILES: {
      HDROP hdrop = reinterpret_cast<HDROP>(wparam);
      UINT count = DragQueryFileW(hdrop, 0xFFFFFFFF, nullptr, 0);
      flutter::EncodableList paths;
      for (UINT i = 0; i < count; ++i) {
        UINT length = DragQueryFileW(hdrop, i, nullptr, 0);
        if (length == 0) continue;
        std::wstring buffer(length + 1, L'\0');
        if (DragQueryFileW(hdrop, i, buffer.data(), length + 1) > 0) {
          buffer.resize(length);
          std::string utf8 = Utf8FromUtf16(buffer.c_str());
          if (!utf8.empty()) {
            paths.push_back(flutter::EncodableValue(utf8));
          }
        }
      }
      DragFinish(hdrop);
      if (drop_channel_ && !paths.empty()) {
        flutter::EncodableMap args;
        args[flutter::EncodableValue("paths")] = flutter::EncodableValue(std::move(paths));
        drop_channel_->InvokeMethod(
            "onPathsDropped",
            std::make_unique<flutter::EncodableValue>(std::move(args)));
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
