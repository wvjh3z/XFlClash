#include <xboard_desktop/xboard_desktop_plugin_c_api.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <variant>

namespace {

using Value = flutter::EncodableValue;
using Registrar = flutter::PluginRegistrarWindows;

// Both the runner and desktop_webview_window create their HWNDs on the
// platform thread. Only that thread can destroy them. Never queue a raw HWND
// for later use or send synchronous window messages to another thread.
bool IsLocalWindow(HWND hwnd) {
  if (!hwnd || !IsWindow(hwnd)) {
    return false;
  }
  DWORD process_id = 0;
  const DWORD thread_id = GetWindowThreadProcessId(hwnd, &process_id);
  return thread_id == GetCurrentThreadId() &&
         process_id == GetCurrentProcessId();
}

HWND MainWindow(Registrar* registrar) {
  // RegisterPlugins precedes SetChildContent. Resolve the implicit view's
  // parent at call time; the unattached Flutter view is not the runner.
  const auto view = registrar->GetViewById(0);
  const HWND child = view ? view->GetNativeWindow() : nullptr;
  if (!IsLocalWindow(child)) {
    return nullptr;
  }
  const HWND root = GetAncestor(child, GA_ROOT);
  if (root == child || root == HWND_MESSAGE || !IsLocalWindow(root)) {
    return nullptr;
  }
  return root;
}

HWND BorrowedWindow(const Value* argument) {
  if (!argument || (!std::holds_alternative<int32_t>(*argument) &&
                    !std::holds_alternative<int64_t>(*argument))) {
    return nullptr;
  }
  const int64_t handle = argument->LongValue();
  const auto native_handle = static_cast<uintptr_t>(handle);
  if (handle <= 0 || static_cast<int64_t>(native_handle) != handle) {
    return nullptr;
  }
  const HWND hwnd = reinterpret_cast<HWND>(native_handle);
  if (!IsLocalWindow(hwnd) || GetAncestor(hwnd, GA_ROOT) != hwnd) {
    return nullptr;
  }
  return hwnd;
}

bool ShowAndActivate(HWND hwnd, bool activate) {
  if (!IsLocalWindow(hwnd)) {
    return false;
  }
  // ShowWindow returns the previous visibility and may re-enter window code.
  ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
  if (activate && IsLocalWindow(hwnd)) {
    // Foreground activation is best effort under Windows focus-stealing rules.
    SetForegroundWindow(hwnd);
  }
  return IsLocalWindow(hwnd) && IsWindowVisible(hwnd) != FALSE;
}

class XboardDesktopPlugin final : public flutter::Plugin {
 public:
  explicit XboardDesktopPlugin(Registrar* registrar)
      : channel_(registrar->messenger(), "xboard/desktop",
                 &flutter::StandardMethodCodec::GetInstance()) {
    channel_.SetMethodCallHandler(
        [registrar](const flutter::MethodCall<Value>& call,
                    std::unique_ptr<flutter::MethodResult<Value>> result) {
          if (call.method_name() == "showStartupWindow") {
            const auto* args = call.arguments();
            const auto* activate = args ? std::get_if<bool>(args) : nullptr;
            if (!activate) {
              result->Error("invalid_arguments", "Expected a boolean activate.");
              return;
            }
            const bool visible = ShowAndActivate(MainWindow(registrar), *activate);
            result->Success(Value(visible));
          } else if (call.method_name() == "focusBorrowedWindow") {
            const HWND main_window = MainWindow(registrar);
            const HWND hwnd = BorrowedWindow(call.arguments());
            if (!main_window || hwnd == main_window ||
                !ShowAndActivate(hwnd, true)) {
              result->Error("window_unavailable",
                            "Borrowed window is no longer available.");
              return;
            }
            result->Success(Value(true));
          } else {
            result->NotImplemented();
          }
        });
  }

  ~XboardDesktopPlugin() override { channel_.SetMethodCallHandler(nullptr); }

 private:
  flutter::MethodChannel<Value> channel_;
};

}  // namespace

void XboardDesktopPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  auto* windows_registrar =
      flutter::PluginRegistrarManager::GetInstance()->GetRegistrar<Registrar>(
          registrar);
  windows_registrar->AddPlugin(
      std::make_unique<XboardDesktopPlugin>(windows_registrar));
}
