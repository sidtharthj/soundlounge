#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // One copy at a time: two would overwrite each other's library.
  ::CreateMutexW(nullptr, FALSE, L"SoundLoungePocket.SingleInstance");
  if (::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND open = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"SoundLounge");
    if (open != nullptr) {
      // It may be minimised, or hidden while it plays from the tray.
      ::ShowWindow(open, ::IsIconic(open) ? SW_RESTORE : SW_SHOW);
      ::SetForegroundWindow(open);
    }
    return EXIT_SUCCESS;
  }

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // Windows picks the GPU. --gpu=low and --gpu=high force one, for testing.
  for (const std::string &argument : command_line_arguments) {
    if (argument == "--gpu=low") {
      project.set_gpu_preference(flutter::GpuPreference::LowPowerPreference);
    } else if (argument == "--gpu=high") {
      project.set_gpu_preference(
          flutter::GpuPreference::HighPerformancePreference);
    }
  }

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  // The most it starts with. Usually less, see DeviceFrame::StartBounds.
  Win32Window::Size size(512, 800);
  if (!window.Create(L"SoundLounge", size)) {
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
