# HANDOFF — VoltLite-Desktop

## Done
- Initialized Git repository with clean `.gitignore` (excludes `build*/`, `packaging/pkg/`, `packaging/src/`, `*.pkg.tar.zst`).
- Added project guide in `GEMINI.md` with CMake/CTest build commands and architecture map.

## Current state
- Clean Git baseline on `main` (C++20 / Qt6 local Tuya desktop client with OpenSSL + libqrencode + Arch `PKGBUILD`).
- Existing build directory: `build-znver3`. All source files are modular (< 800 lines).

## Next
- Run `cmake --build` and `ctest` on next change; keep protocol compatibility with Android `VoltLite`.
