// Test-only engine boundary. The production plugin registers its actual handler
// on Flutter's MethodChannel; loop messages back without starting a Dart VM.
#pragma once

#include <flutter/binary_messenger.h>
#include <flutter_plugin_registrar.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <optional>
#include <utility>

namespace flutter {
class Plugin {
 public:
  virtual ~Plugin() = default;
};

class PluginRegistrarWindows final : public BinaryMessenger {
 public:
  explicit PluginRegistrarWindows(HWND view) : view_(view) {}
  PluginRegistrarWindows* GetViewById(int64_t id) { return id == 0 ? this : nullptr; }
  HWND GetNativeWindow() const { return view_; }
  BinaryMessenger* messenger() { return this; }
  void AddPlugin(std::unique_ptr<Plugin> plugin) { plugin_ = std::move(plugin); }
  using WindowProc = std::function<std::optional<LRESULT>(HWND, UINT, WPARAM, LPARAM)>;
  int RegisterTopLevelWindowProcDelegate(WindowProc handler) {
    window_proc_ = std::move(handler);
    return 1;
  }
  void UnregisterTopLevelWindowProcDelegate(int id) {
    if (id == 1) window_proc_ = nullptr;
  }
  bool DispatchActivation(HWND window) {
    const UINT message = RegisterWindowMessageW(L"xboard.desktop.startup.activate");
    return message && window_proc_ && window_proc_(window, message, 0, 0).has_value();
  }
  int activations() const { return activations_; }

  void SetMessageHandler(const std::string& channel, BinaryMessageHandler handler) override {
    if (channel == "xboard/desktop") handler_ = std::move(handler);
    if (channel == "xboard/desktop/startup") startup_ = std::move(handler);
  }

  void Send(const std::string& channel, const uint8_t* message, size_t size,
            BinaryReply reply) const override {
    if (channel == "xboard/desktop" && handler_) {
      handler_(message, size, std::move(reply));
    } else if (channel == "xboard/desktop/startup" && startup_) {
      // Requests carry a reply callback. The plugin sends fire-and-forget
      // activations back to Dart, never loop those into the plugin.
      if (reply) {
        startup_(message, size, std::move(reply));
      } else {
        ++activations_;
      }
    }
  }

 private:
  HWND view_;
  BinaryMessageHandler handler_;
  BinaryMessageHandler startup_;
  WindowProc window_proc_;
  mutable int activations_ = 0;
  std::unique_ptr<Plugin> plugin_;
};

class PluginRegistrarManager {
 public:
  static PluginRegistrarManager* GetInstance() {
    static PluginRegistrarManager manager;
    return &manager;
  }

  template <class T>
  T* GetRegistrar(FlutterDesktopPluginRegistrarRef registrar) {
    return reinterpret_cast<T*>(registrar);
  }
};
}  // namespace flutter
