# HANDOFF — VoltLite

## Done
- Initialized Git repository with clean `.gitignore` (excludes `build/`, `.gradle/`, `.kotlin/`, `local.properties`, APKs, keystores).
- Added project guide in `GEMINI.md` with JDK 21 Gradle commands and module layout.

## Current state
- Clean Git baseline on `main` (Android Kotlin + Jetpack Compose local Tuya controller; AGP 9.2.1).
- Currently has 1 unit test suite (`TuyaProtocolTest.kt`); all source files are well-sized (< 800 lines).

## Next
- Verify `testDebugUnitTest` before further protocol/UI work and keep protocol behavior aligned with `VoltLite-Desktop`.
