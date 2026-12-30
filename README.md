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
| Space | Dismiss the image preview while its window has focus |
| Escape | Exit fullscreen, or dismiss the windowed preview |

## Build, launch, and test

Use macOS 14 or later with the Apple Swift toolchain and Command Line Tools installed.

```sh
swift build
swift test --no-parallel
./scripts/build.sh
./scripts/run.sh
```

AppKit regression tests share process-global UI state, so run the test suite with parallel testing disabled. The application bundle is created at `build/Leið.app`. `./scripts/run.sh` expects the bundle to exist and does not rebuild it.

## Image preview

Select one `.jpg`, `.jpeg`, or `.png` file and press **Space** in the browser table. Extensions are matched without regard to case. The preview waits up to 75 ms for orientation-corrected image metadata before presentation. If metadata arrives within that budget, it sizes the window to the image's 1:1 logical size when it fits; larger images use the available windowed screen area. Otherwise, it presents the provisional frame and freezes automatic frame sizing for that session. Moving or resizing the provisional window also cancels pending automatic sizing. Image assignment, zoom and navigation never resize the window. Press **Space** or **Command-W**, or use its close control, to dismiss. Space keeps its normal text entry behaviour while the location field is being edited. ImageIO creates a reduced representation up to 2048 pixels on its longest side for larger JPEG and PNG files, then automatically upgrades to full resolution. Small images decode directly at full resolution. Source-pixel geometry controls fit, zoom and pan throughout both stages; quality upgrades preserve inspection and window state. Decoding is asynchronous and serialized, with only the latest pending resource retained. Readable symbolic links are supported.

Click the **Name**, **Size**, or **Modified** column header to sort by that value. Click the same header again to reverse the order. Directories remain grouped before files, and the current selection stays with its file while rows move. The application-wide sort column and direction persist across launches; new directory navigation selects the first visible item in the effective order.

The preview starts in **Natural Fit**: it shows the whole image, never enlarging beyond 100%. **Fit to Viewport** can enlarge small images. When you actually resize the window, Natural Fit changes to Fit and the image continuously follows the viewport; manual magnification, including 1:1, stays unchanged. Programmatic resizing does not cause this change. The green titlebar button or **Control-Command-F** toggles native macOS fullscreen; fullscreen uses Fit so small images enlarge to the fullscreen viewport. The preview uses a regular NSWindow at normal window level and becomes key and main when presented. It stays visible on a solid near-black background during the Space transition; the image stays hidden until the final fullscreen viewport is laid out and the centred Fit is applied. Exiting fullscreen restores the previous windowed inspection mode. Escape exits fullscreen. Use **Command-2** for Natural Fit, **Command-0** for Fit to Viewport, and **Command-1** for pixel-accurate 1:1. **Command-Up/Down**, **Command-ö/ä**, and the zoom controls zoom in or out by 25%. Left and Up show the previous supported image; Right and Down show the next image in the current folder's visible sort order and synchronise browser selection. Manual magnification is preserved while switching images in the open preview; automatic modes recalculate for each image. Option with any arrow pans in that direction across the preview canvas; empty space is allowed while the image remains reachable. Plain arrow keys remain resource navigation. Pinch to zoom, drag to pan, and double-click to switch between manual 1:1 and Natural Fit. Zooming preserves the inspected source location as the canvas changes. The Preview menu lists the arrow navigation bindings and Option-arrow panning. The indicator shows the current backing-pixel-relative magnification and its automatic mode. Supported magnification is 1% to 1600%, with lower automatic fit values permitted for exceptionally large images. At 100%, each source pixel maps to one display backing pixel, so a 2x Retina display uses half as many logical points per source pixel as a 1x display.

JPEG and PNG are supported. Full-resolution decode is limited to an estimated 512 MiB of decoded pixel storage, and the current plus replacement representations are limited to an estimated 512 MiB combined. These are defensive estimates, not process-memory guarantees. When an upgrade cannot fit the budget or fails, the preview keeps its useful reduced image and marks its quality status. When the browser commits a different directory, an open preview detaches: its current image and loading request continue, while browser selection synchronisation and adjacent-image navigation stop. Refreshing or resorting the same directory keeps the preview attached; explicitly previewing another browser item establishes a new attached context. RAW formats, animated playback, image caching and zoom persistence between preview sessions are not supported. Invalid content with no usable representation is shown as an in-window error. Physical pixel-accuracy verification is deferred; results depend on display configuration and suitable reference material.

## Current limitations

Leið remains read-only. It does not provide file operations, recursive search, filtering or tabs. Sort preferences persist application-wide; hidden-file visibility and navigation history last only for the current application session.

See the [product vision](docs/vision.md), [M0 specification](docs/milestones/M0.md), and [M1 specification](docs/milestones/M1.md).
