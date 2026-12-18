<p align="center">
  <img src="assets/logo.svg" alt="VoltLite logo" width="112" height="112">
</p>

<h1 align="center">VoltLite</h1>

<p align="center">
  <strong>Lightweight local Tuya smart-device controller for Android &amp; Linux Desktop</strong>
</p>

## Overview

Fast, cloud-free monorepo containing both native VoltLite clients to discover, import, sync, and control Tuya smart devices directly over the local network:

- **`android/`** — Native Android app built with **Kotlin** and **Jetpack Compose** (API 28+).
- **`desktop/`** — Native Linux desktop client built with **C++20**, **Qt6**, **OpenSSL**, and **libqrencode** (with Arch/CachyOS `PKGBUILD`).

## Build & Test

### Android (`android/`)

```bash
cd android
./gradlew testDebugUnitTest
./gradlew assembleDebug
```

### Linux Desktop (`desktop/`)

```bash
cmake -S desktop -B desktop/build -DCMAKE_BUILD_TYPE=Release
cmake --build desktop/build -j4
ctest --test-dir desktop/build --output-on-failure
```

### Arch / CachyOS Package

```bash
cd desktop/packaging
makepkg -si
```
