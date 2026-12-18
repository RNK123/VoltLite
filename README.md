<p align="center">
  <img src="assets/logo.svg" alt="VoltLite logo" width="112" height="112">
</p>

<h1 align="center">VoltLite</h1>

<p align="center">
  <strong>Unified Kotlin &amp; Compose Multiplatform local Tuya smart-device controller for Android &amp; Linux Desktop</strong>
</p>

## Overview

Fast, cloud-free **Kotlin / Compose Multiplatform** app sharing ~95% of its codebase (Tuya local protocol, discovery, importers, models, state, and Material 3 UI) across both platforms:

- **`:shared`** — Shared Tuya protocol (`v3.1`–`v3.5`), LAN discovery, Smart Life / Tuya Cloud importers, phone sync server, state management, Compose UI, and unit tests.
- **`:androidApp`** — Thin Android wrapper (API 28+, edge-to-edge, Wi-Fi low-latency/multicast locks, `SharedPreferences`).
- **`:desktopApp`** — Thin Linux Desktop wrapper (Compose Desktop window, XDG config/logs, Arch/CachyOS `PKGBUILD`).

## Build & Test

```bash
# Run shared unit tests (protocol, discovery, importers, models, logs)
./gradlew :shared:desktopTest

# Build Android Debug APK
./gradlew :androidApp:assembleDebug

# Run Linux Desktop app
./gradlew :desktopApp:run

# Package Linux Desktop fat JAR
./gradlew :desktopApp:packageUberJarForCurrentOS
```

### Arch / CachyOS Package

```bash
cd desktopApp/packaging
makepkg -si
```
