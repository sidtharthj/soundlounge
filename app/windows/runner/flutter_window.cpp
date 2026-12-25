#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {
// Timers. DeviceFrame has 3.
constexpr UINT_PTR kShowAnyway = 1, kGrowAnyway = 2;
// Messages from this window to itself.
constexpr UINT kSetBig = WM_APP + 1, kGrow = WM_APP + 2;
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

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "soundlounge/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "big") return result->NotImplemented();
    // Later, because the window waits for Flutter's next picture, and Flutter is
    // still busy with this call.
    const bool* big = std::get_if<bool>(call.arguments());
    PostMessage(GetHandle(), kSetBig, big && *big, 0);
    result->Success();
  });

  // lib/desktop shows the window once it is dressed and in its place. If that
  // never happens, a window in the wrong place still beats none.
  SetTimer(GetHandle(), kShowAnyway, 4000, nullptr);

  return true;
}

void FlutterWindow::SetBig(bool big) {
  HWND window = GetHandle();
  if (!big && growing_) {
    growing_ = false;
    FitContent();
    return;
  }
  if (!big || IsZoomed(window) || IsIconic(window) || !IsWindowVisible(window)) {
    SendMessage(window, WM_SYSCOMMAND, big ? SC_MAXIMIZE : SC_RESTORE, 0);
    return;
  }
  MONITORINFO monitor = {sizeof(monitor)};
  GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor);
  growing_ = true;
  flutter_controller_->engine()->SetNextFrameCallback(
      [window] { PostMessage(window, kGrow, 0, 0); });
  SetTimer(window, kGrowAnyway, 500, nullptr);
  // This waits for the picture as well, but only for a tenth of a second.
  MoveWindow(flutter_controller_->view()->GetNativeWindow(), 0, 0,
             monitor.rcMonitor.right - monitor.rcMonitor.left,
             monitor.rcMonitor.bottom - monitor.rcMonitor.top, FALSE);
}

void FlutterWindow::Grow() {
  KillTimer(GetHandle(), kGrowAnyway);
  if (!growing_) return;
  growing_ = false;
  // Until the picture is on the screen.
  DwmFlush();
  SendMessage(GetHandle(), WM_SYSCOMMAND, SC_MAXIMIZE, 0);
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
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
    case WM_SHOWWINDOW:
      KillTimer(hwnd, kShowAnyway);
      break;
    case WM_TIMER:
      if (wparam == kShowAnyway) {
        Show();
        return 0;
      }
      if (wparam == kGrowAnyway) {
        Grow();
        return 0;
      }
      break;
    case kSetBig:
      SetBig(wparam != 0);
      return 0;
    case kGrow:
      Grow();
      return 0;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
