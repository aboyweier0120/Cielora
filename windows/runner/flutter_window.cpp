#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "short_path.h"

namespace {

// 托盘图标的回调消息，取 WM_APP 之后的自定义区间。
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayIconId = 1;
constexpr int kTrayMenuShow = 1;
constexpr int kTrayMenuQuit = 2;

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // 8.3 短路径查询：供 Dart 侧绕开 WinRT Uri 的 ANSI 代码页问题。
  short_path_ = std::make_unique<ShortPath>(
      flutter_controller_->engine()->messenger());
  short_path_->Install();

  InstallWindowChannel();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. This is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // 先释放通道：它持有 messenger 指针，必须在引擎销毁之前析构。
  HideTrayIcon();
  window_channel_ = nullptr;
  short_path_ = nullptr;

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::InstallWindowChannel() {
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "cielora/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "setFrameTheme") {
          bool dark = false;
          if (const bool* value = std::get_if<bool>(call.arguments())) {
            dark = *value;
          }
          SetFrameColors(dark);
          result->Success();
        } else if (method == "hideToTray") {
          HideToTray();
          result->Success();
        } else if (method == "showWindow") {
          RestoreFromTray();
          result->Success();
        } else if (method == "quitApp") {
          QuitApp();
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::ShowTrayIcon() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(NOTIFYICONDATAW);
  data.hWnd = hwnd;
  data.uID = kTrayIconId;
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon =
      ::LoadIconW(::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  ::lstrcpynW(data.szTip, L"Cielora", ARRAYSIZE(data.szTip));
  if (::Shell_NotifyIconW(tray_icon_added_ ? NIM_MODIFY : NIM_ADD, &data)) {
    tray_icon_added_ = true;
  }
}

void FlutterWindow::HideTrayIcon() {
  if (!tray_icon_added_) {
    return;
  }
  NOTIFYICONDATAW data{};
  data.cbSize = sizeof(NOTIFYICONDATAW);
  data.hWnd = GetHandle();
  data.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  tray_icon_added_ = false;
}

void FlutterWindow::HideToTray() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  ::ShowWindow(hwnd, SW_HIDE);
  ShowTrayIcon();
}

void FlutterWindow::RestoreFromTray() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  HideTrayIcon();
  ::ShowWindow(hwnd, SW_SHOW);
  ::ShowWindow(hwnd, SW_RESTORE);
  ::SetForegroundWindow(hwnd);
}

void FlutterWindow::ShowTrayMenu() {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kTrayMenuShow, L"显示主界面");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayMenuQuit, L"退出 Cielora");

  POINT cursor{};
  ::GetCursorPos(&cursor);
  // 托盘菜单要先抢前台，否则点别处菜单不会收起。
  ::SetForegroundWindow(hwnd);
  const int command =
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, cursor.x,
                       cursor.y, 0, hwnd, nullptr);
  ::DestroyMenu(menu);

  if (command == kTrayMenuShow) {
    RestoreFromTray();
  } else if (command == kTrayMenuQuit) {
    QuitApp();
  }
}

void FlutterWindow::QuitApp() {
  HideTrayIcon();
  force_close_ = true;
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_GETMINMAXINFO: {
      // 最小窗口 1024×640（docs/layout-skeleton.md §2）。按当前 DPI 换算成
      // 物理像素，否则 150% 缩放下用户能把窗口拖到内容区放不下。
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = GetDpiForWindow(hwnd);
      const double scale = dpi == 0 ? 1.0 : static_cast<double>(dpi) / 96.0;
      info->ptMinTrackSize.x = static_cast<LONG>(1024 * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(640 * scale);
      return 0;
    }
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_CLOSE:
      // 关闭按钮先交给 Dart：它可能弹窗、可能收进托盘、也可能直接退出。
      if (!force_close_ && window_channel_) {
        window_channel_->InvokeMethod(
            "onCloseRequested",
            std::make_unique<flutter::EncodableValue>());
        return 0;
      }
      break;
    case kTrayMessage: {
      switch (LOWORD(lparam)) {
        case WM_LBUTTONDBLCLK:
        case WM_LBUTTONUP:
          RestoreFromTray();
          break;
        case WM_RBUTTONUP:
        case WM_CONTEXTMENU:
          ShowTrayMenu();
          break;
        default:
          break;
      }
      return 0;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
