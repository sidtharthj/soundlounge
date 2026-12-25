#include "device_frame.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <windowsx.h>

#include <algorithm>
#include <array>
#include <cmath>

namespace {

// Logical pixels. The shorter side may shrink to kShort, the longer to kLong.
// Any smaller, and an upright device has no room for YouTube's picture.
constexpr double kShort = 250, kLong = 336;
constexpr double kGrip = 5;

// FlutterWindow has 1 and 2.
constexpr UINT_PTR kAnimateAgain = 3;

constexpr const wchar_t kShadowClass[] = L"SOUNDLOUNGE_SHADOW";

// The light comes from the top left. A tight layer where the device touches the
// desk, and a wide soft one.
struct Layer {
  double sigma, dx, dy, strength;
};
constexpr Layer kLayers[] = {{2.5, 0.8, 1.6, 0.30}, {13.0, 3.0, 9.0, 0.34}};
constexpr double kReach = 50;

// The corner of the body. Must match bodyRadius() in lib/device/device_shell.dart.
double Radius(double width, double height, double scale) {
  const double w = width / scale, h = height / scale;
  const bool wide = w > h * 1.15;
  const double fit =
      std::min({1.0, w / (wide ? 640 : 360), h / (wide ? 360 : 640)});
  return (12 + std::clamp(std::min(w, h) / fit * 0.04, 12.0, 28.0)) * fit * scale;
}

// Distance from a point to the edge of a rounded rectangle at the origin,
// negative inside.
double EdgeDistance(double x, double y, double width, double height, double r) {
  const double qx = std::abs(x - width / 2) - width / 2 + r;
  const double qy = std::abs(y - height / 2) - height / 2 + r;
  return std::hypot(std::max(qx, 0.0), std::max(qy, 0.0)) +
         std::min(std::max(qx, qy), 0.0) - r;
}

// How dark a blurred edge is, by distance in sigmas from -4 to 4.
double Falloff(double d) {
  static const auto table = [] {
    std::array<float, 1025> t{};
    for (int i = 0; i <= 1024; ++i)
      t[i] = static_cast<float>(0.5 * std::erfc((i / 128.0 - 4) / std::sqrt(2.0)));
    return t;
  }();
  return table[static_cast<int>(std::clamp((d + 4) * 128, 0.0, 1024.0))];
}

// Windows shows and hides it along with the device, but it would do so over a
// device that fills the screen too. UpdateShadow alone decides.
LRESULT CALLBACK ShadowProc(HWND shadow, UINT message, WPARAM wparam, LPARAM lparam) {
  if (message == WM_SHOWWINDOW && lparam != 0) return 0;
  return DefWindowProc(shadow, message, wparam, lparam);
}

}  // namespace

RECT DeviceFrame::StartBounds(int width, int height) {
  MONITORINFO monitor = {sizeof(monitor)};
  HMONITOR screen = MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY);
  GetMonitorInfo(screen, &monitor);
  // The process is per-monitor aware, so this is the main screen's scale.
  const double scale = GetDpiForSystem() / 96.0;
  const RECT& work = monitor.rcWork;
  // Within a quarter of the screen: half its height and half its width.
  const double quarter = std::min((work.bottom - work.top) / 2.0 / (height * scale),
                                  (work.right - work.left) / 2.0 / (width * scale));
  const double fit = std::min(1.0, std::max(quarter, kLong / height));
  const LONG w = std::lround(std::max(width * fit, kShort) * scale), h = std::lround(height * scale * fit);
  const LONG x = (work.left + work.right - w) / 2, y = (work.top + work.bottom - h) / 2;
  return {x, y, x + w, y + h};
}

double DeviceFrame::Scale() const { return GetDpiForWindow(window_) / 96.0; }

void DeviceFrame::Attach(HWND window) {
  window_ = window;
  // No system frame, shadow or rounding: all of that is drawn here instead.
  const DWMNCRENDERINGPOLICY policy = DWMNCRP_DISABLED;
  DwmSetWindowAttribute(window, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy));
  // An empty blur region blurs nothing, but has the window's alpha respected.
  HRGN nothing = CreateRectRgn(0, 0, -1, -1);
  DWM_BLURBEHIND blur = {DWM_BB_ENABLE | DWM_BB_BLURREGION, TRUE, nothing, FALSE};
  DwmEnableBlurBehindWindow(window, &blur);
  DeleteObject(nothing);

  WNDCLASS shadow_class = {};
  shadow_class.lpfnWndProc = ShadowProc;
  shadow_class.hInstance = GetModuleHandle(nullptr);
  shadow_class.lpszClassName = kShadowClass;
  RegisterClass(&shadow_class);
  // Owned by the device, so it follows it to other desktops and when minimised.
  // It lies above it, but has a hole where the body is, and lets clicks through.
  shadow_ = CreateWindowEx(
      WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kShadowClass, L"", WS_POPUP, 0, 0, 0, 0, window, nullptr,
      GetModuleHandle(nullptr), nullptr);

  SetWindowPos(window, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

void DeviceFrame::AttachContent(HWND content) {
  content_ = content;
  SetWindowSubclass(content, ContentProc, 1, reinterpret_cast<DWORD_PTR>(this));
}

// The Flutter view covers the window, so it has to give up the edges.
LRESULT CALLBACK DeviceFrame::ContentProc(HWND content, UINT message, WPARAM wparam,
                                          LPARAM lparam, UINT_PTR id, DWORD_PTR frame) {
  if (message == WM_NCHITTEST) {
    const POINT at = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (reinterpret_cast<DeviceFrame*>(frame)->HitTest(at) != HTCLIENT) return HTTRANSPARENT;
  } else if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(content, ContentProc, id);
  }
  return DefSubclassProc(content, message, wparam, lparam);
}

LRESULT DeviceFrame::HitTest(POINT at) const {
  if (IsZoomed(window_)) return HTCLIENT;
  RECT r;
  GetWindowRect(window_, &r);
  const double scale = Scale(), w = r.right - r.left, h = r.bottom - r.top;
  const double x = at.x - r.left + 0.5, y = at.y - r.top + 0.5;
  const double radius = Radius(w, h, scale);
  if (EdgeDistance(x, y, w, h, radius) < -kGrip * scale) return HTCLIENT;
  const double corner = std::max(radius, 16 * scale);
  const bool left = x < corner, right = x > w - corner;
  const bool top = y < corner, bottom = y > h - corner;
  if (top) return left ? HTTOPLEFT : right ? HTTOPRIGHT : HTTOP;
  if (bottom) return left ? HTBOTTOMLEFT : right ? HTBOTTOMRIGHT : HTBOTTOM;
  return left ? HTLEFT : HTRIGHT;
}

// A small device may be tall or wide, but not small both ways.
void DeviceFrame::KeepUsable(WPARAM edge, RECT* r) const {
  const LONG least = std::lround(kLong * Scale());
  const LONG w = r->right - r->left, h = r->bottom - r->top;
  if (w >= least || h >= least) return;
  if (edge == WMSZ_LEFT || (w > h && (edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT))) {
    r->left = r->right - least;
  } else if (edge == WMSZ_RIGHT || (w > h && (edge == WMSZ_TOPRIGHT || edge == WMSZ_BOTTOMRIGHT))) {
    r->right = r->left + least;
  } else if (edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT) {
    r->top = r->bottom - least;
  } else {
    r->bottom = r->top + least;
  }
}

// Windows' own way of enlarging would stretch the picture of the small device.
void DeviceFrame::Animate(bool on) {
  const BOOL off = !on;
  DwmSetWindowAttribute(window_, DWMWA_TRANSITIONS_FORCEDISABLED, &off, sizeof(off));
}

void DeviceFrame::AllowMaximise(bool on) {
  const LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  SetWindowLongPtr(window_, GWL_STYLE, on ? style | WS_MAXIMIZEBOX : style & ~WS_MAXIMIZEBOX);
}

// Windows would stop at the taskbar, and gets the size wrong on second monitors.
void DeviceFrame::Cover(WINDOWPOS* pos) {
  RECT at;
  GetWindowRect(window_, &at);
  if (!(pos->flags & SWP_NOMOVE)) OffsetRect(&at, pos->x - at.left, pos->y - at.top);
  if (!(pos->flags & SWP_NOSIZE)) {
    at.right = at.left + pos->cx;
    at.bottom = at.top + pos->cy;
  }
  MONITORINFO monitor = {sizeof(monitor)};
  if (!GetMonitorInfo(MonitorFromRect(&at, MONITOR_DEFAULTTONEAREST), &monitor)) return;
  const RECT& all = monitor.rcMonitor;
  pos->x = all.left;
  pos->y = all.top;
  pos->cx = all.right - all.left;
  pos->cy = all.bottom - all.top;
  pos->flags = (pos->flags & ~(SWP_NOMOVE | SWP_NOSIZE)) | SWP_NOCOPYBITS;
  if (!IsWindowVisible(window_)) return;
  if (shadow_) ShowWindow(shadow_, SW_HIDE);
  // Flutter draws the large picture before the window grows around it, or the
  // small one would lie in the corner of the screen meanwhile. FlutterWindow has
  // usually seen to that already, but not when Windows itself asked for the size.
  if (content_) MoveWindow(content_, 0, 0, pos->cx, pos->cy, FALSE);
}

std::optional<LRESULT> DeviceFrame::Handle(UINT message, WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      // All of the window is content.
      if (wparam) return 0;
      break;
    case WM_NCPAINT:
      return 0;
    case WM_NCACTIVATE:
      // -1: change state without drawing the classic frame.
      return DefWindowProc(window_, message, wparam, -1);
    case WM_ERASEBKGND:
      return 1;
    case WM_NCHITTEST:
      return HitTest({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const LONG least = std::lround(kShort * Scale());
      info->ptMinTrackSize = {least, least};
      // The largest picture graphics cards draw; Windows would stop at the desktop.
      info->ptMaxTrackSize = {16384, 16384};
      return 0;
    }
    case WM_SYSCOMMAND:
      switch (wparam & 0xFFF0) {
        case SC_MAXIMIZE:
          Animate(false);
          break;
        case SC_MOVE:
        case SC_SIZE:
          if (IsZoomed(window_)) return 0;
          break;
      }
      break;
    case WM_TIMER:
      if (wparam != kAnimateAgain) break;
      KillTimer(window_, kAnimateAgain);
      if (!IsZoomed(window_)) Animate(true);
      return 0;
    case WM_WINDOWPOSCHANGING: {
      auto* pos = reinterpret_cast<WINDOWPOS*>(lparam);
      const UINT still = SWP_NOMOVE | SWP_NOSIZE;
      if (IsZoomed(window_) && !IsIconic(window_) && (pos->flags & still) != still) Cover(pos);
      break;
    }
    case WM_DISPLAYCHANGE:
      // Any size will do, see above.
      if (IsZoomed(window_) && !IsIconic(window_))
        SetWindowPos(window_, nullptr, 0, 0, 1, 1, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
      break;
    case WM_SIZING:
      KeepUsable(wparam, reinterpret_cast<RECT*>(lparam));
      return TRUE;
    case WM_NCLBUTTONDOWN:
      if (wparam == HTCAPTION) {
        // The body is being dragged; this returns when it is let go. Flutter saw
        // the button go down but not up again.
        if (IsZoomed(window_)) return 0;
        // An object lies where it is put: without the box, the edges of the
        // screen do not make it larger.
        AllowMaximise(false);
        DefWindowProc(window_, message, wparam, lparam);
        AllowMaximise(true);
        POINT at;
        GetCursorPos(&at);
        ScreenToClient(content_, &at);
        PostMessage(content_, WM_LBUTTONUP, 0, MAKELPARAM(at.x, at.y));
        return 0;
      }
      break;
  }
  return std::nullopt;
}

void DeviceFrame::UpdateShadow() {
  if (!shadow_) return;
  const bool big = IsZoomed(window_);
  if (big != was_big_ && !IsIconic(window_)) {
    was_big_ = big;
    if (!big) SetTimer(window_, kAnimateAgain, 500, nullptr);
  }
  if (big || !IsWindowVisible(window_) || IsIconic(window_)) {
    ShowWindow(shadow_, SW_HIDE);
    return;
  }
  RECT bounds;
  GetWindowRect(window_, &bounds);
  const double scale = Scale();
  const LONG w = bounds.right - bounds.left, h = bounds.bottom - bounds.top;
  if (w != drawn_.cx || h != drawn_.cy || scale != drawn_scale_) {
    DrawShadow(bounds);
    drawn_ = {w, h};
    drawn_scale_ = scale;
  }
  const int reach = std::lround(kReach * scale);
  SetWindowPos(shadow_, nullptr, bounds.left - reach, bounds.top - reach, 0, 0,
               SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

void DeviceFrame::DrawShadow(const RECT& bounds) {
  const double scale = Scale();
  const int reach = std::lround(kReach * scale);
  const int w = bounds.right - bounds.left, h = bounds.bottom - bounds.top;
  SIZE size = {w + 2 * reach, h + 2 * reach};
  BITMAPINFO info = {};
  info.bmiHeader = {sizeof(BITMAPINFOHEADER), size.cx, -size.cy, 1, 32, BI_RGB};
  void* bits = nullptr;
  HDC dc = CreateCompatibleDC(nullptr);
  HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (bitmap) {
    HGDIOBJ before = SelectObject(dc, bitmap);
    auto* pixels = static_cast<DWORD*>(bits);
    const double radius = Radius(w, h, scale);
    // Past the corners every row, and every pixel in a row, is like the last one.
    const int corner = reach + static_cast<int>(std::ceil(radius + 10 * scale));
    for (int y = 0; y < size.cy; ++y) {
      DWORD* row = pixels + static_cast<size_t>(y) * size.cx;
      if (y > corner && y < size.cy - corner) {
        std::copy(row - size.cx, row, row);
        continue;
      }
      for (int x = 0; x < size.cx; ++x) {
        if (x > corner && x < size.cx - corner) {
          row[x] = row[x - 1];
          continue;
        }
        const double px = x + 0.5 - reach, py = y + 0.5 - reach;
        double light = 1;
        for (const Layer& l : kLayers) {
          const double d = EdgeDistance(px - l.dx * scale, py - l.dy * scale, w, h, radius);
          light *= 1 - l.strength * Falloff(d / (l.sigma * scale));
        }
        const double outside = std::clamp(EdgeDistance(px, py, w, h, radius) + 0.5, 0.0, 1.0);
        row[x] = static_cast<DWORD>(std::lround((1 - light) * outside * 255)) << 24;
      }
    }
    POINT from = {}, to = {bounds.left - reach, bounds.top - reach};
    BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(shadow_, nullptr, &to, &size, dc, &from, 0, &blend, ULW_ALPHA);
    SelectObject(dc, before);
    DeleteObject(bitmap);
  }
  DeleteDC(dc);
}
