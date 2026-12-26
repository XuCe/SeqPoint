#include "flutter_window.h"

#include <optional>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"
#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include <audioplayers_windows/audioplayers_windows_plugin.h>
#include <flutter_secure_storage_windows/flutter_secure_storage_windows_plugin.h>
#include <native_adaptive_toolbox/native_adaptive_toolbox_plugin.h>
#include <record_windows/record_windows_plugin_c_api.h>
#include <speech_to_text_windows/speech_to_text_windows.h>
#include <window_manager/window_manager_plugin.h>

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
  pending_invite_ = project_.dart_entrypoint_arguments() == std::vector<std::string>{"--gateway-invite"};
  gateway_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "seqpoint/gateway",
      &flutter::StandardMethodCodec::GetInstance());
  gateway_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "take") { result->NotImplemented(); return; }
    result->Success(flutter::EncodableValue(pending_invite_));
    pending_invite_ = false;
  });
  DesktopMultiWindowSetWindowCreatedCallback([](void* controller) {
    auto* view_controller =
        reinterpret_cast<flutter::FlutterViewController*>(controller);
    // The updater is process-wide; registering it again terminates the app.
    auto* registry = view_controller->engine();
    DesktopMultiWindowPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("DesktopMultiWindowPlugin"));
    NativeAdaptiveToolboxPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("NativeAdaptiveToolboxPlugin"));
    WindowManagerPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("WindowManagerPlugin"));
    FlutterSecureStorageWindowsPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("FlutterSecureStorageWindowsPlugin"));
    AudioplayersWindowsPluginRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("AudioplayersWindowsPlugin"));
    RecordWindowsPluginCApiRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("RecordWindowsPluginCApi"));
    SpeechToTextWindowsRegisterWithRegistrar(
        registry->GetRegistrarForPlugin("SpeechToTextWindows"));
  });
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
  gateway_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == GatewayInviteMessage() && gateway_channel_) {
    pending_invite_ = true;
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    gateway_channel_->InvokeMethod("open", nullptr);
    return 0;
  }
  if (message == ActivateMainMessage()) {
    ShowWindow(hwnd, SW_SHOW);
    ShowWindow(hwnd, SW_RESTORE);
    SetForegroundWindow(hwnd);
    return 0;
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
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
