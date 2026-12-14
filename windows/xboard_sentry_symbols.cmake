# Release/Profile retain optimization while producing private, matching PDBs.
# Imported binaries (Flutter/WebView2) are supplied by their own symbol servers.
if(MSVC AND CMAKE_CXX_COMPILER_ID STREQUAL "MSVC")
  include("${CMAKE_CURRENT_LIST_DIR}/../tool/cmake/xboard_sentry_targets.cmake")
  xb_sentry_collect_targets("${CMAKE_SOURCE_DIR}" xb_sentry_compile xb_sentry_binaries)
  foreach(xb_target IN LISTS xb_sentry_compile)
    target_compile_options("${xb_target}" PRIVATE "$<${xb_sentry_config}:/Zi>")
    # Separate compiler PDBs prevent parallel targets sharing vc*.pdb.
    set_target_properties("${xb_target}" PROPERTIES
      COMPILE_PDB_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/sentry-symbols/obj/${xb_target}/$<CONFIG>")
  endforeach()

  set(xb_sentry_manifest "")
  foreach(xb_target IN LISTS xb_sentry_binaries)
    target_link_options("${xb_target}" PRIVATE
      "$<${xb_sentry_config}:/DEBUG:FULL>"
      "$<${xb_sentry_config}:/OPT:REF>"
      "$<${xb_sentry_config}:/OPT:ICF>")
    set_target_properties("${xb_target}" PROPERTIES
      PDB_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/sentry-symbols/$<CONFIG>"
      PDB_NAME "${xb_target}")
    string(APPEND xb_sentry_manifest
      "${xb_target}\t$<TARGET_FILE:${xb_target}>\t$<TARGET_PDB_FILE:${xb_target}>\n")
  endforeach()
  # Native Assets Rust outputs are verified and appended by the postbuild preparer.
  file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/sentry-symbols/$<CONFIG>/targets.tsv"
    CONTENT "${xb_sentry_manifest}")
endif()
