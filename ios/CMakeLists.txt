# Prince of Persia: Warrior Within -- iOS (arm64) app bundle.
#
#   cmake -B build-ios -G Xcode \
#         -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
#         -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
#         -DRC_REPO=<repo> -DWGPU=<wgpu-native for aarch64-apple-ios> -DFFMPEG=<ffmpeg for aarch64-apple-ios>
#   cmake --build build-ios --config Release
#
# Sources: the generated C (out_all/, out_upx/), runtime/, host/ with ios/window_ios.m in place of
# host/window.c, and the Objective-C app shell in ios/.
cmake_minimum_required(VERSION 3.22)
project(POPWW C OBJC)

set(RC_REPO "" CACHE PATH "repository root")
set(WGPU "$ENV{RC_WGPU}" CACHE PATH "wgpu-native for aarch64-apple-ios")
set(FFMPEG "$ENV{RC_FFMPEG}" CACHE PATH "FFmpeg (bink only) for aarch64-apple-ios")
set(RC_OPT "-O2" CACHE STRING "optimisation flags for the game code")
option(RC_LTO "link-time optimisation (slow to link)" OFF)

file(TO_CMAKE_PATH "${RC_REPO}" RC_REPO)
get_filename_component(RC_REPO "${RC_REPO}" REALPATH)
set(GEN "${RC_REPO}/out_all")
set(UPX_SRC "${RC_REPO}/out_upx/upx_stub.c")

if(NOT EXISTS "${GEN}/recomp_stubs.c")
  message(FATAL_ERROR "no generated code in ${GEN}: run tools/translate.ps1 first")
endif()
if(NOT EXISTS "${UPX_SRC}")
  message(WARNING "no ${UPX_SRC}: the app will refuse a packed (UPX) game exe")
endif()

file(GLOB GEN_SRC CONFIGURE_DEPENDS "${GEN}/*.c")
file(GLOB HOST_SRC CONFIGURE_DEPENDS "${RC_REPO}/host/*.c")
# the macOS window (SDL), browser glue and signal-based watchpoints have iOS replacements / no meaning
list(REMOVE_ITEM HOST_SRC
     "${RC_REPO}/host/window.c" "${RC_REPO}/host/web.c" "${RC_REPO}/host/watch.c")

set(IOS_SRC
    "${RC_REPO}/ios/app_ios.m"
    "${RC_REPO}/ios/window_ios.m"
    "${RC_REPO}/ios/touch_ios.m"
    "${RC_REPO}/ios/rc_profiles.m"
    "${RC_REPO}/ios/rc_menu.m")

add_executable(POPWW MACOSX_BUNDLE
    ${GEN_SRC} "${UPX_SRC}"
    "${RC_REPO}/runtime/runtime.c" "${RC_REPO}/runtime/interp.c"
    ${HOST_SRC}
    ${IOS_SRC})

# host/main.c's main() becomes rc_main(), called by the app delegate once UIKit exists
set_source_files_properties("${RC_REPO}/host/main.c" PROPERTIES COMPILE_DEFINITIONS "main=rc_main")

add_library(wgpu_native STATIC IMPORTED)
set_target_properties(wgpu_native PROPERTIES IMPORTED_LOCATION "${WGPU}/lib/libwgpu_native.a")

foreach(lib avformat avcodec avutil)
  add_library(ff_${lib} STATIC IMPORTED)
  set_target_properties(ff_${lib} PROPERTIES IMPORTED_LOCATION "${FFMPEG}/lib/lib${lib}.a")
endforeach()

target_include_directories(POPWW PRIVATE
    "${RC_REPO}/runtime" "${RC_REPO}/host" "${GEN}" "${WGPU}/include")
set_source_files_properties("${RC_REPO}/host/bink.c" PROPERTIES INCLUDE_DIRECTORIES "${FFMPEG}/include")

target_compile_definitions(POPWW PRIVATE
    "RC_PROFILE=\"${RC_REPO}/ios/profile_pop2.h\"" RC_IOS=1)
# the x87 rounding mode is mirrored into the host FPU at runtime (as in build.sh)
target_compile_options(POPWW PRIVATE -frounding-math -w)
separate_arguments(RC_OPT_LIST UNIX_COMMAND "${RC_OPT}")
set_source_files_properties(${GEN_SRC} "${UPX_SRC}" "${RC_REPO}/runtime/runtime.c" "${RC_REPO}/runtime/interp.c"
                            PROPERTIES COMPILE_OPTIONS "${RC_OPT_LIST}")
set_source_files_properties(${HOST_SRC} ${IOS_SRC} PROPERTIES COMPILE_OPTIONS "-O2")
set_source_files_properties(${IOS_SRC} PROPERTIES COMPILE_OPTIONS "-O2;-fobjc-arc")

set_target_properties(POPWW PROPERTIES
    MACOSX_BUNDLE_INFO_PLIST "${RC_REPO}/ios/Info.plist.in"
    MACOSX_BUNDLE_BUNDLE_NAME "Warrior Within"
    MACOSX_BUNDLE_GUI_IDENTIFIER "com.popww.ios"
    MACOSX_BUNDLE_BUNDLE_VERSION "1.0"
    MACOSX_BUNDLE_SHORT_VERSION_STRING "1.0"
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "com.popww.ios"
    XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET "14.0"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY ""
    XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED "NO")

if(RC_LTO)
  target_compile_options(POPWW PRIVATE -flto=thin)
  target_link_options(POPWW PRIVATE -flto=thin)
endif()

target_link_libraries(POPWW PRIVATE
    wgpu_native ff_avformat ff_avcodec ff_avutil
    "-framework Metal" "-framework QuartzCore" "-framework UIKit" "-framework Foundation"
    "-framework GameController" "-framework AudioToolbox" "-framework AVFoundation"
    "-framework CoreGraphics" "-framework CoreFoundation" z m)
