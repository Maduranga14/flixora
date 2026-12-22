#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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

  fullscreen_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "flixora/window_fullscreen",
          &flutter::StandardMethodCodec::GetInstance());
  fullscreen_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() == "setFullscreen") {
          const auto* args = std::get_if<bool>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_args", "Expected boolean argument.");
            return;
          }
          SetWindowFullscreen(*args);
          result->Success(flutter::EncodableValue(is_fullscreen_));
        } else if (call.method_name() == "isFullscreen") {
          result->Success(flutter::EncodableValue(is_fullscreen_));
        } else if (call.method_name() == "forwardWebViewKey") {
          const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
          if (args == nullptr) {
            result->Error("invalid_args", "Expected map argument.");
            return;
          }
          auto vk_it = args->find(flutter::EncodableValue("vk"));
          if (vk_it == args->end() || !std::holds_alternative<int>(vk_it->second)) {
            result->Error("invalid_args", "Expected integer vk.");
            return;
          }
          const int vk = std::get<int>(vk_it->second);
          // Allowlist only safe player navigation/playback keys.
          const bool allowed = (vk == VK_SPACE || vk == VK_RETURN ||
                                vk == VK_LEFT || vk == VK_UP ||
                                vk == VK_RIGHT || vk == VK_DOWN);
          if (!allowed) {
            result->Success(flutter::EncodableValue(false));
            return;
          }

          struct EnumCtx {
            DWORD pid = 0;
            HWND target = nullptr;
          } ctx{GetCurrentProcessId(), nullptr};
          EnumWindows(
              [](HWND candidate, LPARAM lparam) -> BOOL {
                auto* state = reinterpret_cast<EnumCtx*>(lparam);
                DWORD win_pid = 0;
                GetWindowThreadProcessId(candidate, &win_pid);
                if (win_pid != state->pid) {
                  return TRUE;
                }
                wchar_t cls[128] = {};
                if (GetClassNameW(candidate, cls, 128) > 0 &&
                    (wcscmp(cls, L"Chrome_WidgetWin_1") == 0 ||
                     wcscmp(cls, L"Chrome_WidgetWin_0") == 0)) {
                  state->target = candidate;
                  return FALSE;
                }
                // Also check child windows of any owned/host window in this process.
                EnumChildWindows(
                    candidate,
                    [](HWND child, LPARAM child_lparam) -> BOOL {
                      wchar_t child_cls[128] = {};
                      if (GetClassNameW(child, child_cls, 128) > 0 &&
                          (wcscmp(child_cls, L"Chrome_WidgetWin_1") == 0 ||
                           wcscmp(child_cls, L"Chrome_WidgetWin_0") == 0)) {
                        reinterpret_cast<EnumCtx*>(child_lparam)->target = child;
                        return FALSE;
                      }
                      return TRUE;
                    },
                    lparam);
                return state->target == nullptr ? TRUE : FALSE;
              },
              reinterpret_cast<LPARAM>(&ctx));

          if (ctx.target == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }

          const UINT scan = MapVirtualKeyW(static_cast<UINT>(vk), MAPVK_VK_TO_VSC);
          const LPARAM down_lparam = static_cast<LPARAM>(1 | (scan << 16));
          const LPARAM up_lparam =
              static_cast<LPARAM>(1 | (scan << 16) | (1 << 30) | (1 << 31));
          PostMessageW(ctx.target, WM_KEYDOWN, static_cast<WPARAM>(vk), down_lparam);
          if (vk == VK_SPACE || vk == VK_RETURN) {
            PostMessageW(ctx.target, WM_CHAR, static_cast<WPARAM>(vk), down_lparam);
          }
          PostMessageW(ctx.target, WM_KEYUP, static_cast<WPARAM>(vk), up_lparam);
          result->Success(flutter::EncodableValue(true));
        } else {
          result->NotImplemented();
        }
      });

  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Apply dark title bar on Windows 10/11 to match Flixora's #090B10 theme.
  if (HMODULE dwm = LoadLibraryW(L"dwmapi.dll")) {
    using DwmSetWindowAttributeFn = HRESULT(WINAPI*)(HWND, DWORD, LPCVOID, DWORD);
    auto set_attr = reinterpret_cast<DwmSetWindowAttributeFn>(
        GetProcAddress(dwm, "DwmSetWindowAttribute"));
    if (set_attr != nullptr) {
      BOOL dark_mode = TRUE;
      constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
      constexpr DWORD kDwmwaCaptionColor = 35;
      const COLORREF caption_color = RGB(9, 11, 16);
      set_attr(GetHandle(), kDwmwaUseImmersiveDarkMode, &dark_mode,
               sizeof(dark_mode));
      set_attr(GetHandle(), kDwmwaCaptionColor, &caption_color,
               sizeof(caption_color));
    }
    FreeLibrary(dwm);
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::SetWindowFullscreen(bool fullscreen) {
  if (fullscreen == is_fullscreen_) {
    return;
  }
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }

  if (fullscreen) {
    saved_style_ = GetWindowLongPtr(hwnd, GWL_STYLE);
    saved_placement_.length = sizeof(WINDOWPLACEMENT);
    GetWindowPlacement(hwnd, &saved_placement_);

    MONITORINFO mi{sizeof(MONITORINFO)};
    if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                       &mi)) {
      SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_ & ~WS_OVERLAPPEDWINDOW);
      SetWindowPos(hwnd, HWND_TOP, mi.rcMonitor.left, mi.rcMonitor.top,
                   mi.rcMonitor.right - mi.rcMonitor.left,
                   mi.rcMonitor.bottom - mi.rcMonitor.top,
                   SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
      is_fullscreen_ = true;
    }
  } else {
    if (saved_style_ != 0) {
      SetWindowLongPtr(hwnd, GWL_STYLE, saved_style_);
    }
    SetWindowPlacement(hwnd, &saved_placement_);
    SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                     SWP_FRAMECHANGED);
    is_fullscreen_ = false;
  }
}

void FlutterWindow::OnDestroy() {
  fullscreen_channel_ = nullptr;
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
