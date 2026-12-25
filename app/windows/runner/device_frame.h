#ifndef RUNNER_DEVICE_FRAME_H_
#define RUNNER_DEVICE_FRAME_H_

#include <windows.h>

#include <optional>

// Makes a window look like an object lying on the desktop: no frame, pixels as
// see-through as Flutter leaves them, a soft shadow, and edges that resize.
// Maximised, it covers the whole monitor, taskbar and all, and has none of that.
// It is a real maximised window, so that Windows remembers both of its sizes.
class DeviceFrame {
 public:
  // A pop-up, because Windows gives any other window a caption.
  static constexpr DWORD kStyle =
      WS_POPUP | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX;

  // Where a window of this logical size starts: the middle of the main screen,
  // smaller when it would not fit there.
  static RECT StartBounds(int width, int height);

  void Attach(HWND window);
  void AttachContent(HWND content);

  // What to answer to a message, or nothing for the usual handling.
  std::optional<LRESULT> Handle(UINT message, WPARAM wparam, LPARAM lparam);

  // Call when the window has finished moving, resizing, showing or hiding.
  void UpdateShadow();

 private:
  double Scale() const;
  LRESULT HitTest(POINT screen_point) const;
  void KeepUsable(WPARAM edge, RECT* rect) const;
  void DrawShadow(const RECT& bounds);
  void Cover(WINDOWPOS* pos);
  void Animate(bool on);
  void AllowMaximise(bool on);
  static LRESULT CALLBACK ContentProc(HWND content, UINT message, WPARAM wparam,
                                      LPARAM lparam, UINT_PTR id,
                                      DWORD_PTR frame);

  HWND window_ = nullptr;
  HWND content_ = nullptr;
  HWND shadow_ = nullptr;
  SIZE drawn_ = {};
  double drawn_scale_ = 0;
  bool was_big_ = false;
};

#endif  // RUNNER_DEVICE_FRAME_H_
