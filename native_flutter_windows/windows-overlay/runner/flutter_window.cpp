#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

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
  receive_folder_ = cassette_folder::ReceiveFolderChannel::Create(
      flutter_controller_->engine()->messenger(), GetHandle());
  mini_window_ = cassette_mini::MiniWindowChannel::Create(
      flutter_controller_->engine()->messenger(), GetHandle());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (mini_window_) { mini_window_->Close(); mini_window_.reset(); }
  if (receive_folder_) { receive_folder_->Close(); receive_folder_.reset(); }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (mini_window_ && mini_window_->PreMessage(message, wparam, lparam)) return 0;
  if (receive_folder_ && receive_folder_->HandleMessage(message, wparam)) return 0;
  // Preserve Flutter/plugin message delivery; only then consume mini DPI
  // changes before the base runner's normal-size geometry logic.
  std::optional<LRESULT> flutter_result;
  if (flutter_controller_) {
    flutter_result = flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam, lparam);
  }
  if (mini_window_ && mini_window_->PostFlutterMessage(message, wparam, lparam)) return 0;
  if (flutter_result) return *flutter_result;

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
