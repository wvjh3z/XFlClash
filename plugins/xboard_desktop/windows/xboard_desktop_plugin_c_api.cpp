#include <xboard_desktop/xboard_desktop_plugin_c_api.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <variant>

#include "data_owner.h"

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
  ShowWindow(hwnd, activate ? (IsIconic(hwnd) ? SW_RESTORE : SW_SHOW)
                            : SW_SHOWNA);
  if (activate && IsLocalWindow(hwnd)) {
    // Foreground activation is best effort under Windows focus-stealing rules.
    SetForegroundWindow(hwnd);
  }
  return IsLocalWindow(hwnd) && IsWindowVisible(hwnd) != FALSE;
}

class XboardDesktopPlugin final : public flutter::Plugin {
 public:
  explicit XboardDesktopPlugin(Registrar* registrar)
      : registrar_(registrar),
        channel_(registrar->messenger(), "xboard/desktop",
                 &flutter::StandardMethodCodec::GetInstance()),
        startup_(registrar->messenger(), "xboard/desktop/startup",
                 &flutter::StandardMethodCodec::GetInstance()) {
    const UINT activation =
        RegisterWindowMessageW(L"xboard.desktop.startup.activate");
    if (activation != 0) {
      delegate_ = registrar->RegisterTopLevelWindowProcDelegate(
          [this, activation](HWND hwnd, UINT message, WPARAM target,
                             LPARAM) -> std::optional<LRESULT> {
            if (owner_.Receives(hwnd, message, target) &&
                hwnd == MainWindow(registrar_)) {
              startup_.InvokeMethod("activateWindowsOwner", nullptr);
              return 1;
            }
            if (message != activation || !IsLocalWindow(hwnd) || stopped_) {
              return std::nullopt;
            }
            // Rust only sends this on the runner thread without a signal sink.
            // Registration can precede both SetChildContent and Dart's listen.
            if (listening_) {
              startup_.InvokeMethod("activate", nullptr);
            } else {
              pending_ = true;
            }
            return 1;
          });
    }
    startup_.SetMethodCallHandler(
        [this](const flutter::MethodCall<Value>& call,
               std::unique_ptr<flutter::MethodResult<Value>> result) {
          if (call.method_name() == "registerWindowsDataOwner" ||
              call.method_name() == "activateWindowsDataOwner") {
            const auto* args = call.arguments();
            const auto* identity = args ? std::get_if<std::string>(args) : nullptr;
            if (!identity) {
              result->Error("invalid_arguments", "Expected a data identity.");
              return;
            }
            if (call.method_name() == "registerWindowsDataOwner") {
              result->Success(Value(delegate_ && owner_.Publish(
                  MainWindow(registrar_), *identity)));
              return;
            }
            const auto sent = xboard::DataOwner::Notify(*identity);
            if (sent.has_value()) {
              result->Success(Value(*sent));
            } else {
              result->Success();
            }
            return;
          } else if (call.method_name() == "listen") {
            stopped_ = false;
            listening_ = true;
            if (pending_) {
              pending_ = false;
              startup_.InvokeMethod("activate", nullptr);
            }
            // Window binding and Rust stream registration are independent.
            result->Success(Value(true));
            return;
          } else if (call.method_name() == "cancel") {
            // Rust binding/first activation can retire the fallback even
            // before the data lock completes. Keep the owner route independent.
            stopped_ = true;
            listening_ = pending_ = false;
          } else {
            result->NotImplemented();
            return;
          }
          result->Success();
        });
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

  ~XboardDesktopPlugin() override {
    if (delegate_) {
      registrar_->UnregisterTopLevelWindowProcDelegate(*delegate_);
    }
    startup_.SetMethodCallHandler(nullptr);
    channel_.SetMethodCallHandler(nullptr);
  }

 private:
  Registrar* registrar_;
  flutter::MethodChannel<Value> channel_;
  flutter::MethodChannel<Value> startup_;
  xboard::DataOwner owner_;
  std::optional<int> delegate_;
  bool stopped_ = false;
  bool listening_ = false;
  bool pending_ = false;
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
