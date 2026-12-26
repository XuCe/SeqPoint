#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <string>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Keep the handle until process death; the installer waits for all windows.
  const HANDLE updateMutex = ::CreateMutexW(nullptr, FALSE, L"Local\\SeqPointUpdateRunning");
  if (updateMutex == nullptr) return EXIT_FAILURE;

  const bool already_running = ::GetLastError() == ERROR_ALREADY_EXISTS;
  auto command_line_arguments = GetCommandLineArguments();
  if (already_running && command_line_arguments == std::vector<std::string>{"--gateway-invite"}) {
    ::PostMessageW(HWND_BROADCAST, GatewayInviteMessage(), 0, 0);
    return EXIT_SUCCESS;
  }
  if (already_running && command_line_arguments.empty()) {
    // Wake the existing main window instead of contending for the SQLite lock.
    ::PostMessageW(HWND_BROADCAST, ActivateMainMessage(), 0, 0);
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


  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  const auto version = std::string(FLUTTER_VERSION).substr(0, std::string(FLUTTER_VERSION).find('+'));
  const auto title = L"\u5e8f\u70b9 " + std::wstring(version.begin(), version.end());
  if (!window.Create(title.c_str(), origin, size)) {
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
