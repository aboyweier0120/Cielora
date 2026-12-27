#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>
#include <commctrl.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "short_path.h"

#pragma comment(lib, "comctl32.lib")

namespace {

// 托盘图标的回调消息，取 WM_APP 之后的自定义区间。
constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kTrayIconId = 1;
constexpr int kTrayMenuShow = 1;
constexpr int kTrayMenuQuit = 2;

// Flutter 视图子窗口的边框穿透子类化 id。
constexpr UINT_PTR kBorderSubclassId = 1;

// Flutter 把画面渲染在一个铺满客户区的子窗口（FLUTTERVIEW）里，鼠标永远先
// 命中这个子窗口，主窗口的 WM_NCHITTEST 根本轮不到执行——所以无边框窗口
// 在实机上"拖不动大小"。这里在视图窗口的边缘一圈返回 HTTRANSPARENT，让命中
// 穿透回父窗口，由父窗口的 WM_NCHITTEST 给出 HTLEFT 等边框值，系统才会跑
// 真正的尺寸调整循环。离开边缘立刻恢复 HTCLIENT，Flutter 自己的鼠标交互不受
// 影响。
LRESULT CALLBACK BorderHitSubclassProc(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR subclass_id,
                                       DWORD_PTR ref_data) {
  if (message == WM_NCHITTEST) {
    HWND top = reinterpret_cast<HWND>(ref_data);
    if (top != nullptr && ::IsWindow(top)) {
      const POINT pt{static_cast<short>(LOWORD(lparam)),
                     static_cast<short>(HIWORD(lparam))};
      RECT frame{};
      ::GetWindowRect(top, &frame);
      const UINT dpi = ::GetDpiForWindow(top);
      const int border = ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                         ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      if (!::IsZoomed(top) &&
          (pt.x < frame.left + border || pt.x >= frame.right - border ||
           pt.y < frame.top + border || pt.y >= frame.bottom - border)) {
        return HTTRANSPARENT;
      }
    }
  }
  return ::DefSubclassProc(hwnd, message, wparam, lparam);
}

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
  InstallBorderHitPassthrough();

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

  // 客户区重算一次：首帧创建时如果不强制 FRAMECHANGED，系统可能仍按「带标题
  // 栏」的尺寸摆一帧，表现就是"启动有标题栏、一缩放才变无边框"。
  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    ::SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  }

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
        } else if (method == "windowClose") {
          // 和系统关闭按钮同一条路径：交给 Dart 决定是收托盘还是退出。
          HWND hwnd = GetHandle();
          if (hwnd != nullptr) {
            ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success();
        } else if (method == "windowMinimize") {
          HWND hwnd = GetHandle();
          if (hwnd != nullptr) {
            ::ShowWindow(hwnd, SW_MINIMIZE);
          }
          result->Success();
        } else if (method == "windowToggleMaximize") {
          HWND hwnd = GetHandle();
          if (hwnd == nullptr) {
            result->Success(flutter::EncodableValue(false));
            return;
          }
          const bool zoomed = ::IsZoomed(hwnd) != 0;
          ::ShowWindow(hwnd, zoomed ? SW_RESTORE : SW_MAXIMIZE);
          result->Success(flutter::EncodableValue(!zoomed));
        } else if (method == "windowIsMaximized") {
          HWND hwnd = GetHandle();
          const bool zoomed = hwnd != nullptr && ::IsZoomed(hwnd) != 0;
          result->Success(flutter::EncodableValue(zoomed));
        } else if (method == "windowStartDrag") {
          // 自绘顶栏没有系统标题栏，拖动窗口靠系统自己的移动循环：
          // 放掉鼠标捕获，再伪造一次「按住了标题栏」。
          HWND hwnd = GetHandle();
          if (hwnd != nullptr) {
            ::ReleaseCapture();
            ::SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
          }
          result->Success();
        } else {
          result->NotImplemented();
        }
      });
}

void FlutterWindow::InstallBorderHitPassthrough() {
  if (!flutter_controller_ || !flutter_controller_->view()) {
    return;
  }
  HWND view = flutter_controller_->view()->GetNativeWindow();
  HWND top = GetHandle();
  if (view == nullptr || top == nullptr) {
    return;
  }
  ::SetWindowSubclass(view, BorderHitSubclassProc, kBorderSubclassId,
                      reinterpret_cast<DWORD_PTR>(top));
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
  // 无边框窗口的消息必须抢在 Flutter 嵌入层之前处理。
  //
  // 嵌入层会先消费掉一部分窗口消息（WM_NCCALCSIZE、WM_NCHITTEST 都在里面），
  // 一旦先交给它，系统标题栏就会一直留着——这正是之前"自绘顶栏下面还挂着
  // 一条 Cielora 标题栏"的原因。这里是它们唯一正确的落点。
  switch (message) {
    case WM_NCCALCSIZE: {
      // 客户区直接覆盖整个窗口：系统那条「Cielora + 最小化/最大化/关闭」
      // 就不再画，窗口外观全部由 Flutter 负责。
      //
      // 注意 wparam：窗口第一次创建时系统传的是 FALSE（lparam 只是一个
      // RECT），拖动/缩放时才是 TRUE。以前只在 TRUE 时返回 0，导致"启动有
      // 标题栏、一缩放就变无边框"——两种情况都必须吃掉这条消息。
      if (wparam == TRUE) {
        // 最大化时系统会按"带边框"的尺寸把窗口外扩到屏幕外，这里收回到
        // 工作区，否则内容四边会被裁掉一条，自绘按钮也会顶出屏幕。
        if (::IsZoomed(hwnd)) {
          auto* params = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
          const UINT dpi = GetDpiForWindow(hwnd);
          const int frame = ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                            ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
          params->rgrc[0].left += frame;
          params->rgrc[0].right -= frame;
          params->rgrc[0].top += frame;
          params->rgrc[0].bottom -= frame;
        }
      }
      return 0;
    }
    case WM_NCHITTEST: {
      // 客户区铺满整窗后系统认不出边框位置，缩放手感要在这里补回来。
      const int x = static_cast<short>(LOWORD(lparam));
      const int y = static_cast<short>(HIWORD(lparam));
      RECT frame{};
      ::GetWindowRect(hwnd, &frame);
      const UINT dpi = GetDpiForWindow(hwnd);
      const int border = ::GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) +
                         ::GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      const bool on_left = x < frame.left + border;
      const bool on_right = x >= frame.right - border;
      const bool on_top = y < frame.top + border;
      const bool on_bottom = y >= frame.bottom - border;
      if (!::IsZoomed(hwnd)) {
        if (on_top && on_left) return HTTOPLEFT;
        if (on_top && on_right) return HTTOPRIGHT;
        if (on_bottom && on_left) return HTBOTTOMLEFT;
        if (on_bottom && on_right) return HTBOTTOMRIGHT;
        if (on_left) return HTLEFT;
        if (on_right) return HTRIGHT;
        if (on_top) return HTTOP;
        if (on_bottom) return HTBOTTOM;
      }
      break;
    }
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONUP:
    case WM_NCLBUTTONDBLCLK: {
      // 无边框窗口的「拖边框缩放」必须由系统自己跑尺寸循环：这条消息一旦
      // 先交给嵌入层就会被消费掉，鼠标按在边框上就毫无反应（用户在实机上
      // 遇到的"变无边框后拖不动大小"）。命中边框/标题区时直接下发。
      switch (static_cast<int>(wparam)) {
        case HTLEFT:
        case HTRIGHT:
        case HTTOP:
        case HTBOTTOM:
        case HTTOPLEFT:
        case HTTOPRIGHT:
        case HTBOTTOMLEFT:
        case HTBOTTOMRIGHT:
        case HTCAPTION:
          return ::DefWindowProcW(hwnd, message, wparam, lparam);
        default:
          break;
      }
      break;
    }
    case WM_GETMINMAXINFO: {
      // 最小窗口 1024×640（docs/layout-skeleton.md §2），按当前 DPI 换算成
      // 物理像素，否则 150% 缩放下用户能把窗口拖到内容区放不下。
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const UINT dpi = GetDpiForWindow(hwnd);
      const double scale = dpi == 0 ? 1.0 : static_cast<double>(dpi) / 96.0;
      info->ptMinTrackSize.x = static_cast<LONG>(1024 * scale);
      info->ptMinTrackSize.y = static_cast<LONG>(640 * scale);

      // 无边框窗口最大化要正好铺满工作区，否则会盖住任务栏或露出桌面。
      MONITORINFO monitor{};
      monitor.cbSize = sizeof(MONITORINFO);
      if (::GetMonitorInfoW(::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST),
                            &monitor)) {
        info->ptMaxPosition.x = monitor.rcWork.left - monitor.rcMonitor.left;
        info->ptMaxPosition.y = monitor.rcWork.top - monitor.rcMonitor.top;
        info->ptMaxSize.x = monitor.rcWork.right - monitor.rcWork.left;
        info->ptMaxSize.y = monitor.rcWork.bottom - monitor.rcWork.top;
      }
      return 0;
    }
    case WM_SIZE: {
      // 最大化/还原后自绘按钮的图标要跟着换，只在状态真的变了时通知。
      const bool maximized = ::IsZoomed(hwnd) != 0;
      if (maximized != is_maximized_) {
        is_maximized_ = maximized;
        if (window_channel_) {
          window_channel_->InvokeMethod(
              "maximizedChanged",
              std::make_unique<flutter::EncodableValue>(maximized));
        }
      }
      break;
    }
  }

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
