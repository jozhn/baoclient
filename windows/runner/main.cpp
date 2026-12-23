#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // A second iroh endpoint using the same saved key can displace the first
  // connection at the relay. Check older builds too, before reading the key.
  HANDLE singleton = CreateMutexW(nullptr, FALSE, L"Local\\dev.baoclient.link-v2");
  if (!singleton) return EXIT_FAILURE;
  const bool running = GetLastError() == ERROR_ALREADY_EXISTS;
  HWND existing = FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"BaoClient");
  if (running || existing) {
    if (existing) {
      ShowWindowAsync(existing, IsIconic(existing) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(existing);
    }
    CloseHandle(singleton);
    return EXIT_SUCCESS;
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // OLE initializes apartment-threaded COM for plugins and RegisterDragDrop.
  struct OleScope {
    HRESULT status = ::OleInitialize(nullptr);
    ~OleScope() {
      if (SUCCEEDED(status)) ::OleUninitialize();
    }
  } ole_scope;

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"BaoClient", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  CloseHandle(singleton);
  return EXIT_SUCCESS;
}
