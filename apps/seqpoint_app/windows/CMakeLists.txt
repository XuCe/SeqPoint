# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(seqpoint_app LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "seqpoint_app")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

# Each sticky has its own engine. Skia avoids repeating Impeller's startup
# work for every note. desktop_multi_window 0.3.1 has no renderer option.
get_target_property(sticky_plugin_dir desktop_multi_window_plugin SOURCE_DIR)
get_target_property(sticky_sources desktop_multi_window_plugin SOURCES)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${sticky_plugin_dir}/flutter_window.cc")
file(READ "${sticky_plugin_dir}/flutter_window.cc" sticky_source)
string(REPLACE "project.set_dart_entrypoint_arguments("
  "project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);\n  project.set_dart_entrypoint_arguments("
  sticky_source "${sticky_source}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/sticky_flutter_window.cc" "${sticky_source}")
list(REMOVE_ITEM sticky_sources "flutter_window.cc")
list(APPEND sticky_sources "${CMAKE_CURRENT_BINARY_DIR}/sticky_flutter_window.cc")
set_property(TARGET desktop_multi_window_plugin PROPERTY SOURCES "${sticky_sources}")
target_include_directories(desktop_multi_window_plugin PRIVATE "${sticky_plugin_dir}")

# Forward keyboard/IME focus to FLUTTERVIEW on focus, activate (not deactivate),
# and show so Chinese IME attaches reliably in sticky sub-windows.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${sticky_plugin_dir}/win32_window.cpp")
file(READ "${sticky_plugin_dir}/win32_window.cpp" sticky_win32_orig)
set(sticky_win32_old "    case WM_ACTIVATE:\n      if (child_content_ != nullptr) {\n        SetFocus(child_content_);\n      }\n      return 0;")
set(sticky_win32_new "    case WM_SETFOCUS:\n      if (child_content_ != nullptr) {\n        SetFocus(child_content_);\n      }\n      return 0;\n\n    case WM_ACTIVATE:\n      if (LOWORD(wparam) != WA_INACTIVE && child_content_ != nullptr) {\n        SetFocus(child_content_);\n      }\n      return 0;\n\n    case WM_SHOWWINDOW:\n      if (wparam == TRUE && child_content_ != nullptr &&\n          ::GetForegroundWindow() == hwnd) {\n        SetFocus(child_content_);\n      }\n      break;")
string(REPLACE "${sticky_win32_old}" "${sticky_win32_new}" sticky_win32_source "${sticky_win32_orig}")
if(sticky_win32_source STREQUAL sticky_win32_orig)
  message(FATAL_ERROR "Failed to patch desktop_multi_window win32_window.cpp focus forwarding")
endif()
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/sticky_win32_window.cpp" "${sticky_win32_source}")
get_target_property(sticky_sources desktop_multi_window_plugin SOURCES)
list(REMOVE_ITEM sticky_sources "win32_window.cpp")
list(APPEND sticky_sources "${CMAKE_CURRENT_BINARY_DIR}/sticky_win32_window.cpp")
set_property(TARGET desktop_multi_window_plugin PROPERTY SOURCES "${sticky_sources}")

# Fix inverted IsWindows11OrGreater() check in window_manager 0.5.2 that leaves
# a 1px white line on top of hidden-titlebar sticky windows on Windows 11.
get_target_property(wm_plugin_dir window_manager_plugin SOURCE_DIR)
get_target_property(wm_sources window_manager_plugin SOURCES)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${wm_plugin_dir}/window_manager_plugin.cpp")
file(READ "${wm_plugin_dir}/window_manager_plugin.cpp" wm_orig)
string(REPLACE "return dwBuild < 22000;" "return dwBuild >= 22000;" wm_source "${wm_orig}")
if(wm_source STREQUAL wm_orig)
  message(FATAL_ERROR "Failed to patch window_manager IsWindows11OrGreater()")
endif()
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/patched_window_manager_plugin.cpp" "${wm_source}")
list(REMOVE_ITEM wm_sources "window_manager_plugin.cpp")
list(APPEND wm_sources "${CMAKE_CURRENT_BINARY_DIR}/patched_window_manager_plugin.cpp")
set_property(TARGET window_manager_plugin PROPERTY SOURCES "${wm_sources}")
target_include_directories(window_manager_plugin PRIVATE "${wm_plugin_dir}")

# native_adaptive_toolbox 0.1.0 lacks Flutter's Windows C registration ABI.
# Use the app's per-engine Win32 implementation of its selection-menu channel.
set_target_properties(native_adaptive_toolbox_plugin PROPERTIES SOURCES
  "${CMAKE_CURRENT_SOURCE_DIR}/compat/native_adaptive_toolbox.cpp")
target_include_directories(native_adaptive_toolbox_plugin PUBLIC
  "${CMAKE_CURRENT_SOURCE_DIR}/compat/include")
target_compile_features(native_adaptive_toolbox_plugin PRIVATE cxx_std_17)
target_link_libraries(native_adaptive_toolbox_plugin PRIVATE flutter_wrapper_plugin)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
