#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

// 前向声明：避免把 method_channel 头文件带进所有包含者。
class ShortPath;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // 注册 `cielora/window` 通道：标题栏配色、收进托盘、真正退出。
  void InstallWindowChannel();

  // 给 Flutter 视图子窗口装上边框穿透，让无边框窗口的拖拽缩放能被系统接手。
  void InstallBorderHitPassthrough();

  // 托盘图标的增删与菜单。
  void ShowTrayIcon();
  void HideTrayIcon();
  void HideToTray();
  void RestoreFromTray();
  void ShowTrayMenu();

  // 绕开关闭拦截，直接结束应用。
  void QuitApp();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // 8.3 短路径查询通道。
  std::unique_ptr<ShortPath> short_path_;

  // 窗口控制通道（cielora/window）。
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_channel_;

  // 是否已放托盘图标，避免重复 NIM_ADD。
  bool tray_icon_added_ = false;

  // 拿到「真正退出」指令后置位，让 WM_CLOSE 不再被拦截。
  bool force_close_ = false;

  // 上次上报给 Dart 的最大化状态，用于只在变化时通知一次。
  bool is_maximized_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
