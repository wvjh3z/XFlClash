#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <xboard_desktop/xboard_desktop_plugin_c_api.h>

#include <cstdio>
#include <cstdlib>

using Value = flutter::EncodableValue;

#define CHECK(condition)                                      \
  do {                                                        \
    if (!(condition)) {                                       \
      std::fprintf(stderr, "Failed: %s\n", #condition);       \
      return EXIT_FAILURE;                                    \
    }                                                         \
  } while (false)

int main() {
  auto create = [](HWND parent) {
    return CreateWindowExW(0, L"STATIC", L"Crisp focus probe",
                           parent ? WS_CHILD : WS_OVERLAPPEDWINDOW, 0, 0, 80,
                           80, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
  };
  HWND main_window = create(nullptr);
  CHECK(main_window);
  HWND view = create(main_window);
  HWND chat = create(nullptr);
  CHECK(view && chat);

  flutter::PluginRegistrarWindows registrar(view);
  XboardDesktopPluginCApiRegisterWithRegistrar(
      reinterpret_cast<FlutterDesktopPluginRegistrarRef>(&registrar));
  flutter::MethodChannel<Value> channel(
      &registrar, "xboard/desktop", &flutter::StandardMethodCodec::GetInstance());
  flutter::MethodChannel<Value> startup(
      &registrar, "xboard/desktop/startup", &flutter::StandardMethodCodec::GetInstance());
  auto signal = [&](const char* method) {
    bool ok = false;
    startup.InvokeMethod(method, nullptr,
        std::make_unique<flutter::MethodResultFunctions<Value>>(
            [&](const Value*) { ok = true; }, nullptr, nullptr));
    return ok;
  };
  CHECK(registrar.DispatchActivation(main_window));
  CHECK(registrar.activations() == 0);
  CHECK(signal("listen"));
  CHECK(registrar.activations() == 1);
  CHECK(registrar.DispatchActivation(main_window));
  CHECK(registrar.activations() == 2);
  CHECK(signal("cancel"));
  CHECK(!registrar.DispatchActivation(main_window));
  CHECK(registrar.activations() == 2);
  // The main-window guard lives in the plugin callback, not BorrowedWindow.
  // Missing replies, NotImplemented and unexpected errors must fail negatives.
  auto focus = [&](int64_t handle, bool expected) {
    bool matched = false;
    auto result = std::make_unique<flutter::MethodResultFunctions<Value>>(
        [&](const Value* value) {
          matched = expected && value && std::get_if<bool>(value) && std::get<bool>(*value);
        },
        [&](const std::string& code, const std::string&, const Value*) {
          matched = !expected && code == "window_unavailable";
        },
        nullptr);
    channel.InvokeMethod("focusBorrowedWindow", std::make_unique<Value>(handle),
                         std::move(result));
    return matched;
  };
  CHECK(focus(0, false));
  CHECK(focus(1, false));
  CHECK(focus(reinterpret_cast<intptr_t>(GetDesktopWindow()), false));
  CHECK(focus(reinterpret_cast<intptr_t>(view), false));
  CHECK(focus(reinterpret_cast<intptr_t>(main_window), false));
  CHECK(!IsWindowVisible(main_window));
  const auto handle = reinterpret_cast<intptr_t>(chat);
  CHECK(!IsWindowVisible(chat));
  CHECK(focus(handle, true));
  CHECK(IsWindowVisible(chat));
  CHECK(DestroyWindow(chat));
  CHECK(focus(handle, false));
  CHECK(DestroyWindow(main_window));
  std::puts("crisp focus controls passed");
}
