qml_module(caelestia-core
    URI Caelestia
    INCLUDE_PREFIX core
    SOURCES
        cutils.cpp capturepreviews.cpp dragfile.cpp imagedrag.cpp requests.cpp toaster.cpp circularbuffer.cpp
    LIBRARIES
        Qt::Gui Qt::Quick Qt::Concurrent Qt::Network
)
target_link_libraries(caelestia-core PUBLIC caelestia-util)

# Bake the shell version in so CUtils can expose it without spawning a process
target_compile_definitions(caelestia-core PRIVATE CAELESTIA_VERSION="${VERSION}")

if(CAELESTIA_WINDOWS_TESTS)
    find_package(Qt6 REQUIRED COMPONENTS ZlibPrivate)
    add_executable(requests-tests test/requests_test.cpp requests.cpp requests.hpp)
    target_include_directories(requests-tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(requests-tests PRIVATE Qt::Core Qt::Qml Qt::Network Qt::Test Qt6::ZlibPrivate)
    add_test(NAME requests COMMAND requests-tests)
    set_tests_properties(requests PROPERTIES TIMEOUT 60 ENVIRONMENT "QT_QPA_PLATFORM=offscreen")

    add_executable(capturepreviews-tests test/capturepreviews_test.cpp capturepreviews.cpp capturepreviews.hpp)
    target_include_directories(capturepreviews-tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(capturepreviews-tests PRIVATE Qt::Core Qt::Gui Qt::Test)
    add_test(NAME capturepreviews COMMAND capturepreviews-tests)
    set_tests_properties(capturepreviews PROPERTIES TIMEOUT 60 ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
endif()

# Node macros expand to Q_OBJECT, automoc can't see it otherwise
list(APPEND CMAKE_AUTOMOC_MACRO_NAMES
    SETTINGS_NODE SETTINGS_NODE_NO_CTOR SETTINGS_LIST_TYPE SETTINGS_SINGLETON_DECL
    CONFIG_NODE CONFIG_NODE_NO_CTOR CONFIG_LIST_TYPE
    STATE_NODE_NO_CTOR
)

add_subdirectory(Settings)
add_subdirectory(Components)
add_subdirectory(Config)
add_subdirectory(State)
add_subdirectory(Models) # Windows: the original recordings list needs FileSystemModel.
if(WIN32)
    add_subdirectory(Windows)
endif()
add_subdirectory(Blobs)
# The image analyser is portable Qt code (Quick/Concurrent only, no Linux
# platform services). The Windows tray keeps the original ColouredIcon, which
# imports Caelestia.Images, so this module must exist in the portable build too.
add_subdirectory(Images)
add_subdirectory(I18n)
add_subdirectory(Shaders)
