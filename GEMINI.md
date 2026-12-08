# VoltLite-Desktop — Project Guide

Native C++20 / Qt6 desktop client for local Tuya smart devices (OpenSSL + libqrencode).

## Commands (wrap heavy runs with `bg-build`, max 4 jobs)
- Configure: `cmake -S . -B build -DCMAKE_BUILD_TYPE=Release`
- Build: `bg-build cmake --build build -j4` (existing build dir: `build-znver3`)
- Tests: `ctest --test-dir build --output-on-failure`

## Architecture
- `src/protocol/`: `DeviceManager.cpp`, `TuyaLocalClient.cpp`, `TuyaPacket.cpp`, `TuyaCrypto.cpp`, `TuyaLanDiscovery.cpp`, `SmartLifeImporter.cpp`, `PhoneSyncClient.cpp`.
- `src/data/` & `src/model/`: `ConfigStorage.cpp`, `DeviceModels.h`.
- `src/ui/`: `MainWindow.cpp`, `DeviceViews.cpp`, `AddDeviceDialog.cpp`.
- `tests/`: `test_protocol.cpp`, `test_packet_edge_cases.cpp`, `test_discovery_and_import.cpp`, `test_models_storage_manager.cpp`.
- `packaging/`: Arch/CachyOS `PKGBUILD`.

## Working Rules
- Compile cleanly under `-Wall -Wextra -Wpedantic -Wshadow`.
- Never scan or commit `build*/`, `packaging/pkg/`, `packaging/src/`, or `*.pkg.tar.zst`.
- Keep protocol behavior consistent with the Android `VoltLite` app and covered by the CTest suites in `tests/`.
