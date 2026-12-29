# M0 Verification

Verified on macOS 27.2.1 (arm64) with Apple Swift 6.4.2.

## Automated and bundle checks

- `swift build` — passed.
- `swift test` — passed (2 tests).
- `./scripts/build.sh` — passed; created `build/Leið.app`.
- `./scripts/run.sh` — passed; Launch Services accepted the bundle and the OS app inventory listed Leið as running.
- `plutil -lint build/Leið.app/Contents/Info.plist` — passed.
- The bundle contains an executable `Contents/MacOS/LeidApp`, an arm64 Mach-O executable.
- Verified metadata: display and bundle name `Leið`, identifier `com.mafo02.leid`, executable `LeidApp`, version `0.1.0`, build `1`, minimum macOS `14.0`, package type `APPL`.

The build emits two linker warnings about missing `Developer/usr/lib` and `Developer/Library/Frameworks` search paths in the selected Command Line Tools installation. The build and tests still pass.

## Manual graphical checks

Computer Use permission was granted, but the UI bridge timed out when attaching to Leið. The following checks therefore remain outstanding and must be performed by the project owner:

| ID | Check |
|----|-------|
| V01 | Confirm the application launches and presents its window |
| V02 | Confirm the main window appears |
| V03 | Confirm the title is Leið |
| V04 | Confirm the application appears in the Dock |
| V05 | Confirm the window resizes |
| V06 | Confirm the 480 x 320 point minimum content size |
| V07 | Confirm Command-M minimizes the window |
| V08 | Confirm Command-H hides the application |
| V09 | Confirm Command-Q terminates the application |
| V10 | Confirm Command-W closes the window and terminates |
| V11 | Confirm light appearance |
| V12 | Confirm dark appearance |
| V13 | Confirm reactivation does not create duplicate windows |
| V14 | Confirm relaunch after termination |

## Limitations

M0 implements only the native application shell and placeholder window. Filesystem functionality is not included. No specification deviations are known.
