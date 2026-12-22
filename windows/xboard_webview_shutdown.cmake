# flutter_inappwebview_windows 0.6.0 owns process-wide WinRT resources in
# static smart pointers. CRT destroys them under DLL_PROCESS_DETACH, when
# CoreMessaging/COM may already be unavailable (upstream issue #2733).
# Keep only those four shared owners alive until OS process reclamation.
# Separately invalidate per-view JS replies before WebView2 teardown.
# Never patch the shared Pub cache or Flutter's generated plugin registration.
function(xboard_guard_webview_replies)
  # WebView2 events, Flutter replies and disposal run on the platform thread.
  # A weak token is per instance (even if a new view reuses the same address).
  # It never retains the view, its channel, or any COM resources.
  string(REPLACE "    std::map<UINT64, std::shared_ptr<NavigationAction>> navigationActions_"
    "    std::shared_ptr<int> xbViewLifetime_ = std::make_shared<int>(0);\n    std::map<UINT64, std::shared_ptr<NavigationAction>> navigationActions_"
    patched_view_header "${view_header_text}")
  string(REPLACE "InAppWebView::~InAppWebView()\n  {"
    "InAppWebView::~InAppWebView()\n  {\n    xbViewLifetime_.reset();"
    cpp "${view_cpp_text}")

  # Guard both JS entry points before any member access, including during Stop().
  foreach(event IN ITEMS NavigationCompleted WebMessageReceived)
    if(event STREQUAL "NavigationCompleted")
      set(indent "        ")
    else()
      set(indent "      ")
    endif()
    set(signature "(ICoreWebView2* sender, ICoreWebView2${event}EventArgs* args)\n${indent}{")
    string(REPLACE "[this]${signature}"
      "[this, xbEvent = std::weak_ptr<int>(xbViewLifetime_)]${signature}\n${indent}  if (xbEvent.expired()) return S_OK;"
      cpp "${cpp}")
  endforeach()

  # Flutter can complete the handler after navigation has replaced the reader.
  foreach(signature IN ITEMS
      "const std::optional<const flutter::EncodableValue*> response"
      "const std::string& error_code, const std::string& error_message, const flutter::EncodableValue* error_details")
    string(REPLACE "[this, callHandlerID](${signature})\n                {"
      "[this, callHandlerID, xbReply = std::weak_ptr<int>(xbViewLifetime_)](${signature})\n                {\n                  if (xbReply.expired()) return;"
      cpp "${cpp}")
  endforeach()

  # Limit the nested guards to evaluateJavascript: callAsyncJavaScript uses
  # similar signatures but has a different result contract.
  string(FIND "${cpp}" "void InAppWebView::evaluateJavascript(" begin)
  string(FIND "${cpp}" "void InAppWebView::callAsyncJavaScript(" end)
  math(EXPR length "${end} - ${begin}")
  string(SUBSTRING "${cpp}" ${begin} ${length} evaluate)
  string(REPLACE "[=](const int& contextId)\n      {"
    "[=, xbWorld = std::weak_ptr<int>(xbViewLifetime_)](const int& contextId)\n      {\n        if (xbWorld.expired()) { if (completionHandler) completionHandler(\"null\"); return; }"
    guarded "${evaluate}")
  string(REPLACE "[this, completionHandler](HRESULT errorCode, LPCWSTR returnObjectAsJson)\n          {"
    "[this, completionHandler, xbResult = std::weak_ptr<int>(xbViewLifetime_)](HRESULT errorCode, LPCWSTR returnObjectAsJson)\n          {\n            if (xbResult.expired()) { if (completionHandler) completionHandler(\"null\"); return S_OK; }"
    guarded "${guarded}")
  string(REPLACE "${evaluate}" "${guarded}" cpp "${cpp}")
  string(REGEX MATCHALL "xb(Event|Reply|World|Result)\\.expired\\(\\)" guards "${cpp}")
  list(LENGTH guards count)
  if(NOT count EQUAL 6 OR NOT cpp MATCHES "xbViewLifetime_\\.reset" OR
      NOT patched_view_header MATCHES "xbViewLifetime_ =")
    message(FATAL_ERROR "WebView shutdown patch: incomplete JS lifetime guards")
  endif()
  set(patched_view_header "${patched_view_header}" PARENT_SCOPE)
  set(patched_view_cpp "${cpp}" PARENT_SCOPE)
endfunction()

function(xboard_fix_webview_shutdown target)
  if(NOT TARGET "${target}")
    return()
  endif()
  get_target_property(already_applied "${target}" XB_WEBVIEW_SHUTDOWN_FIXED)
  if(already_applied)
    return()
  endif()
  get_target_property(source_dir "${target}" SOURCE_DIR)
  # CMake 4 preserves 8.3 SOURCE_DIR paths but ABSOLUTE expands file paths.
  # Compare one canonical spelling; keep the outside-source rejection below.
  get_filename_component(source_dir "${source_dir}" REALPATH)
  set(header "in_app_webview/in_app_webview_manager.h")
  set(implementation "in_app_webview/in_app_webview_manager.cpp")
  set(view_header "in_app_webview/in_app_webview.h")
  set(view_cpp "in_app_webview/in_app_webview.cpp")
  # Normalize checkout line endings, but reject all other upstream drift.
  # A dependency upgrade requires reviewing the ownership patch explicitly.
  foreach(relative IN ITEMS "${header}" "${implementation}" "${view_header}" "${view_cpp}")
    set(path "${source_dir}/${relative}")
    if(NOT EXISTS "${path}")
      message(FATAL_ERROR "WebView shutdown patch: missing pinned source ${relative}")
    endif()
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${path}")
    file(READ "${path}" text)
    string(REPLACE "\r\n" "\n" text "${text}")
    string(SHA256 digest "${text}")
    if(relative STREQUAL header)
      set(expected "931899455a69b5c1f8e3fa380f9bcc3603ea972b7e8c864fccf403cf5a171e0f")
      set(patched_header "${text}")
    elseif(relative STREQUAL view_header)
      set(expected "60b0ee3c668892d11c669c03f80cf04f6a4fdc4c4efed4915de61f427dd5dd78")
      set(view_header_text "${text}")
    elseif(relative STREQUAL view_cpp)
      set(expected "5bceb27c5d9062f7db77f49e3739430f6f36f8223fe74fc23f25cacd30680e59")
      set(view_cpp_text "${text}")
    else()
      set(expected "bf4f6f8041841af9923d20b08c3782159a3c7f5cc9e8fdb6ac8dbea57ac5b02d")
    endif()
    if(NOT digest STREQUAL expected)
      message(FATAL_ERROR "WebView shutdown patch: pinned 0.6.0 source drift in ${relative}; review before upgrading")
    endif()
  endforeach()
  xboard_guard_webview_replies()

  # References have no static destructor. The heap smart pointers still manage
  # assignment/reset normally while running; their final owners are deliberately
  # process-lifetime. Do not replace this with AddRef on just the compositor:
  # GraphicsContext, the dispatcher controller and RoHelper also perform COM work.
  string(REPLACE
    "inline static std::shared_ptr<rx::RoHelper> rohelper_ = nullptr;"
    "inline static std::shared_ptr<rx::RoHelper>& rohelper_ = *new std::shared_ptr<rx::RoHelper>();"
    patched_header "${patched_header}")
  string(REPLACE
    "inline static winrt::com_ptr<ABI::Windows::System::IDispatcherQueueController>\n      dispatcher_queue_controller_ = nullptr;"
    "inline static winrt::com_ptr<ABI::Windows::System::IDispatcherQueueController>&\n      dispatcher_queue_controller_ = *new winrt::com_ptr<ABI::Windows::System::IDispatcherQueueController>();"
    patched_header "${patched_header}")
  string(REPLACE
    "inline static std::unique_ptr<GraphicsContext> graphics_context_ = nullptr;"
    "inline static std::unique_ptr<GraphicsContext>& graphics_context_ = *new std::unique_ptr<GraphicsContext>();"
    patched_header "${patched_header}")
  string(REPLACE
    "inline static winrt::com_ptr<ABI::Windows::UI::Composition::ICompositor> compositor_ = nullptr;"
    "inline static winrt::com_ptr<ABI::Windows::UI::Composition::ICompositor>& compositor_ = *new winrt::com_ptr<ABI::Windows::UI::Composition::ICompositor>();"
    patched_header "${patched_header}")
  string(PREPEND patched_header
    "// XFlclash: four process-lifetime owners; no COM teardown in DLL static destructors.\n")

  set(overlay "${CMAKE_CURRENT_BINARY_DIR}/xboard_webview_shutdown")
  # All translation units must see the same patched class (quoted includes use
  # their source directory). Copy the source/header tree, not just manager.cpp.
  file(GLOB_RECURSE inputs CONFIGURE_DEPENDS RELATIVE "${source_dir}"
    "${source_dir}/*.h" "${source_dir}/*.hpp" "${source_dir}/*.cpp" "${source_dir}/*.cc")
  foreach(relative IN LISTS inputs)
    if(NOT relative STREQUAL header AND NOT relative STREQUAL view_header AND NOT relative STREQUAL view_cpp)
      configure_file("${source_dir}/${relative}" "${overlay}/${relative}" COPYONLY)
    endif()
  endforeach()
  # configure_file preserves timestamps on identical output: no rebuild loop.
  foreach(part IN ITEMS header view_header view_cpp)
    set(input "${CMAKE_CURRENT_BINARY_DIR}/xboard_webview_${part}.in")
    file(WRITE "${input}" "${patched_${part}}")
    configure_file("${input}" "${overlay}/${${part}}" COPYONLY)
  endforeach()

  get_target_property(sources "${target}" SOURCES)
  set(patched_sources)
  foreach(source IN LISTS sources)
    if(source MATCHES "\\$<")
      message(FATAL_ERROR "WebView shutdown patch: unsupported generated source")
    endif()
    get_filename_component(absolute "${source}" REALPATH BASE_DIR "${source_dir}")
    file(RELATIVE_PATH relative "${source_dir}" "${absolute}")
    if(relative MATCHES "^\\.\\./" OR IS_ABSOLUTE "${relative}" OR
       NOT EXISTS "${overlay}/${relative}")
      message(FATAL_ERROR "WebView shutdown patch: source outside copied tree: ${source}")
    endif()
    list(APPEND patched_sources "${overlay}/${relative}")
  endforeach()
  set_property(TARGET "${target}" PROPERTY SOURCES "${patched_sources}")
  # The pinned plugin exports only its public C API include directory; the
  # original copy remains ABI-identical. Private quoted includes use the overlay.
  set_property(TARGET "${target}" PROPERTY XB_WEBVIEW_SHUTDOWN_FIXED TRUE)
  message(STATUS "Xboard: WebView 0.6.0 process-exit ownership fix applied")
endfunction()

xboard_fix_webview_shutdown(flutter_inappwebview_windows_plugin)
