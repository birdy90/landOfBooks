#include "flutter_window.h"

#include <commctrl.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "utils.h"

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

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "landofbooks/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "focus") {
      if (::IsIconic(GetHandle())) {
        ::ShowWindow(GetHandle(), SW_RESTORE);
      }
      ::SetForegroundWindow(GetHandle());
    } else if (call.method_name() == "fullScreen") {
      ToggleFullScreen();
    }
    result->Success();
  });
  HWND view = flutter_controller_->view()->GetNativeWindow();
  ::DragAcceptFiles(view, TRUE);
  ::SetWindowSubclass(view, ViewProc, 1, reinterpret_cast<DWORD_PTR>(this));

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

LRESULT CALLBACK FlutterWindow::ViewProc(HWND view, UINT message,
                                         WPARAM wparam, LPARAM lparam,
                                         UINT_PTR id,
                                         DWORD_PTR window) noexcept {
  if (message == WM_DROPFILES) {
    auto* self = reinterpret_cast<FlutterWindow*>(window);
    HDROP drop = reinterpret_cast<HDROP>(wparam);
    flutter::EncodableList paths;
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; i++) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      std::wstring path(length + 1, L'\0');
      ::DragQueryFileW(drop, i, path.data(), length + 1);
      paths.emplace_back(Utf8FromUtf16(path.c_str()));
    }
    ::DragFinish(drop);
    if (self->channel_) {
      self->channel_->InvokeMethod(
          "drop", std::make_unique<flutter::EncodableValue>(paths));
    }
    return 0;
  }
  return ::DefSubclassProc(view, message, wparam, lparam);
}

void FlutterWindow::ToggleFullScreen() {
  HWND window = GetHandle();
  const LONG style = ::GetWindowLong(window, GWL_STYLE);
  if (style & WS_OVERLAPPEDWINDOW) {
    MONITORINFO monitor = {sizeof(monitor)};
    if (::GetWindowPlacement(window, &placement_) &&
        ::GetMonitorInfo(::MonitorFromWindow(window, MONITOR_DEFAULTTOPRIMARY),
                         &monitor)) {
      ::SetWindowLong(window, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
      const RECT& area = monitor.rcMonitor;
      ::SetWindowPos(window, HWND_TOP, area.left, area.top,
                     area.right - area.left, area.bottom - area.top,
                     SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    }
  } else {
    ::SetWindowLong(window, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
    ::SetWindowPlacement(window, &placement_);
    ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER |
                       SWP_FRAMECHANGED);
  }
}

void FlutterWindow::OnDestroy() {
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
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
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
