#pragma once

#include <windows.h>

#include <atomic>
#include <optional>
#include <string>

namespace xboard {

// Only the Dart engine which acquired FlClash.lock calls Publish. Registration
// of a second plugin (e.g. a webview engine) must not redirect this endpoint.
class DataOwner final {
 public:
  DataOwner() = default;
  DataOwner(const DataOwner&) = delete;
  DataOwner& operator=(const DataOwner&) = delete;

  ~DataOwner() {
    if (window_) {
      if (Matches(window_, name_, GetCurrentProcessId())) {
        RemovePropW(window_, name_.c_str());
      }
      claimed_.clear();
    }
  }

  bool Publish(HWND window, const std::string& identity) {
    const auto name = Name(identity);
    if (name.empty() || !IsRunner(window) || claimed_.test_and_set()) {
      return false;
    }
    const UINT message = RegisterWindowMessageW(name.c_str());
    if (!message || GetPropW(window, name.c_str()) ||
        !SetPropW(window, name.c_str(), Marker(GetCurrentProcessId()))) {
      claimed_.clear();
      return false;
    }
    window_ = window;
    message_ = message;
    name_ = name;
    // Match the runner's elevated-relaunch support, for this one no-payload
    // request only. Standard-integrity routing works without the exemption.
    ChangeWindowMessageFilterEx(window, message, MSGFLT_ALLOW, nullptr);
    return true;
  }

  bool Receives(HWND window, UINT message, WPARAM target) const {
    return window_ && message == message_ && window == window_ &&
           target == GetCurrentProcessId() &&
           Matches(window, name_, GetCurrentProcessId());
  }

  // Only an absent endpoint is retryable. Never show, focus or broadcast
  // directly to a foreign HWND, including after destruction/handle reuse.
  static std::optional<bool> Notify(const std::string& identity) {
    Search search{Name(identity)};
    if (search.name.empty() ||
        !ProcessIdToSessionId(GetCurrentProcessId(), &search.session) ||
        !EnumWindows(Find, reinterpret_cast<LPARAM>(&search))) {
      return std::nullopt;
    }
    if (!search.window) return false;
    const UINT message = RegisterWindowMessageW(search.name.c_str());
    if (!message || !Matches(search.window, search.name, search.pid)) {
      return std::nullopt;
    }
    AllowSetForegroundWindow(search.pid);
    DWORD_PTR reply = 0;
    if (!SendMessageTimeoutW(search.window, message, search.pid, 0,
                             SMTO_ABORTIFHUNG | SMTO_BLOCK | SMTO_ERRORONEXIT,
                             250, &reply) ||
        reply != 1) {
      return std::nullopt;
    }
    return true;
  }

 private:
  static std::wstring Name(const std::string& identity) {
    if (identity.size() != 64 ||
        identity.find_first_not_of("0123456789abcdef") != std::string::npos) {
      return {};
    }
    return L"xboard.desktop.data.activate." +
           std::wstring(identity.begin(), identity.end());
  }

  static bool IsRunner(HWND window) {
    wchar_t type[64] = {};
    return window && GetAncestor(window, GA_ROOT) == window &&
           GetClassNameW(window, type, 64) &&
           lstrcmpW(type, L"FLUTTER_RUNNER_WIN32_WINDOW") == 0;
  }

  static HANDLE Marker(DWORD pid) {
    return reinterpret_cast<HANDLE>(static_cast<ULONG_PTR>(pid));
  }

  static bool Matches(HWND window, const std::wstring& name, DWORD pid) {
    DWORD actual = 0;
    return GetWindowThreadProcessId(window, &actual) && actual == pid &&
           IsRunner(window) && GetPropW(window, name.c_str()) == Marker(pid);
  }

  struct Search {
    std::wstring name;
    DWORD session = 0;
    HWND window = nullptr;
    DWORD pid = 0;
  };

  static BOOL CALLBACK Find(HWND window, LPARAM parameter) {
    auto& search = *reinterpret_cast<Search*>(parameter);
    DWORD pid = 0;
    DWORD session = 0;
    if (GetWindowThreadProcessId(window, &pid) && pid != GetCurrentProcessId() &&
        GetPropW(window, search.name.c_str()) == Marker(pid) &&
        ProcessIdToSessionId(pid, &session) && session == search.session &&
        IsRunner(window)) {
      if (search.window) return FALSE;  // Ambiguous: notify neither.
      search.window = window;
      search.pid = pid;
    }
    return TRUE;
  }

  inline static std::atomic_flag claimed_ = ATOMIC_FLAG_INIT;
  HWND window_ = nullptr;
  UINT message_ = 0;
  std::wstring name_;
};

}  // namespace xboard
