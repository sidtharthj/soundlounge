#include "hardening.h"

#include <windows.h>
#include <tlhelp32.h>

#include <string>

namespace {

std::wstring FileOf(DWORD process) {
  wchar_t path[MAX_PATH * 4];
  DWORD length = ARRAYSIZE(path);
  HANDLE handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process);
  if (!handle) return L"";
  const BOOL known = QueryFullProcessImageNameW(handle, 0, path, &length);
  CloseHandle(handle);
  if (!known) return L"";
  const std::wstring whole(path, length);
  return whole.substr(whole.find_last_of(L'\\') + 1);
}

bool SameProgram(DWORD process) {
  static const std::wstring own = FileOf(GetCurrentProcessId());
  return process != GetCurrentProcessId() && !own.empty() &&
         _wcsicmp(FileOf(process).c_str(), own.c_str()) == 0;
}

bool AnotherCopyRuns() {
  DWORD session = 0;
  ProcessIdToSessionId(GetCurrentProcessId(), &session);
  HANDLE all = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  // Better one copy too few than one too many.
  if (all == INVALID_HANDLE_VALUE) return true;
  PROCESSENTRY32W entry = {sizeof(entry)};
  bool found = false;
  for (BOOL more = Process32FirstW(all, &entry); more && !found;
       more = Process32NextW(all, &entry)) {
    DWORD where = 0;
    found = ProcessIdToSessionId(entry.th32ProcessID, &where) && where == session &&
            SameProgram(entry.th32ProcessID);
  }
  CloseHandle(all);
  return found;
}

// By its program, because any window can have the same class and title.
BOOL CALLBACK FindDevice(HWND window, LPARAM found) {
  wchar_t name[64] = {};
  DWORD process = 0;
  GetClassNameW(window, name, ARRAYSIZE(name));
  if (wcscmp(name, L"FLUTTER_RUNNER_WIN32_WINDOW") != 0) return TRUE;
  GetWindowThreadProcessId(window, &process);
  if (!SameProgram(process)) return TRUE;
  *reinterpret_cast<HWND*>(found) = window;
  return FALSE;
}

}  // namespace

void HardenProcess() {
  HeapSetInformation(nullptr, HeapEnableTerminationOnCorruption, nullptr, 0);
  // Libraries never come from the folder the app was started in. Leaving out PATH
  // as well, with SetDefaultDllDirectories, makes every DynamicLibrary.open of a
  // plain name fail in Dart, with error 87.
  SetDllDirectoryW(L"");

  PROCESS_MITIGATION_IMAGE_LOAD_POLICY images = {};
  images.NoRemoteImages = 1;
  images.NoLowMandatoryLabelImages = 1;
  // Not PreferSystem32Images: an older msvcp140.dll there would replace the app's own.
  SetProcessMitigationPolicy(ProcessImageLoadPolicy, &images, sizeof(images));

  // No AppInit libraries, and no hooks that other programs load into every window.
  PROCESS_MITIGATION_EXTENSION_POINT_DISABLE_POLICY extensions = {};
  extensions.DisableExtensionPoints = 1;
  SetProcessMitigationPolicy(ProcessExtensionPointDisablePolicy, &extensions,
                             sizeof(extensions));
}

bool IsOnlyCopy() {
  HWND shown = nullptr;
  // Longer than closing takes at the most, see _onExit in lib/main.dart.
  const ULONGLONG enough = GetTickCount64() + 7000;
  while (GetTickCount64() < enough) {
    HANDLE mutex = CreateMutexW(nullptr, FALSE, L"SoundLoungePocket.SingleInstance");
    // Kept until the process ends.
    if (mutex && GetLastError() != ERROR_ALREADY_EXISTS) return true;
    // Any program can make a mutex of this name. On its own it proves nothing.
    if (!AnotherCopyRuns()) return true;
    if (mutex) CloseHandle(mutex);

    HWND window = nullptr;
    EnumWindows(FindDevice, reinterpret_cast<LPARAM>(&window));
    if (window && window != shown) {
      shown = window;
      const bool visible = IsWindowVisible(window) != FALSE;
      // It may be minimised, or hidden while it plays from the tray. Not waiting
      // for it, because it may hang.
      ShowWindowAsync(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(window);
      if (visible) return false;
      // A hidden one may also be closing, and then this one takes over.
    }
    // Keeps the pointer from turning into an hourglass meanwhile.
    MSG message;
    PeekMessageW(&message, nullptr, 0, 0, PM_NOREMOVE);
    Sleep(100);
  }
  return false;
}
