# HANDOFF — VoltLite

## Done
- Initialized Git repository with clean `.gitignore` and project guide (`GEMINI.md`).
- Hardened protocol frame length bounds checks:
  - `TuyaPacket.decode`: enforces `length in CRC_FOOTER_SIZE..MAX_FRAME_BODY_LEN` before `HEADER_SIZE + length` addition (prevents oversized/negative/`Int.MAX_VALUE` overflow).
  - `TuyaLanDiscovery.parseUdpFrame`: checks `length > dataLength - HEADER_SIZE` instead of `dataLength < HEADER_SIZE + length` (prevents `Int` overflow on malformed UDP packets).
- Exposed `HybridDeviceController.mapDpsToCloudCommands` (`internal`) and extracted `TuyaCloudImporter.parseDeviceInfoResponse` (`internal`) for direct unit testing.
- Expanded JVM unit test suite from 38 to 79 tests (+41 tests across 5 new classes: `TuyaPacketEdgeCasesTest`, `TuyaLanDiscoveryTest`, `ImportersTest`, `HybridDeviceControllerTest`, `DeviceModelsTest`).

## Current state
- `./gradlew testDebugUnitTest` (JDK 21): **79/79 passing** (0 failures, 0 skipped).
- Clean Git working tree on `main`; all source and test files modular.

## Next
- Keep protocol behavior and tests aligned with `VoltLite-Desktop` during future protocol/UI work.
