# Leið

Leið is a native macOS productivity application. The current milestone (M0) establishes its AppKit application shell and terminal development workflow; filesystem navigation is not implemented yet.

## Technology

- Swift and AppKit
- Swift Package Manager
- macOS 14 or later
- No third-party dependencies

## Development prerequisites

Use macOS with the stable Apple Swift toolchain and Command Line Tools installed. The build and launch scripts use `swift` and the native `open` command.

## Build, launch and test

```sh
swift build
swift test
./scripts/build.sh
./scripts/run.sh
```

The application bundle is created at `build/Leið.app`. `./scripts/run.sh` expects the bundle to exist and does not rebuild it.

## Current limitations

M0 provides one placeholder window and standard application actions. Filesystem browsing and all other product capabilities are not implemented.

See the [product vision](docs/vision.md) and [M0 specification](docs/milestones/M0.md).
