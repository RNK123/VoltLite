<p align="center">
  <img src="assets/logo.svg" alt="VoltLite-Desktop logo" width="112" height="112">
</p>

<h1 align="center">VoltLite-Desktop</h1>

<p align="center">
  <strong>Native C++20 / Qt6 desktop client for local Tuya smart devices</strong>
</p>

## Overview

Lightweight, native Linux desktop controller for local-network Tuya smart devices built with **C++20**, **Qt6**, **OpenSSL**, and **libqrencode** — keeping protocol compatibility with the Android `VoltLite` companion app.

## Build & Test

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j4
ctest --test-dir build --output-on-failure
```
