// Test-only engine boundary. The production plugin registers its actual handler
// on Flutter's MethodChannel; loop messages back without starting a Dart VM.
#pragma once

#include <flutter/binary_messenger.h>
#include <flutter_plugin_registrar.h>
#include <windows.h>

#include <memory>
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

  void SetMessageHandler(const std::string& channel, BinaryMessageHandler handler) override {
    if (channel == "xboard/desktop") handler_ = std::move(handler);
  }

  void Send(const std::string& channel, const uint8_t* message, size_t size,
            BinaryReply reply) const override {
    if (channel == "xboard/desktop" && handler_) {
      handler_(message, size, std::move(reply));
    }
  }

 private:
  HWND view_;
  BinaryMessageHandler handler_;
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
