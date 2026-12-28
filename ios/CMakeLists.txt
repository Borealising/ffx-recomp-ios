cmake_minimum_required(VERSION 3.24)
file(STRINGS "${CMAKE_CURRENT_LIST_DIR}/VERSION" FFX_IOS_VERSION LIMIT_COUNT 1)
project(FFXRecomp VERSION "${FFX_IOS_VERSION}" LANGUAGES CXX OBJCXX)
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_LIST_DIR}/VERSION")
if(NOT IOS)
    message(FATAL_ERROR "Generate the iOS project with build.py")
endif()

set(FFX_ENGINE "${CMAKE_CURRENT_LIST_DIR}/../framework/engines/ps2-native-recomp")
set(FFX_GAME "${CMAKE_CURRENT_LIST_DIR}/../games/SCES-50490")
set(FFX_BUNDLE_ID "dev.local.ffxrecomp" CACHE STRING "Your development bundle identifier")
set(FFX_LIBS "" CACHE PATH "Private engine and translation archives")
set(FFX_WGPU "" CACHE PATH "wgpu-native for this SDK")
set(FFX_DATA "" CACHE PATH "Private disc manifest and empty memory card")
set(FFX_TEAM "" CACHE STRING "Local Xcode signing team")
set(FFX_INTERNATIONAL ON CACHE BOOL "Use the Japanese International profile")
set(assets "${FFX_DATA}/disc.json" "${FFX_DATA}/Blank.ps2" "${FFX_DATA}/AppIcon.xcassets"
    "${FFX_GAME}/assets/saves/saves.txt" "../LICENSE" "../THIRD-PARTY-NOTICES.md")
if(FFX_INTERNATIONAL)
    list(APPEND assets "${FFX_GAME}/assets/international/fixes.txt"
         "${FFX_GAME}/assets/international/film.txt" "${FFX_GAME}/assets/international/rules.txt")
else()
    list(APPEND assets "${FFX_GAME}/assets/film/film.txt" "${FFX_GAME}/assets/widescreen/rules.txt")
endif()

set_source_files_properties(${assets} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(FFXRecomp MACOSX_BUNDLE App.mm Controls.mm Session.mm Disc.mm "${FFX_ENGINE}/host/stretch.cpp" ${assets})
target_include_directories(FFXRecomp PRIVATE "${FFX_ENGINE}/runtime/include" "${FFX_ENGINE}/host")
target_compile_options(FFXRecomp PRIVATE -fobjc-arc -ffp-contract=off -Wall -Wextra)
target_link_libraries(FFXRecomp PRIVATE
    "${FFX_LIBS}/libps2game.a" "${FFX_LIBS}/libps2effects.a" "${FFX_LIBS}/libps2runtime.a"
    "${FFX_WGPU}/lib/libwgpu_native.a"
    "-framework UIKit" "-framework Foundation" "-framework CoreFoundation" "-framework CoreGraphics"
    "-framework QuartzCore" "-framework Metal" "-framework IOSurface" "-framework AVFoundation"
    "-framework AudioToolbox" "-framework GameController" "-framework UniformTypeIdentifiers")
set_target_properties(FFXRecomp PROPERTIES
    OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED ON
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_LIST_DIR}/Info.plist.in"
    XCODE_GENERATE_SCHEME TRUE
    XCODE_SCHEME_LAUNCH_CONFIGURATION Release
    XCODE_ATTRIBUTE_CODE_SIGN_STYLE Automatic
    XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER "${FFX_BUNDLE_ID}"
    XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
    XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME AppIcon
    XCODE_ATTRIBUTE_SUPPORTS_MACCATALYST NO
    XCODE_ATTRIBUTE_ENABLE_USER_SCRIPT_SANDBOXING NO
    XCODE_ATTRIBUTE_DEAD_CODE_STRIPPING YES
    XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC YES
    XCODE_ATTRIBUTE_CLANG_CXX_LANGUAGE_STANDARD "c++20")
if(FFX_TEAM)
    set_target_properties(FFXRecomp PROPERTIES XCODE_ATTRIBUTE_DEVELOPMENT_TEAM "${FFX_TEAM}")
endif()
