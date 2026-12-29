# M1 Verification

## Automated verification

Ran the complete standard workflow on macOS with Command Line Tools:

```text
swift package clean       passed
swift build               passed
swift test                passed (10 tests)
./scripts/build.sh        passed
./scripts/run.sh          passed
```

The build emitted the Command Line Tools search path warnings covered by SwiftPM issue #10557:

```text
/Library/Developer/CommandLineTools/Developer/usr/lib not found
/Library/Developer/CommandLineTools/Developer/Library/Frameworks not found
```

These are warnings; the build, tests, bundle creation, and app launch succeeded. No project workaround was added.

The tests cover M0 bootstrap behavior and M1 directory enumeration, immediate-child-only listing, hidden names, metadata, links, packages, natural ordering, URL-based selection reconciliation, navigation history, path resolution, failed/non-directory navigation, and obsolete request rejection.

## Graphical verification

Verified in the running app:

- Launch opens the home directory and shows the directory listing.
- Name, Size, and Modified columns are visible.
- Command-L accepts a direct absolute path.
- Return and Command-Down open a selected directory.
- Command-Up navigates to its parent.
- Back and Forward toolbar controls restore locations.
- Command-Shift-H toggles hidden files.
- An invalid path keeps the committed directory and displays an error.

Still to verify manually: opening a regular file in its default app; multi-selection; refresh and selection preservation; empty and inaccessible directories; rapid navigation; responsiveness with about 10,000 files; window resizing; light and dark appearance; M0 shortcuts; text-field editing shortcuts; and opening an application bundle.

## Limitations

The remaining graphical checks above have not been claimed as passed. No other deviations from the M1 specification are known.
