if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND
   CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  include("${CMAKE_CURRENT_LIST_DIR}/../tool/cmake/xboard_sentry_targets.cmake")
  xb_sentry_collect_targets("${CMAKE_SOURCE_DIR}" xb_sentry_compile xb_sentry_binaries)
  foreach(xb_target IN LISTS xb_sentry_compile)
    target_compile_options("${xb_target}" PRIVATE "$<${xb_sentry_config}:-g>")
  endforeach()

  set(xb_sentry_manifest "")
  foreach(xb_target IN LISTS xb_sentry_binaries)
    target_link_options("${xb_target}" PRIVATE "$<${xb_sentry_config}:-Wl,--build-id=sha1>")
    string(APPEND xb_sentry_manifest "${xb_target}\t$<TARGET_FILE:${xb_target}>\n")
  endforeach()
  file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/sentry-native-$<CONFIG>.tsv"
    CONTENT "${xb_sentry_manifest}")
endif()
