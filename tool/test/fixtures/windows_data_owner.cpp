// Standalone Win32 probe. Run with a copy of this executable in another
// directory as argv[1]. No Flutter engine or production data is used.
#include "../../../plugins/xboard_desktop/windows/data_owner.h"

#include <cstdio>

namespace {

constexpr wchar_t kRunner[] = L"FLUTTER_RUNNER_WIN32_WINDOW";
xboard::DataOwner owner;
int received = 0;

LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam,
                            LPARAM lparam) {
  if (owner.Receives(hwnd, message, wparam)) {
    ++received;
    return 1;
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

#define CHECK(condition)                                   \
  do {                                                     \
    if (!(condition)) {                                    \
      std::fprintf(stderr, "Failed: %s\n", #condition);    \
      return 1;                                            \
    }                                                      \
  } while (false)

}  // namespace

int wmain(int argc, wchar_t** argv) {
  CHECK(argc == 2);
  const std::string first(64, 'a');
  const std::string other(64, 'b');
  if (std::wstring(argv[1]) == L"notify") {
    CHECK(xboard::DataOwner::Notify(other) == false);
    CHECK(xboard::DataOwner::Notify(first) == true);
    return 0;
  }
  WNDCLASSW type{};
  type.hInstance = GetModuleHandleW(nullptr);
  type.lpszClassName = kRunner;
  type.lpfnWndProc = WindowProc;
  CHECK(RegisterClassW(&type));
  auto create = [&](const wchar_t* name) {
    return CreateWindowExW(0, name, L"Same title", WS_OVERLAPPEDWINDOW, 0,
                           0, 80, 80, nullptr, nullptr, type.hInstance, nullptr);
  };
  HWND runner = create(kRunner);
  HWND second = create(kRunner);
  HWND borrowed = create(L"STATIC");
  CHECK(runner && second && borrowed);
  CHECK(!owner.Publish(borrowed, first));
  CHECK(!owner.Publish(runner, ""));
  CHECK(owner.Publish(runner, first));
  xboard::DataOwner extra;
  CHECK(!extra.Publish(second, first));
  CHECK(!extra.Publish(runner, other));
  CHECK(xboard::DataOwner::Notify(first) == false);  // never select self
  CHECK(!IsWindowVisible(runner));

  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION child{};
  std::wstring command = L"\"" + std::wstring(argv[1]) + L"\" notify";
  CHECK(CreateProcessW(argv[1], command.data(), nullptr, nullptr, FALSE, 0,
                       nullptr, nullptr, &startup, &child));
  CloseHandle(child.hThread);
  const auto deadline = GetTickCount64() + 5000;
  for (;;) {
    const DWORD result = MsgWaitForMultipleObjects(
        1, &child.hProcess, FALSE, 100, QS_ALLINPUT);
    if (result == WAIT_OBJECT_0) break;
    CHECK(result != WAIT_FAILED && GetTickCount64() < deadline);
    MSG message;
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
      DispatchMessageW(&message);
    }
  }
  DWORD status = 1;
  CHECK(GetExitCodeProcess(child.hProcess, &status));
  CloseHandle(child.hProcess);
  CHECK(status == 0 && received == 1);
  CHECK(!IsWindowVisible(runner) && !IsWindowVisible(borrowed));
  CHECK(DestroyWindow(runner));
  CHECK(DestroyWindow(second));
  CHECK(DestroyWindow(borrowed));
  return 0;
}
