cmake_minimum_required(VERSION 3.16)
project(Flotsam VERSION 0.1.4 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)


# GuiPrivate only for qpa/qplatformnativeinterface.h (a window's wl_surface, via a virtual call).
set(QT_NO_PRIVATE_MODULE_WARNING ON)
find_package(Qt6 REQUIRED COMPONENTS Core Gui Qml Quick Network DBus Concurrent)
# Qt before 6.9 has GuiPrivate in Gui.
if(Qt6_VERSION VERSION_GREATER_EQUAL 6.9)
    find_package(Qt6 REQUIRED COMPONENTS GuiPrivate)
endif()
find_library(UDEV_LIB NAMES udev REQUIRED)

# xdg_activation_v1 client bindings (notification actions hand the sender an activation token).
find_package(PkgConfig REQUIRED)
pkg_check_modules(WAYLAND_CLIENT REQUIRED IMPORTED_TARGET wayland-client)
pkg_get_variable(WAYLAND_PROTOCOLS_DIR wayland-protocols pkgdatadir)
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
if(NOT WAYLAND_PROTOCOLS_DIR)
    message(FATAL_ERROR "wayland-protocols not found (needed for xdg-activation-v1.xml)")
endif()
set(XDG_ACTIVATION_XML "${WAYLAND_PROTOCOLS_DIR}/staging/xdg-activation/xdg-activation-v1.xml")
set(XDG_ACTIVATION_HEADER "${CMAKE_CURRENT_BINARY_DIR}/wayland/xdg-activation-v1-client-protocol.h")
set(XDG_ACTIVATION_CODE "${CMAKE_CURRENT_BINARY_DIR}/wayland/xdg-activation-v1-protocol.c")
add_custom_command(
    OUTPUT "${XDG_ACTIVATION_HEADER}" "${XDG_ACTIVATION_CODE}"
    COMMAND ${CMAKE_COMMAND} -E make_directory "${CMAKE_CURRENT_BINARY_DIR}/wayland"
    COMMAND ${WAYLAND_SCANNER} client-header "${XDG_ACTIVATION_XML}" "${XDG_ACTIVATION_HEADER}"
    COMMAND ${WAYLAND_SCANNER} private-code "${XDG_ACTIVATION_XML}" "${XDG_ACTIVATION_CODE}"
    DEPENDS "${XDG_ACTIVATION_XML}"
    VERBATIM
)

add_executable(lyricsmpris
    lyricsmpris/main.cpp
    lyricsmpris/CjkVariantNormalizer.h
    lyricsmpris/CjkVariantNormalizer.cpp
    lyricsmpris/LyricsCore.h
    lyricsmpris/LyricsCore.cpp
    lyricsmpris/ProviderNetworkPolicy.h
    lyricsmpris/LyricsMprisApp.h
    lyricsmpris/LyricsMprisApp.cpp
)

target_include_directories(lyricsmpris PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/lyricsmpris
)

target_link_libraries(lyricsmpris PRIVATE
    Qt6::Core
    Qt6::Network
    Qt6::DBus
)

option(BUILD_TESTING "Build the tests" ON)
# "When covered": the sources of the compositors, and the code that picks one.
set(COVER_SOURCES backend/CoverWatch.h backend/CoverWatch.cpp backend/DriftwmCoverSource.h backend/DriftwmCoverSource.cpp)

if(BUILD_TESTING)
    enable_testing()
    find_package(Qt6 REQUIRED COMPONENTS Test)

    add_executable(clipboard_preview_tests tests/clipboard_preview_tests.cpp)
    target_link_libraries(clipboard_preview_tests PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(clipboard_preview_tests PRIVATE
        CLIPBOARD_PREVIEW_SOURCE="${CMAKE_CURRENT_SOURCE_DIR}/qml/island/ClipboardPreviewImage.qml"
    )
    add_test(NAME clipboard_preview COMMAND clipboard_preview_tests)
    set_tests_properties(clipboard_preview PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")

    add_executable(wifi_controller_tests
        tests/wifi_controller_tests.cpp
        backend/BluetoothPairingAgent.cpp backend/BluetoothPairingAgent.h
        backend/WifiController.cpp backend/WifiController.h
        backend/WifiNetworkModel.cpp backend/WifiNetworkModel.h
    )
    target_include_directories(wifi_controller_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(wifi_controller_tests PRIVATE Qt6::Core Qt6::Qml Qt6::DBus Qt6::Concurrent Qt6::Test)
    find_program(DBUS_RUN_SESSION_EXECUTABLE NAMES dbus-run-session REQUIRED)
    add_test(NAME wifi_controller
        COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" -- "${CMAKE_COMMAND}" -E env
            FLOTSAM_WIFI_TEST_ISOLATED=1 "$<TARGET_FILE:wifi_controller_tests>"
    )
    set_tests_properties(wifi_controller PROPERTIES TIMEOUT 40)

    add_executable(battery_status_utils_tests
        tests/battery_status_utils_tests.cpp
    )
    target_include_directories(battery_status_utils_tests PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/backend
    )
    target_link_libraries(battery_status_utils_tests PRIVATE
        Qt6::Core
        Qt6::Test
    )
    add_test(NAME battery_status_utils COMMAND battery_status_utils_tests)

    add_executable(bluetooth_formatting_tests
        tests/bluetooth_formatting_tests.cpp
    )

    target_compile_definitions(bluetooth_formatting_tests PRIVATE
        BLUETOOTH_FORMATTING_SOURCE="${CMAKE_CURRENT_SOURCE_DIR}/qml/common/BluetoothFormatting.js"
    )

    target_link_libraries(bluetooth_formatting_tests PRIVATE
        Qt6::Core
        Qt6::Qml
        Qt6::Test
    )

    add_test(NAME bluetooth_formatting COMMAND bluetooth_formatting_tests)

    add_executable(notification_text_tests
        tests/notification_text_tests.cpp
    )

    target_compile_definitions(notification_text_tests PRIVATE
        NOTIFICATION_TEXT_SOURCE="${CMAKE_CURRENT_SOURCE_DIR}/qml/common/NotificationText.js"
    )

    target_link_libraries(notification_text_tests PRIVATE
        Qt6::Core
        Qt6::Qml
        Qt6::Test
    )

    add_test(NAME notification_text COMMAND notification_text_tests)

    add_executable(file_shelf_model_tests
        tests/file_shelf_model_tests.cpp
        backend/FileShelfModel.h
        backend/FileShelfModel.cpp
    )

    target_include_directories(file_shelf_model_tests PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/backend
    )

    target_link_libraries(file_shelf_model_tests PRIVATE
        Qt6::Core
        Qt6::Gui
        Qt6::Test
    )

    add_test(NAME file_shelf_model COMMAND file_shelf_model_tests)

    add_executable(system_services_notification_tests
        tests/system_services_notification_tests.cpp
    )

    target_include_directories(system_services_notification_tests PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/backend
    )

    target_link_libraries(system_services_notification_tests PRIVATE
        IslandBackend
        Qt6::Core
        Qt6::DBus
        Qt6::Test
    )

    add_test(NAME system_services_notification COMMAND system_services_notification_tests)

    add_executable(power_profiles_tests tests/power_profiles_tests.cpp)
    target_include_directories(power_profiles_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(power_profiles_tests PRIVATE IslandBackend Qt6::Core Qt6::DBus Qt6::Test)
    add_test(NAME power_profiles COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" -- "$<TARGET_FILE:power_profiles_tests>")
    # The private bus looks for activatable services here.
    set_tests_properties(power_profiles PROPERTIES ENVIRONMENT "XDG_DATA_HOME=${CMAKE_CURRENT_BINARY_DIR}/power_profiles_data")

    add_executable(volume_events_tests tests/volume_events_tests.cpp)
    target_include_directories(volume_events_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(volume_events_tests PRIVATE IslandBackend Qt6::Core Qt6::Qml Qt6::Test)
    add_test(NAME volume_events COMMAND volume_events_tests)

    add_executable(screen_share_tests tests/screen_share_tests.cpp)
    target_include_directories(screen_share_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(screen_share_tests PRIVATE IslandBackend Qt6::Core Qt6::DBus Qt6::Test)
    add_test(NAME screen_share COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" -- "$<TARGET_FILE:screen_share_tests>")

    add_executable(notification_daemon_tests tests/notification_daemon_tests.cpp)
    target_include_directories(notification_daemon_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(notification_daemon_tests PRIVATE IslandBackend Qt6::Core Qt6::DBus Qt6::Test)
    add_test(NAME notification_daemon COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" -- "$<TARGET_FILE:notification_daemon_tests>")

    add_executable(screen_recorder_tests
        tests/screen_recorder_tests.cpp
        backend/ScreenRecorderController.h
        backend/ScreenRecorderController.cpp
    )

    target_include_directories(screen_recorder_tests PRIVATE
        ${CMAKE_CURRENT_SOURCE_DIR}/backend
    )

    target_link_libraries(screen_recorder_tests PRIVATE
        IslandBackend
        Qt6::Core
        Qt6::Gui
        Qt6::Test
    )

    # Qt6::Gui only provides QGuiApplication::screens() for the controller; the test itself runs
    # without a GUI application, where that list is simply empty.
    add_test(NAME screen_recorder COMMAND screen_recorder_tests)

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/lyricsmpris_core_tests.cpp")
        add_executable(lyricsmpris_tests
            tests/lyricsmpris_core_tests.cpp
            lyricsmpris/CjkVariantNormalizer.h
            lyricsmpris/CjkVariantNormalizer.cpp
            lyricsmpris/LyricsCore.h
            lyricsmpris/LyricsCore.cpp
        )

        target_include_directories(lyricsmpris_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}/lyricsmpris
        )

        target_link_libraries(lyricsmpris_tests PRIVATE
            Qt6::Core
            Qt6::Test
        )

        add_test(NAME lyricsmpris_core COMMAND lyricsmpris_tests)
    endif()

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/user_config_backend_tests.cpp")
        add_executable(user_config_backend_tests
            tests/user_config_backend_tests.cpp
            backend/UserConfigBackend.h
            backend/UserConfigBackend.cpp
            settings-app/backend.hpp
            settings-app/backend.cpp
        )

        target_include_directories(user_config_backend_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}/backend
            ${CMAKE_CURRENT_SOURCE_DIR}/settings-app
        )

        target_link_libraries(user_config_backend_tests PRIVATE
            Qt6::Core
            Qt6::DBus
            Qt6::Gui
            Qt6::Qml
            Qt6::Test
        )

        add_test(NAME user_config_backend COMMAND user_config_backend_tests)
    endif()

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/style_tokens_backend_tests.cpp")
        add_executable(style_tokens_backend_tests
            tests/style_tokens_backend_tests.cpp
            backend/StyleTokensBackend.h
            backend/StyleTokensBackend.cpp
        )

        target_include_directories(style_tokens_backend_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}/backend
        )

        target_link_libraries(style_tokens_backend_tests PRIVATE
            Qt6::Core
            Qt6::Gui
            Qt6::Qml
            Qt6::Test
        )

        add_test(NAME style_tokens_backend COMMAND style_tokens_backend_tests)
        set_tests_properties(style_tokens_backend PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")
    endif()

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/system_glance_tests.cpp")
        add_executable(system_glance_tests
            tests/system_glance_tests.cpp
            backend/SystemGlanceBackend.h
            backend/SystemGlanceBackend.cpp
        )

        target_include_directories(system_glance_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}/backend
        )

        target_link_libraries(system_glance_tests PRIVATE
            Qt6::Core
            Qt6::Network
            Qt6::Test
        )

        add_test(NAME system_glance COMMAND system_glance_tests)
    endif()

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/lyricsmpris_runtime_tests.cpp")
        add_executable(lyricsmpris_runtime_tests
            tests/lyricsmpris_runtime_tests.cpp
        )

        target_link_libraries(lyricsmpris_runtime_tests PRIVATE
            Qt6::Core
            Qt6::DBus
            Qt6::Network
            Qt6::Test
        )

        target_include_directories(lyricsmpris_runtime_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}/lyricsmpris
        )

        add_dependencies(lyricsmpris_runtime_tests lyricsmpris)

        find_program(DBUS_RUN_SESSION_EXECUTABLE NAMES dbus-run-session REQUIRED)
        add_test(
            NAME lyricsmpris_runtime
            COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" --
                "${CMAKE_COMMAND}" -E env
                FLOTSAM_RUNTIME_TEST_ISOLATED=1
                "LYRICSMPRIS_TEST_EXECUTABLE=$<TARGET_FILE:lyricsmpris>"
                "$<TARGET_FILE:lyricsmpris_runtime_tests>"
        )
        set_tests_properties(lyricsmpris_runtime PROPERTIES TIMEOUT 20)
    endif()

    add_executable(config_dir_tests tests/config_dir_tests.cpp)
    target_link_libraries(config_dir_tests PRIVATE Qt6::Core Qt6::Test)
    add_test(NAME config_dir COMMAND config_dir_tests)
    # A copy that opened the test's FIFO would hang.
    set_tests_properties(config_dir PROPERTIES TIMEOUT 30)

    add_executable(icon_font_tests tests/icon_font_tests.cpp)
    target_link_libraries(icon_font_tests PRIVATE Qt6::Core Qt6::Gui Qt6::Test)
    target_compile_definitions(icon_font_tests PRIVATE
        ICON_FONT_FILE="${CMAKE_CURRENT_SOURCE_DIR}/fonts/SymbolsNerdFont-Regular.ttf"
        SHELL_SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
    )
    add_test(NAME icon_font COMMAND icon_font_tests)
    set_tests_properties(icon_font PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")

    # The fonts IslandBackend loads, with IslandBackend from the build and none of the machine's fonts.
    add_executable(shell_fonts_tests tests/shell_fonts_tests.cpp)
    target_link_libraries(shell_fonts_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Test)
    target_compile_definitions(shell_fonts_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(shell_fonts_tests IslandBackendplugin)
    add_test(NAME shell_fonts COMMAND shell_fonts_tests)
    set_tests_properties(shell_fonts PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen;FONTCONFIG_FILE=${CMAKE_CURRENT_SOURCE_DIR}/tests/empty-fonts.conf")

    add_executable(text_format_tests tests/text_format_tests.cpp)
    target_link_libraries(text_format_tests PRIVATE Qt6::Core Qt6::Test)
    target_compile_definitions(text_format_tests PRIVATE SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
    add_test(NAME text_format COMMAND text_format_tests)

    # Loads the shell's QML, with IslandBackend from the build.
    add_executable(online_features_tests tests/online_features_tests.cpp)
    target_link_libraries(online_features_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(online_features_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(online_features_tests IslandBackendplugin)
    add_test(NAME online_features COMMAND online_features_tests)
    set_tests_properties(online_features PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")

    # The control center, with Quickshell's modules from tests/qml-stubs and Process from the test.
    add_executable(power_actions_tests tests/power_actions_tests.cpp)
    target_link_libraries(power_actions_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(power_actions_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(power_actions_tests IslandBackendplugin)
    add_test(NAME power_actions COMMAND power_actions_tests)
    # Commands get the PATH that the test was started with. The test fills this folder.
    set_tests_properties(power_actions PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen;PATH=${CMAKE_CURRENT_BINARY_DIR}/power_actions_bin")

    add_executable(island_clock_tests tests/island_clock_tests.cpp)
    target_link_libraries(island_clock_tests PRIVATE Qt6::DBus Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(island_clock_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(island_clock_tests IslandBackendplugin)
    add_test(NAME island_clock COMMAND "${DBUS_RUN_SESSION_EXECUTABLE}" -- "$<TARGET_FILE:island_clock_tests>")
    set_tests_properties(island_clock PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen")

    add_executable(settings_pages_tests tests/settings_pages_tests.cpp backend/UserConfigBackend.h backend/UserConfigBackend.cpp
        settings-app/backend.hpp settings-app/backend.cpp)
    target_include_directories(settings_pages_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend ${CMAKE_CURRENT_SOURCE_DIR}/settings-app)
    target_link_libraries(settings_pages_tests PRIVATE Qt6::DBus Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(settings_pages_tests PRIVATE SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
    add_test(NAME settings_pages COMMAND settings_pages_tests)
    set_tests_properties(settings_pages PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen:configfile=${CMAKE_CURRENT_SOURCE_DIR}/tests/three_monitors.json;QT_QUICK_BACKEND=software")
    # The font list from fixed fonts: a family from two foundries, and Inter installed as flotsam ships it.
    add_test(NAME settings_pages_fonts COMMAND settings_pages_tests fontListHasEachFamilyOnce fontListOpensOnAClick
        typingFiltersTheFontList fontListShowsTheCurrentFamily)
    set_tests_properties(settings_pages_fonts PROPERTIES ENVIRONMENT
        "QT_QPA_PLATFORM=offscreen:configfile=${CMAKE_CURRENT_SOURCE_DIR}/tests/three_monitors.json;QT_QUICK_BACKEND=software;FONTCONFIG_FILE=${CMAKE_CURRENT_SOURCE_DIR}/tests/two-foundries-fonts.conf")

    # The notification list in the notification center, with Quickshell's modules from tests/qml-stubs.
    add_executable(notification_list_tests tests/notification_list_tests.cpp)
    target_link_libraries(notification_list_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(notification_list_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(notification_list_tests IslandBackendplugin)
    add_test(NAME notification_list COMMAND notification_list_tests)
    set_tests_properties(notification_list PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")

    # The notification popup's buttons, with Quickshell's modules from tests/qml-stubs.
    add_executable(notification_popup_tests tests/notification_popup_tests.cpp)
    target_link_libraries(notification_popup_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(notification_popup_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(notification_popup_tests IslandBackendplugin)
    add_test(NAME notification_popup COMMAND notification_popup_tests)
    set_tests_properties(notification_popup PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")

    # The resting island's bell, with Quickshell's modules from tests/qml-stubs.
    add_executable(resting_island_tests tests/resting_island_tests.cpp)
    target_link_libraries(resting_island_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(resting_island_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(resting_island_tests IslandBackendplugin)
    add_test(NAME resting_island COMMAND resting_island_tests)
    set_tests_properties(resting_island PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")

    add_executable(island_timer_tests tests/island_timer_tests.cpp)
    target_link_libraries(island_timer_tests PRIVATE Qt6::Qml Qt6::Test)
    target_compile_definitions(island_timer_tests PRIVATE SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
    add_test(NAME island_timer COMMAND island_timer_tests)

    # On the minimal platform: offscreen shows no drag preview.
    add_executable(file_shelf_drag_tests tests/file_shelf_drag_tests.cpp)
    target_link_libraries(file_shelf_drag_tests PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test)
    target_compile_definitions(file_shelf_drag_tests PRIVATE
        SOURCE_DIR="${CMAKE_CURRENT_SOURCE_DIR}"
        BUILD_DIR="${CMAKE_CURRENT_BINARY_DIR}"
    )
    add_dependencies(file_shelf_drag_tests IslandBackendplugin)
    add_test(NAME file_shelf_drag COMMAND file_shelf_drag_tests)
    set_tests_properties(file_shelf_drag PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=minimal;QT_QUICK_BACKEND=software")

    add_executable(cover_watch_tests tests/cover_watch_tests.cpp ${COVER_SOURCES})
    target_include_directories(cover_watch_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(cover_watch_tests PRIVATE Qt6::Network Qt6::Qml Qt6::Test)
    add_test(NAME cover_watch COMMAND cover_watch_tests)

    add_executable(overlay_remap_tests tests/overlay_remap_tests.cpp backend/OverlayRemap.cpp backend/OverlayRemap.h)
    target_include_directories(overlay_remap_tests PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/backend)
    target_link_libraries(overlay_remap_tests PRIVATE Qt6::Quick Qt6::Qml Qt6::Test)
    add_test(NAME overlay_remap COMMAND overlay_remap_tests)

    add_test(NAME installer COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/installer_tests.sh")
    add_test(NAME charge_limit COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/charge_limit_tests.sh")
    add_test(NAME clipboard_helper COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/clipboard_helper_tests.sh")
    add_test(NAME launcher COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/tests/launcher_tests.sh" "${CMAKE_CURRENT_BINARY_DIR}/flotsam")
endif()

add_subdirectory(settings-app)

# Main Backend Module (Combining all C++ components)
qt_add_qml_module(IslandBackend
    URI IslandBackend
    VERSION 1.0
    RESOURCE_PREFIX /qt/qml
    OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/IslandBackend
    SOURCES
        backend/SysBackend.h
        backend/BatteryStatusUtils.h
        backend/SysBackend.cpp
        backend/SystemServices.h
        backend/SystemServices.cpp
        backend/StyleTokensBackend.h
        backend/StyleTokensBackend.cpp
        backend/FileShelfModel.h
        backend/FileShelfModel.cpp
        backend/UserConfigBackend.h
        backend/UserConfigBackend.cpp
        backend/BluetoothPairingAgent.h
        backend/BluetoothPairingAgent.cpp
        backend/WifiController.h
        backend/WifiController.cpp
        backend/WifiNetworkModel.h
        backend/WifiNetworkModel.cpp
        backend/ScreenRecorderController.h
        backend/ScreenRecorderController.cpp
        backend/SystemGlanceBackend.h
        backend/SystemGlanceBackend.cpp
        backend/NotificationActivation.h
        backend/NotificationActivation.cpp
        backend/OverlayRemap.h
        backend/OverlayRemap.cpp
        backend/ShellFonts.h
        backend/ShellFonts.cpp
        ${COVER_SOURCES}
        "${XDG_ACTIVATION_HEADER}"
        "${XDG_ACTIVATION_CODE}"
)

# The QML plugin is installed below lib/flotsam/qml/IslandBackend while its backing
# library lives in lib/flotsam, out of the shared Qt directories. Keep installed packages
# independent of the build tree and make the relationship relocatable.
set_target_properties(IslandBackendplugin PROPERTIES
    INSTALL_RPATH "\$ORIGIN/../.."
)

target_include_directories(IslandBackend PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/backend
    ${CMAKE_CURRENT_BINARY_DIR}/wayland
)

# ShellFonts registers these; loading the library makes them available as :/flotsam/fonts/<file>.
# Uncompressed, as Qt reads them in place.
qt_add_resources(IslandBackend "shell_fonts"
    PREFIX /flotsam/fonts
    BASE fonts
    OPTIONS -no-compress
    FILES fonts/SymbolsNerdFont-Regular.ttf fonts/Inter-Regular.ttf fonts/Inter-Medium.ttf fonts/Inter-SemiBold.ttf
        fonts/Inter-Bold.ttf
)

target_link_libraries(IslandBackend PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::GuiPrivate
    Qt6::Qml
    Qt6::Quick
    Qt6::Network
    Qt6::DBus
    Qt6::Concurrent
    PkgConfig::WAYLAND_CLIENT
    ${UDEV_LIB}
)

# Installation Rules
include(GNUInstallDirs)

# Install Quickshell entry points and QML component folders to /usr/share/flotsam
install(FILES
    shell.qml
    DynamicIslandWindow.qml
    DESTINATION ${CMAKE_INSTALL_DATADIR}/flotsam
)
install(DIRECTORY qml
    DESTINATION ${CMAKE_INSTALL_DATADIR}/flotsam
    FILES_MATCHING
        PATTERN "*.qml"
        PATTERN "*.js"
)

# Install IslandBackend backing library to /usr/lib/flotsam
install(TARGETS IslandBackend
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}/flotsam
)

# Install IslandBackend plugin to flotsam's QML directory, which the launcher imports
install(TARGETS IslandBackendplugin
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}/flotsam/qml/IslandBackend
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)

# Install qmldir and other generated files for IslandBackend
install(FILES 
    ${CMAKE_CURRENT_BINARY_DIR}/IslandBackend/qmldir
    ${CMAKE_CURRENT_BINARY_DIR}/IslandBackend/IslandBackend.qmltypes
    DESTINATION ${CMAKE_INSTALL_LIBDIR}/flotsam/qml/IslandBackend
)


# Install launcher
configure_file(flotsam-launcher ${CMAKE_CURRENT_BINARY_DIR}/flotsam @ONLY)
install(PROGRAMS ${CMAKE_CURRENT_BINARY_DIR}/flotsam DESTINATION ${CMAKE_INSTALL_BINDIR})

# Install helper executables and scripts
install(TARGETS lyricsmpris
    RUNTIME DESTINATION ${CMAKE_INSTALL_DATADIR}/flotsam/bin
)
install(PROGRAMS scripts/cliphist-helper.sh
    DESTINATION ${CMAKE_INSTALL_DATADIR}/flotsam/scripts
)

# flotsam's licence and those of the bundled parts.
install(FILES LICENSE licenses/Inter-OFL.txt licenses/Lora-OFL.txt licenses/LyricsMPRIS-Rust-MIT.txt
    licenses/Apache-2.0.txt licenses/SymbolsNerdFont-glyph-sets.txt licenses/SymbolsNerdFont-MIT.txt
    DESTINATION ${CMAKE_INSTALL_DATADIR}/licenses/flotsam)

# Install desktop entry
install(FILES flotsam.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)

# Install systemd user service
install(FILES flotsam.service DESTINATION lib/systemd/user)

# Battery charge limit: a root helper that pkexec runs, allowed by its own polkit action.
set(CHARGE_LIMIT_HELPER "${CMAKE_INSTALL_FULL_LIBEXECDIR}/flotsam/charge-limit")
target_compile_definitions(IslandBackend PRIVATE CHARGE_LIMIT_HELPER="${CHARGE_LIMIT_HELPER}")
install(PROGRAMS scripts/charge-limit DESTINATION ${CMAKE_INSTALL_LIBEXECDIR}/flotsam)
configure_file(templates/io.github.malbiruk.flotsam.charge-limit.policy.in
    ${CMAKE_CURRENT_BINARY_DIR}/io.github.malbiruk.flotsam.charge-limit.policy @ONLY)
install(FILES ${CMAKE_CURRENT_BINARY_DIR}/io.github.malbiruk.flotsam.charge-limit.policy
    DESTINATION ${CMAKE_INSTALL_DATADIR}/polkit-1/actions)

