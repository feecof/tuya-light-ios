#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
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
  void SetupDesktopChannel();
  void EnsureTrayPopupHost();
  std::optional<std::string> ShowTrayPopupMenu(const flutter::EncodableList& items);
  void BringToFront();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Native channel for foreground-anchored tray popup menus and window focus.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> desktop_channel_;

  // Hidden top-level owner window (NOT HWND_MESSAGE) so SetForegroundWindow
  // succeeds and clicking outside a tray popup menu dismisses it immediately.
  HWND tray_popup_hwnd_ = nullptr;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
