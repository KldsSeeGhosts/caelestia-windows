find_package(Qt6 REQUIRED COMPONENTS ShaderTools Core Qml Gui Quick QuickControls2 Concurrent Network)

# Preserve the upstream GLSL-only bundle on Linux; Windows Qt Quick needs HLSL.
set(CAELESTIA_SHADER_OPTIONS BATCHABLE NOMSL)
if(NOT WIN32)
    list(APPEND CAELESTIA_SHADER_OPTIONS OPTIMIZED NOHLSL)
endif()

set(QT_QML_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/qml")
qt_standard_project_setup(REQUIRES 6.9)

include(cmake/pch.cmake)
include(cmake/qml-module.cmake)

# Header only helpers
add_library(caelestia-util INTERFACE)
target_include_directories(caelestia-util INTERFACE "${CMAKE_CURRENT_SOURCE_DIR}/include")

add_subdirectory(src/Caelestia)
