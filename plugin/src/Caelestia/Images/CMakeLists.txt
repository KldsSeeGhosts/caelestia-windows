qml_module(caelestia-images
    URI Caelestia.Images
    SOURCES
        imageanalyser.cpp imagethumbnails.cpp thumbnailcache.cpp
    LIBRARIES
        Qt::Gui
        Qt::Quick
        Qt::Concurrent
)

if(CAELESTIA_WINDOWS_TESTS)
    add_executable(thumbnailcache-tests test/thumbnailcache_test.cpp thumbnailcache.cpp thumbnailcache.hpp)
    target_include_directories(thumbnailcache-tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(thumbnailcache-tests PRIVATE Qt::Core Qt::Gui Qt::Test)
    add_test(NAME thumbnailcache COMMAND thumbnailcache-tests)
    set_tests_properties(thumbnailcache PROPERTIES TIMEOUT 60 ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
endif()
