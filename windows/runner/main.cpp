#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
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

  // 单实例：同一个用户会话里只允许存在一个 Cielora 窗口。
  // 已经有一个在跑时，把它的窗口提到前台然后直接退出，避免重复双击开出多个实例
  // （多实例会抢同一份 shared_preferences 与音频设备）。
  HANDLE instance_mutex =
      ::CreateMutexW(nullptr, TRUE, L"Local\\Cielora.SingleInstance.v1");
  if (instance_mutex != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
    if (existing != nullptr) {
      // 三种状态都要能拉回来：最小化、隐藏到托盘（SW_HIDE）、正常但被别的窗口盖住。
      if (::IsIconic(existing)) {
        ::ShowWindow(existing, SW_RESTORE);
      } else if (!::IsWindowVisible(existing)) {
        ::ShowWindow(existing, SW_SHOW);
      }
      ::BringWindowToTop(existing);
      ::SetForegroundWindow(existing);
      ::CloseHandle(instance_mutex);
      return EXIT_SUCCESS;
    }
    // 互斥量还在但找不到窗口：说明上一个实例崩溃退出、留下了孤儿互斥量。
    // 这种情况必须继续启动，否则用户双击后毫无反应，只能去任务管理器里杀进程。
    // 继续持有多数情况下无害（真正的实例会先抢到窗口）。
    ::CloseHandle(instance_mutex);
    instance_mutex = nullptr;
  }

  flutter::DartProject project(L"data");

  // Windows 默认的 Impeller OpenGLES 在本应用的动画与分栏合成下明显卡顿，
  // 固定改用 Skia 渲染；调试/分析时仍可通过引擎环境开关覆盖。
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);

  // 初始窗口：按当前显示器工作区取 92% × 90%，上限 1440×950，并居中显示。
  // 旧模板写死 1280×720，在高分屏上偏局促；这里一次算好，启动后不再被二次改尺寸。
  RECT work_area{};
  if (!::SystemParametersInfo(SPI_GETWORKAREA, 0, &work_area, 0)) {
    work_area = RECT{0, 0, 1920, 1040};
  }
  const double work_width = static_cast<double>(work_area.right - work_area.left);
  const double work_height = static_cast<double>(work_area.bottom - work_area.top);

  // Win32Window::Create 会按 DPI 把逻辑像素换算成物理像素，所以这里先算逻辑尺寸。
  UINT dpi = 96;
  if (HMODULE user32 = ::GetModuleHandleW(L"user32.dll")) {
    using GetDpiForSystemFn = UINT(WINAPI*)();
    auto get_dpi = reinterpret_cast<GetDpiForSystemFn>(
        ::GetProcAddress(user32, "GetDpiForSystem"));
    if (get_dpi != nullptr) {
      dpi = get_dpi();
    }
  }
  const double scale = static_cast<double>(dpi) / 96.0;

  // 默认启动尺寸固定 1336×864：对齐 docs/layout-skeleton.md 的 5 列网格
  // （240 导航 + 52 留白 + 5×196 封面 + 4×16 间距），高度与主流音乐客户端同档。
  // 仅当工作区比这个尺寸更小时才收缩，且不低于 layout-skeleton.md 的 1024×640 下限。
  double width = 1336.0;
  double height = 864.0;
  if (width * scale > work_width) width = work_width / scale;
  if (height * scale > work_height) height = work_height / scale;
  if (width < 1024.0) width = 1024.0;
  if (height < 640.0) height = 640.0;

  const double left =
      (work_area.left + (work_width - width * scale) / 2.0) / scale;
  const double top =
      (work_area.top + (work_height - height * scale) / 2.0) / scale;

  Win32Window::Point origin(static_cast<unsigned int>(left < 0 ? 0 : left),
                            static_cast<unsigned int>(top < 0 ? 0 : top));
  Win32Window::Size size(static_cast<unsigned int>(width),
                         static_cast<unsigned int>(height));
  if (!window.Create(L"Cielora", origin, size)) {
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
