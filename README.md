# Leið

Leið is a native macOS filesystem browser. It opens in your home directory and shows the immediate contents of the current folder in a resizable, multi-select table. Directories can be browsed, files and application packages open with their default macOS applications, and hidden files can be shown for the current session.

## Browser controls

- Use **Back**, **Forward**, **Parent Directory**, and **Refresh** in the toolbar or Go menu.
- Enter a path in the location field. Absolute paths, `~/` paths, and paths relative to the current directory are supported.
- Double-click an item or select one item and press Return to open it. Opening multiple selected items is not supported.
- Use the table’s normal macOS selection controls to select one or several items.
- Choose **Show Hidden Items** from the Go menu or use its toolbar checkbox.
- The table shows name, size, and last modification date. Folder sizes are not calculated.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| Up / Down | Move through the listing |
| Return | Open the selected item |
| Command-Down | Open the selected item |
| Command-Up | Parent directory |
| Command-Left / Command-Right | Back / Forward while the table has focus |
| Command-L | Focus and select the path field |
| Command-R | Refresh the current directory |
| Command-Shift-H | Toggle hidden items |
| Command-A | Select all table rows, or select path text while editing |
| Escape | Cancel path editing |
| Space | Preview one selected JPEG or PNG in the browser table |
| Space / Escape | Dismiss the image preview while its panel has focus |

## Build, launch, and test

Use macOS 14 or later with the Apple Swift toolchain and Command Line Tools installed.

```sh
swift build
swift test
./scripts/build.sh
./scripts/run.sh
```

The application bundle is created at `build/Leið.app`. `./scripts/run.sh` expects the bundle to exist and does not rebuild it.

## Image preview

Select one `.jpg`, `.jpeg`, or `.png` file and press **Space** in the browser table. Extensions are matched without regard to case. The floating preview panel displays the image fitted to its content area; press **Space** or **Escape**, or use its close control, to return to the browser. Space keeps its normal text entry behaviour while the location field is being edited. Image loading is asynchronous and supports readable symbolic links.

The initial preview supports JPEG and PNG only. It does not provide zoom, panning, previous or next image navigation, full-resolution inspection, or animated image playback. Invalid image content is shown as an in-panel error.

## Current limitations

Leið remains read-only. It does not provide file operations, recursive search, filtering, sorting controls, tabs, or persistent preferences. Hidden-file visibility and navigation history last only for the current application session.

See the [product vision](docs/vision.md), [M0 specification](docs/milestones/M0.md), and [M1 specification](docs/milestones/M1.md).
