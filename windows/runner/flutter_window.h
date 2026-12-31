#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Channel relaying native WM_DROPFILES events to Dart.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> drop_channel_;

  // Channel toggling ES_SYSTEM_REQUIRED while background tasks are active.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      power_assertion_channel_;

  // Channel syncing native Win32 DWM titlebar colors, title, and system menu.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_chrome_channel_;

  void ApplyDwmChromeStyle();
  bool chrome_is_dark_ = false;
  bool has_chrome_style_ = false;
  COLORREF chrome_caption_color_ = RGB(255, 255, 255);
  COLORREF chrome_text_color_ = RGB(18, 18, 20);
  COLORREF chrome_border_color_ = RGB(228, 228, 233);
};

#endif // RUNNER_FLUTTER_WINDOW_H_
