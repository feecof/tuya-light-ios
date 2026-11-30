#include "flutter_window.h"

#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

#include "flutter/generated_plugin_registrant.h"

namespace {

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return {};
  const int needed =
      MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                          nullptr, 0);
  if (needed <= 0) return {};
  std::wstring wide(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                      wide.data(), needed);
  return wide;
}

// Opt classic Win32 popup menus into Windows 10 1903+ / Windows 11 dark mode
// so tray menus match the dark UI and restore theme policy cleanly.
class DarkMenuScope {
 public:
  explicit DarkMenuScope(HWND hwnd) : hwnd_(hwnd) {
    uxtheme_ =
        LoadLibraryExW(L"uxtheme.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!uxtheme_) return;
    set_preferred_app_mode_ = reinterpret_cast<SetPreferredAppModeFn>(
        GetProcAddress(uxtheme_, MAKEINTRESOURCEA(135)));
    allow_dark_window_ = reinterpret_cast<AllowDarkModeForWindowFn>(
        GetProcAddress(uxtheme_, MAKEINTRESOURCEA(133)));
    refresh_policy_ = reinterpret_cast<VoidFn>(
        GetProcAddress(uxtheme_, MAKEINTRESOURCEA(104)));
    flush_menus_ = reinterpret_cast<VoidFn>(
        GetProcAddress(uxtheme_, MAKEINTRESOURCEA(136)));
    if (!set_preferred_app_mode_ || !allow_dark_window_ || !refresh_policy_ ||
        !flush_menus_) {
      FreeLibrary(uxtheme_);
      uxtheme_ = nullptr;
      return;
    }

    HIGHCONTRASTW hc = {sizeof(hc)};
    const bool high_contrast =
        SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(hc), &hc, 0) &&
        (hc.dwFlags & HCF_HIGHCONTRASTON);
    if (high_contrast) return;

    prev_mode_ = set_preferred_app_mode_(AppMode::ForceDark);
    allow_dark_window_(hwnd_, TRUE);
    refresh_policy_();
    flush_menus_();
    active_ = true;
  }

  ~DarkMenuScope() {
    if (active_) {
      allow_dark_window_(hwnd_, FALSE);
      set_preferred_app_mode_(prev_mode_);
      flush_menus_();
    }
    if (uxtheme_) {
      FreeLibrary(uxtheme_);
    }
  }

 private:
  enum class AppMode { Default = 0, AllowDark = 1, ForceDark = 2, ForceLight = 3 };
  using SetPreferredAppModeFn = AppMode(WINAPI*)(AppMode);
  using AllowDarkModeForWindowFn = BOOL(WINAPI*)(HWND, BOOL);
  using VoidFn = void(WINAPI*)();

  HWND hwnd_ = nullptr;
  HMODULE uxtheme_ = nullptr;
  SetPreferredAppModeFn set_preferred_app_mode_ = nullptr;
  AllowDarkModeForWindowFn allow_dark_window_ = nullptr;
  VoidFn refresh_policy_ = nullptr;
  VoidFn flush_menus_ = nullptr;
  AppMode prev_mode_ = AppMode::Default;
  bool active_ = false;
};

bool BuildMenuRecursive(HMENU menu, const flutter::EncodableList& items,
                        UINT& next_cmd,
                        std::unordered_map<UINT, std::string>& id_map) {
  for (const auto& entry : items) {
    const auto* map = std::get_if<flutter::EncodableMap>(&entry);
    if (!map) continue;

    auto get_str = [&](const char* key) -> std::string {
      auto it = map->find(flutter::EncodableValue(key));
      if (it == map->end()) return {};
      if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
      return {};
    };
    auto get_bool = [&](const char* key, bool fallback) -> bool {
      auto it = map->find(flutter::EncodableValue(key));
      if (it == map->end()) return fallback;
      if (const auto* b = std::get_if<bool>(&it->second)) return *b;
      return fallback;
    };

    const std::string type = get_str("type");
    if (type == "separator") {
      AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      continue;
    }

    const std::wstring wlabel = Utf8ToWide(get_str("label"));
    const bool enabled = get_bool("enabled", true);
    const bool checked = get_bool("checked", false);

    if (type == "submenu") {
      auto sub_it = map->find(flutter::EncodableValue("items"));
      const auto* sub_items = sub_it != map->end()
                                  ? std::get_if<flutter::EncodableList>(&sub_it->second)
                                  : nullptr;
      HMENU sub = CreatePopupMenu();
      if (!sub) continue;
      if (sub_items) {
        BuildMenuRecursive(sub, *sub_items, next_cmd, id_map);
      }
      UINT flags = MF_POPUP | (enabled ? MF_ENABLED : MF_GRAYED);
      AppendMenuW(menu, flags, reinterpret_cast<UINT_PTR>(sub), wlabel.c_str());
      continue;
    }

    const UINT cmd_id = next_cmd++;
    const std::string id = get_str("id");
    id_map[cmd_id] = id;

    UINT flags = MF_STRING;
    if (!enabled) flags |= MF_GRAYED;
    if (checked) flags |= MF_CHECKED;
    AppendMenuW(menu, flags, cmd_id, wlabel.c_str());
  }
  return true;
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
  SetupDesktopChannel();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (tray_popup_hwnd_ && IsWindow(tray_popup_hwnd_)) {
    SendMessageW(tray_popup_hwnd_, WM_CANCELMODE, 0, 0);
    DestroyWindow(tray_popup_hwnd_);
    tray_popup_hwnd_ = nullptr;
  }
  desktop_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::SetupDesktopChannel() {
  desktop_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "com.local.tuyalight/desktop",
          &flutter::StandardMethodCodec::GetInstance());

  desktop_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "showPopupMenu") {
          const auto* args =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (!args) {
            result->Success();
            return;
          }
          auto it = args->find(flutter::EncodableValue("items"));
          const auto* items = it != args->end()
                                  ? std::get_if<flutter::EncodableList>(&it->second)
                                  : nullptr;
          if (!items) {
            result->Success();
            return;
          }
          auto selected = ShowTrayPopupMenu(*items);
          if (selected.has_value()) {
            result->Success(flutter::EncodableValue(*selected));
          } else {
            result->Success();
          }
          return;
        }
        if (call.method_name() == "bringToFront") {
          BringToFront();
          result->Success();
          return;
        }
        result->NotImplemented();
      });
}

void FlutterWindow::EnsureTrayPopupHost() {
  if (tray_popup_hwnd_ && IsWindow(tray_popup_hwnd_)) return;

  static constexpr wchar_t kClassName[] = L"TuyaLightTrayPopupHost";
  static bool registered = false;
  if (!registered) {
    WNDCLASSW wc = {};
    wc.lpfnWndProc = DefWindowProcW;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = kClassName;
    RegisterClassW(&wc);
    registered = true;
  }

  // Real hidden top-level tool window (parent = nullptr, NOT HWND_MESSAGE) so
  // SetForegroundWindow succeeds and outside clicks cancel TrackPopupMenuEx.
  tray_popup_hwnd_ = CreateWindowExW(
      WS_EX_TOOLWINDOW, kClassName, L"", WS_POPUP, 0, 0, 0, 0, nullptr,
      nullptr, GetModuleHandleW(nullptr), nullptr);
}

std::optional<std::string> FlutterWindow::ShowTrayPopupMenu(
    const flutter::EncodableList& items) {
  EnsureTrayPopupHost();
  if (!tray_popup_hwnd_) return std::nullopt;

  HMENU root = CreatePopupMenu();
  if (!root) return std::nullopt;

  UINT next_cmd = 1;
  std::unordered_map<UINT, std::string> id_map;
  BuildMenuRecursive(root, items, next_cmd, id_map);

  POINT pt = {};
  GetCursorPos(&pt);

  // Per Microsoft KB135788: foreground the real owner window before tracking and
  // post WM_NULL after so outside clicks dismiss immediately.
  SetForegroundWindow(tray_popup_hwnd_);

  UINT cmd = 0;
  {
    DarkMenuScope dark(tray_popup_hwnd_);
    cmd = static_cast<UINT>(TrackPopupMenuEx(
        root, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, tray_popup_hwnd_,
        nullptr));
  }
  PostMessageW(tray_popup_hwnd_, WM_NULL, 0, 0);
  DestroyMenu(root);

  if (cmd == 0) return std::nullopt;
  auto it = id_map.find(cmd);
  if (it == id_map.end() || it->second.empty()) return std::nullopt;
  return it->second;
}

void FlutterWindow::BringToFront() {
  HWND hwnd = GetHandle();
  if (!hwnd || !IsWindow(hwnd)) return;

  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }

  HWND fg = GetForegroundWindow();
  if (fg != hwnd) {
    const DWORD fg_thread = fg ? GetWindowThreadProcessId(fg, nullptr) : 0;
    const DWORD cur_thread = GetCurrentThreadId();
    const bool attached =
        fg_thread != 0 && fg_thread != cur_thread &&
        AttachThreadInput(cur_thread, fg_thread, TRUE) != FALSE;
    SetForegroundWindow(hwnd);
    BringWindowToTop(hwnd);
    if (attached) {
      AttachThreadInput(cur_thread, fg_thread, FALSE);
    }
  } else {
    SetForegroundWindow(hwnd);
    BringWindowToTop(hwnd);
  }

  if (flutter_controller_ && flutter_controller_->view()) {
    SetFocus(flutter_controller_->view()->GetNativeWindow());
  }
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_POWERBROADCAST:
      if ((wparam == PBT_APMRESUMESUSPEND ||
           wparam == PBT_APMRESUMEAUTOMATIC) &&
          desktop_channel_) {
        desktop_channel_->InvokeMethod("onSystemResume", nullptr);
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
