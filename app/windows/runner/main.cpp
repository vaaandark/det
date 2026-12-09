#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <windows.h>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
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

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  RECT work_area{};
  unsigned int target_width = 1280;
  unsigned int target_height = 720;
  unsigned int origin_x = 40;
  unsigned int origin_y = 40;
  if (::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_area, 0)) {
    const POINT pt = {work_area.left, work_area.top};
    HMONITOR monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
    const UINT dpi = FlutterDesktopGetDpiForMonitor(monitor);
    const double scale = dpi > 0 ? dpi / 96.0 : 1.0;
    const double raw_work_w = (work_area.right - work_area.left) / scale;
    const double raw_work_h = (work_area.bottom - work_area.top) / scale;
    const unsigned int work_w =
        static_cast<unsigned int>(raw_work_w > 480.0 ? raw_work_w : 480.0);
    const unsigned int work_h =
        static_cast<unsigned int>(raw_work_h > 540.0 ? raw_work_h : 540.0);
    const unsigned int max_w = work_w > 32 ? work_w - 32 : work_w;
    const unsigned int max_h = work_h > 32 ? work_h - 32 : work_h;
    if (target_width > max_w) target_width = max_w;
    if (target_height > max_h) target_height = max_h;
    const double left_dip = work_area.left / scale;
    const double top_dip = work_area.top / scale;
    const double centered_x = left_dip + (work_w - target_width) / 2.0;
    const double centered_y = top_dip + (work_h - target_height) / 2.0;
    origin_x = static_cast<unsigned int>(centered_x > 0.0 ? centered_x : 0.0);
    origin_y = static_cast<unsigned int>(centered_y > 0.0 ? centered_y : 0.0);
  }
  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(target_width, target_height);
  if (!window.Create(L"det", origin, size)) {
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
