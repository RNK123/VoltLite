# VoltLite — Project Guide

Lightweight Android (Kotlin + Jetpack Compose, AGP 9.2.1) local Tuya smart-device controller.

## Commands (wrap heavy runs with `bg-build`, max 4 jobs)
- Unit tests: `JAVA_HOME=/home/eren/.gemini/antigravity/scratch/.toolchain/jdk-21 bg-build ./gradlew testDebugUnitTest`
- Android Lint: `JAVA_HOME=/home/eren/.gemini/antigravity/scratch/.toolchain/jdk-21 bg-build ./gradlew lintDebug`
- Diagnostics (adb): `./scripts/read-logs.sh` (`files/diagnostics.log`)
- Debug APK: `JAVA_HOME=/home/eren/.gemini/antigravity/scratch/.toolchain/jdk-21 bg-build ./gradlew assembleDebug`
- Release APK: `JAVA_HOME=/home/eren/.gemini/antigravity/scratch/.toolchain/jdk-21 bg-build ./gradlew assembleRelease`

## Architecture
- `app/src/main/java/com/voltlite/app/protocol/`: `TuyaLocalClient.kt`, `TuyaPacket.kt`, `SmartLifeImporter.kt`.
- `app/src/main/java/com/voltlite/app/viewmodel/`: `MainViewModel.kt`.
- `app/src/main/java/com/voltlite/app/ui/`: `HomeScreen.kt`, `VoltComponents.kt`, `AddDeviceImportTab.kt`, `DeviceDetailSections.kt`, `DeviceBentoCards.kt`.
- `app/src/test/java/com/voltlite/app/protocol/`: `TuyaProtocolTest.kt`.

## Working Rules
- Keep protocol changes covered by `TuyaProtocolTest.kt` and preserve compatibility with `VoltLite-Desktop`.
- Never commit `local.properties`, `build/`, or signing keystores.
