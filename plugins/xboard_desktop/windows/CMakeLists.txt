cmake_minimum_required(VERSION 3.14)
project(xboard_desktop LANGUAGES CXX)

set(PLUGIN_NAME "xboard_desktop_plugin")
add_library(${PLUGIN_NAME} SHARED
  "include/xboard_desktop/xboard_desktop_plugin_c_api.h"
  "xboard_desktop_plugin_c_api.cpp"
)

apply_standard_settings(${PLUGIN_NAME})
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL NOMINMAX)
if(MSVC)
  target_compile_options(${PLUGIN_NAME} PRIVATE /utf-8)
endif()
target_include_directories(${PLUGIN_NAME} PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin user32)

set(xboard_desktop_bundled_libraries "" PARENT_SCOPE)
