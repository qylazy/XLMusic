#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include <memory>
#include <string>

#include "flutter_window.h"
#include "utils.h"

namespace {
// A second launch should reopen the tray player, never run a second writer
// for the library, queue or listening log. No commands or file paths cross
// the process boundary. Auto reset also covers a launch during startup.
using Event = std::unique_ptr<void, decltype(&CloseHandle)>;

void CALLBACK OnLaunch(void* context, BOOLEAN) {
  PostMessageW(static_cast<HWND>(context), xl::kReopen, 0, 0);
}

bool VerifyLaunchSignal(const std::wstring& name, HANDLE primary) {
  Event other(CreateEventW(nullptr, FALSE, FALSE, name.c_str()), CloseHandle);
  return other && SetEvent(other.get()) &&
         WaitForSingleObject(primary, 0) == WAIT_OBJECT_0 &&
         WaitForSingleObject(primary, 0) == WAIT_TIMEOUT;
}
}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  const bool verification = command_line_arguments.size() == 1 &&
                            command_line_arguments[0] == "--verify-package";
  std::wstring name = L"Local\\com.xinglanzhenke.xlmusic.reopen";
  if (verification) name += L".verify." + std::to_wstring(GetCurrentProcessId());
  HANDLE handle = CreateEventW(nullptr, FALSE, FALSE, name.c_str());
  const bool already_open = GetLastError() == ERROR_ALREADY_EXISTS;
  Event launch(handle, CloseHandle);
  if (!launch) return EXIT_FAILURE;
  if (verification) {
    if (!VerifyLaunchSignal(name, launch.get())) return 32;
  } else if (already_open) {
    return SetEvent(launch.get()) ? EXIT_SUCCESS : EXIT_FAILURE;
  }

  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, verification);
  if (!window.Create(L"XLMusic")) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  HANDLE listener = nullptr;
  if (!RegisterWaitForSingleObject(&listener, launch.get(), OnLaunch,
                                   window.GetHandle(), INFINITE, WT_EXECUTEDEFAULT)) {
    return EXIT_FAILURE;
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  UnregisterWaitEx(listener, INVALID_HANDLE_VALUE);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
