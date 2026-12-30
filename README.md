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

Select one `.jpg`, `.jpeg`, or `.png` file and press **Space** in the browser table. Extensions are matched without regard to case. The floating preview panel opens fitted to its viewport; press **Space** or **Escape**, or use its close control, to return to the browser. Space keeps its normal text entry behaviour while the location field is being edited. Full-resolution JPEG and PNG decoding is asynchronous and supports readable symbolic links.

Click the **Name**, **Size**, or **Modified** column header to sort by that value. Click the same header again to reverse the order. Directories remain grouped before files, and the current selection stays with its file while rows move.

Use the green titlebar button to toggle the preview into and out of macOS fullscreen. The viewport adapts to the fullscreen size. Use **Command-0** to fit the image, **Command-1** for pixel-accurate 1:1, **Command-ö** to zoom in, and **Command-ä** to zoom out by 25%. **Command-Up/Down** also zooms by the same steps. Left and right arrows show the previous and next supported image in the current folder without changing browser selection. Manual magnification is preserved while switching images in the open preview; fit mode refits each image. Pinch to zoom, scroll or drag to pan, and double-click to toggle between fit and 1:1. The control strip shows the current backing-pixel-relative magnification. Supported magnification is 1% to 1600%, with lower fit values permitted for exceptionally large images. At 100%, each source pixel maps to one display backing pixel, so a 2x Retina display uses half as many logical points per source pixel as a 1x display.

JPEG and PNG are supported. Full-resolution decode is currently limited to an estimated 512 MiB of 32-bit pixel storage; larger images show an in-panel error. Progressive loading, RAW formats, animated image playback, and zoom persistence between preview sessions are not supported. Invalid image content is shown as an in-panel error.

## Current limitations

Leið remains read-only. It does not provide file operations, recursive search, filtering, sorting controls, tabs, or persistent preferences. Hidden-file visibility and navigation history last only for the current application session.

See the [product vision](docs/vision.md), [M0 specification](docs/milestones/M0.md), and [M1 specification](docs/milestones/M1.md).
