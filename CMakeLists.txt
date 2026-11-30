cmake_minimum_required(VERSION 3.19)

include(cmake/CaelestiaVersion.cmake)

if(NOT DEFINED GIT_REVISION)
    execute_process(COMMAND git rev-parse HEAD
        WORKING_DIRECTORY "${CMAKE_SOURCE_DIR}"
        OUTPUT_VARIABLE GIT_REVISION
        OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_QUIET
    )

    # Windows: fall back when the source tree is not a git checkout.
    if("${GIT_REVISION}" STREQUAL "")
        set(GIT_REVISION "unknown")
    endif()
endif()

string(REGEX REPLACE "^v" "" VERSION "${VERSION}")

project(caelestia-shell VERSION ${VERSION} LANGUAGES CXX)

include(GNUInstallDirs)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/lib")
option(CAELESTIA_WINDOWS_TESTS "Build deterministic Windows plugin regressions" OFF)
if(CAELESTIA_WINDOWS_TESTS)
    find_package(Qt6 REQUIRED COMPONENTS Test)
    enable_testing()
endif()

if(WIN32)
    set(CMAKE_WINDOWS_EXPORT_ALL_SYMBOLS ON)
endif()
set(ENABLE_MODULES "plugin" CACHE STRING "Modules to build/install")
option(CAELESTIA_PORTABLE_UI "Build the portable UI plugins" ON)
if(NOT CAELESTIA_PORTABLE_UI)
    message(FATAL_ERROR "This fork builds only CAELESTIA_PORTABLE_UI. Use upstream Caelestia for Linux platform services.")
endif()
if("shell" IN_LIST ENABLE_MODULES)
    message(FATAL_ERROR "This fork stages the Windows shell through windows/scripts/Stage-ShellPrototype.ps1. Use upstream Caelestia for the Linux shell.")
endif()
set(INSTALL_LIBDIR "${CMAKE_INSTALL_LIBDIR}/caelestia" CACHE STRING "Library install dir")
set(INSTALL_QMLDIR "${CMAKE_INSTALL_LIBDIR}/qt6/qml" CACHE STRING "QML install dir")

add_compile_definitions(
    QT_NO_CAST_FROM_ASCII
    QT_NO_CAST_TO_ASCII
    QT_NO_CAST_FROM_BYTEARRAY
)

if(MSVC)
    add_compile_options(/W4 /bigobj /utf-8)
else()
    add_compile_options(
        -Wall -Wextra -Wpedantic -Wshadow -Wconversion
        -Wold-style-cast -Wnull-dereference -Wdouble-promotion
        -Wformat=2 -Wfloat-equal -Woverloaded-virtual
        -Wsign-conversion -Wredundant-decls -Wswitch
        -Wunreachable-code
    )
endif()

if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    add_compile_options(-Wunused-lambda-capture -Wno-nonportable-include-path)
endif()

if("plugin" IN_LIST ENABLE_MODULES)
    add_subdirectory(plugin)
endif()
