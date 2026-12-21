cmake_minimum_required(VERSION 3.16)
project(flotsam-settings LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
set(CMAKE_AUTOUIC ON)

include(GNUInstallDirs)

find_package(Qt6 REQUIRED COMPONENTS
    DBus
    Gui
    Qml
    Quick
    QuickControls2
    QuickDialogs2
)

qt_add_executable(flotsam-settings
    main.cpp
    backend.hpp
    backend.cpp
    ../backend/UserConfigBackend.h
    ../backend/UserConfigBackend.cpp
    resources.qrc
)

# The island's reader of userconfig.json, UserConfig in QML, so that the app shows what the island uses.
target_include_directories(flotsam-settings PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../backend)

target_link_libraries(flotsam-settings PRIVATE
    Qt6::DBus
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::QuickDialogs2
)

if(BUILD_TESTING)
    find_package(Qt6 REQUIRED COMPONENTS Test)

    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/tests/config_app_tests.cpp")
        add_executable(flotsam_settings_tests
            tests/config_app_tests.cpp
            backend.hpp
            backend.cpp
        )

        target_include_directories(flotsam_settings_tests PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}
        )

        target_link_libraries(flotsam_settings_tests PRIVATE
            Qt6::DBus
            Qt6::Gui
            Qt6::Test
        )

        # A private bus stands in for the system bus; the test adds activatable services to
        # XDG_DATA_HOME/dbus-1/services.
        find_program(DBUS_RUN_SESSION_EXECUTABLE NAMES dbus-run-session REQUIRED)
        add_test(NAME flotsam_settings
            COMMAND "${CMAKE_COMMAND}" -E env "XDG_DATA_HOME=${CMAKE_CURRENT_BINARY_DIR}/config-app-test-data"
                "${DBUS_RUN_SESSION_EXECUTABLE}" -- "$<TARGET_FILE:flotsam_settings_tests>"
        )
    endif()
endif()

set_source_files_properties(Theme.qml ConfigStore.qml PROPERTIES
    QT_QML_SINGLETON_TYPE TRUE
)

qt_add_qml_module(flotsam-settings
    URI FlotsamSettings
    VERSION 1.0
    RESOURCE_PREFIX /qt/qml

    QML_FILES
        Main.qml
        Theme.qml
        ConfigStore.qml
        PagePanel.qml
        ConfigTextField.qml
        FocusRing.qml
        HiddenPathDialog.qml
        SectionCard.qml
        SettingRow.qml
        SliderRow.qml
        SwitchRow.qml
        ChoiceRow.qml
        NumberRow.qml
        TextRow.qml
        FontRow.qml
        ToggleSwitch.qml
        ChoiceButtons.qml
        PushButton.qml
        LookPage.qml
        BehaviorPage.qml
        WhatItShowsPage.qml
        SystemPage.qml
)

install(TARGETS flotsam-settings
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)

install(FILES flotsam-settings.desktop
    DESTINATION ${CMAKE_INSTALL_DATADIR}/applications
)

if(BUILD_TESTING)
    add_test(NAME flotsam_settings_qml
        COMMAND flotsam-settings --validate-qml
    )
    set_tests_properties(flotsam_settings_qml PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen"
    )
endif()
