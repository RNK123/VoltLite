cmake_minimum_required(VERSION 3.22)
project(VoltLite VERSION 1.0.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets Network)
find_package(OpenSSL REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(QRENCODE REQUIRED IMPORTED_TARGET libqrencode)

set(VOLTLITE_MARCH "native" CACHE STRING "Target CPU architecture for -march")
set(VOLTLITE_TUNE "native" CACHE STRING "Target CPU tuning for -mtune")
option(VOLTLITE_STRIP "Strip symbol table in Release builds" ON)
option(VOLTLITE_SANITIZERS "Enable AddressSanitizer and UndefinedBehaviorSanitizer" OFF)

add_compile_options(-Wall -Wextra -Wpedantic -Wshadow -Wno-unused-parameter)

if(VOLTLITE_SANITIZERS)
    add_compile_options(-fsanitize=address,undefined -fno-omit-frame-pointer -g1)
    add_link_options(-fsanitize=address,undefined)
endif()

if(CMAKE_BUILD_TYPE STREQUAL "Release")
    add_compile_definitions(NDEBUG QT_NO_DEBUG_OUTPUT QT_NO_INFO_OUTPUT)
    add_compile_options(
        -O3
        -march=${VOLTLITE_MARCH}
        -mtune=${VOLTLITE_TUNE}
        -flto=auto
        -fno-plt
        -fno-semantic-interposition
        -fvisibility=hidden
        -fvisibility-inlines-hidden
        -ffunction-sections
        -fdata-sections
    )
    add_link_options(
        -march=${VOLTLITE_MARCH}
        -mtune=${VOLTLITE_TUNE}
        -flto=auto
        -Wl,--gc-sections
        -Wl,--as-needed
        -Wl,-O1
    )
endif()

add_library(voltlite_core STATIC
    src/data/ConfigStorage.cpp
    src/protocol/TuyaCrypto.cpp
    src/protocol/TuyaPacket.cpp
    src/protocol/TuyaLanDiscovery.cpp
    src/protocol/SmartLifeImporter.cpp
    src/protocol/LanWakePinger.cpp
    src/protocol/TuyaLocalClient.cpp
    src/protocol/DeviceManager.cpp
    src/protocol/PhoneSyncClient.cpp
    src/util/DiagnosticLogger.cpp
    src/util/LanNetUtil.cpp
    src/util/SingleInstanceGuard.cpp
)
target_include_directories(voltlite_core PUBLIC src)
target_link_libraries(voltlite_core PUBLIC
    Qt6::Core
    Qt6::Network
    OpenSSL::Crypto
)

add_executable(voltlite
    src/main.cpp
    src/ui/AddDeviceDialog.cpp
    src/ui/CustomWidgets.h
    src/ui/CustomWidgets.cpp
    src/ui/UiHelpers.cpp
    src/ui/DeviceViews.cpp
    src/ui/VoltDialogs.cpp
    src/ui/MainWindow.cpp
)
target_link_libraries(voltlite PRIVATE
    voltlite_core
    Qt6::Widgets
    PkgConfig::QRENCODE
)
if(CMAKE_BUILD_TYPE STREQUAL "Release" AND VOLTLITE_STRIP)
    target_link_options(voltlite PRIVATE -Wl,-s)
endif()

enable_testing()
add_executable(voltlite_tests tests/test_protocol.cpp)
target_link_libraries(voltlite_tests PRIVATE
    voltlite_core
    Qt6::Core
    Qt6::Network
    PkgConfig::QRENCODE
)
add_test(NAME VoltLiteProtocolTests COMMAND voltlite_tests)

add_executable(voltlite_test_packet_edge_cases tests/test_packet_edge_cases.cpp)
target_link_libraries(voltlite_test_packet_edge_cases PRIVATE
    voltlite_core
    Qt6::Core
)
add_test(NAME VoltLitePacketEdgeCases COMMAND voltlite_test_packet_edge_cases)

add_executable(voltlite_test_discovery_and_import tests/test_discovery_and_import.cpp)
target_link_libraries(voltlite_test_discovery_and_import PRIVATE
    voltlite_core
    Qt6::Core
    Qt6::Network
)
add_test(NAME VoltLiteDiscoveryAndImportTests COMMAND voltlite_test_discovery_and_import)

add_executable(voltlite_test_models_storage_manager tests/test_models_storage_manager.cpp)
target_link_libraries(voltlite_test_models_storage_manager PRIVATE
    voltlite_core
    Qt6::Core
    Qt6::Network
)
add_test(NAME VoltLiteModelsStorageManagerTests COMMAND voltlite_test_models_storage_manager)

add_executable(voltlite_test_diagnostics tests/test_diagnostics.cpp)
target_link_libraries(voltlite_test_diagnostics PRIVATE
    voltlite_core
    Qt6::Core
)
add_test(NAME VoltLiteDiagnosticLoggerTests COMMAND voltlite_test_diagnostics)

include(GNUInstallDirs)
install(TARGETS voltlite RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES assets/voltlite.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)
install(FILES assets/voltlite.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps)
