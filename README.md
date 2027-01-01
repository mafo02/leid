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
| Space | Preview one selected file in the browser table |
| Space | Dismiss the preview while its window has focus |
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

## Resource preview

Select one file and press **Space** in the browser table. Leið keeps one preview window while navigating in the current visible sort order, synchronises browser selection while attached, and becomes detached if the browser changes directory. Directories and application packages are not previewed. Ordinary files are attempted without an extension allowlist; whether Quick Look can render a resource depends on macOS and installed Quick Look providers.

JPEG, PNG and the RAW extensions recognised below use Leið's dedicated image renderer. Other files use native **QLPreviewView** embedded in that same window, including documents and media when a system provider is available. The preview session owns navigation, window geometry, fullscreen and common commands; the image renderer owns decoding and inspection; the Quick Look renderer owns its current native preview item. Switching renderers releases the inactive renderer's resource, dismisses Peek, and keeps the existing window and its frame. Unsupported or unreadable files remain in the session with a controlled native or unavailable presentation, and navigation can continue.

Image inspection mode and manual magnification are retained while visiting Quick Look resources in the same preview session. Returning to image rendering recalculates Fit or Natural Fit for the current viewport, restores manual magnification within its limits, and centres the new image. A newly opened preview session starts with the existing Natural Fit default. Quick Look document, scroll and media state uses native defaults and is not retained per document.

Common preview commands take precedence in either renderer: **Space**, **Escape**, and **Command-W** dismiss; arrow keys navigate; **Control-Command-F** toggles fullscreen. Quick Look receives other keyboard, pointer, scrolling and media events. Image zoom, fit, Natural Fit, 1:1, Option-arrow panning, Command-D and Peek only apply while the image renderer is active. Quick Look may provide native media playback; replacing the item or closing the session clears the active item so playback can stop. Native provider behavior, supported formats, document scrolling and playback controls can vary by macOS version and installed providers. Actual file-format compatibility must be verified with representative resources.

## Image preview

Image resources use the dedicated renderer. Extensions are matched without regard to case. The preview waits up to 75 ms for orientation-corrected image metadata before presenting. If metadata arrives within that budget, it sizes the window to the image's 1:1 logical size when it fits; larger images use the available windowed screen area. Otherwise, it presents the provisional frame and freezes automatic frame sizing for that session. Moving or resizing the provisional window also cancels pending automatic sizing. Image assignment, zoom and navigation never resize the window. ImageIO creates a reduced representation up to 2048 pixels on its longest side for larger JPEG and PNG files, then automatically upgrades to full resolution. Small images decode directly at full resolution. Source-pixel geometry controls fit, zoom and pan throughout both stages; quality upgrades preserve inspection and window state. Decoding is asynchronous and serialized, with only the latest pending resource retained. Readable symbolic links are supported.

Click the **Name**, **Size**, or **Modified** column header to sort by that value. Click the same header again to reverse the order. Directories remain grouped before files, and the current selection stays with its file while rows move. The application-wide sort column and direction persist across launches; new directory navigation selects the first visible item in the effective order.

The image renderer starts in **Natural Fit**: it shows the whole image, never enlarging beyond 100%. **Fit to Viewport** can enlarge small images. When you actually resize the window, Natural Fit changes to Fit and the image continuously follows the viewport; manual magnification, including 1:1, stays unchanged. Programmatic resizing does not cause this change. The green titlebar button or **Control-Command-F** toggles native macOS fullscreen; fullscreen uses Fit so small images enlarge to the fullscreen viewport. The preview uses one regular NSWindow at normal window level and becomes key and main when presented. It stays visible on a solid near-black background during the Space transition; the image stays hidden until the final fullscreen viewport is laid out and the centred Fit is applied. Exiting fullscreen restores the previous windowed inspection mode. Escape exits fullscreen. Use **Command-2** for Natural Fit, **Command-0** for Fit to Viewport, and **Command-1** for pixel-accurate 1:1. **Command-Up/Down**, **Command-ö/ä**, and the zoom controls zoom in or out by 25%. Left and Up show the previous eligible resource; Right and Down show the next resource in the current folder's visible sort order and synchronise browser selection while attached. Image inspection mode and manual magnification are retained while crossing Quick Look resources; manual magnification is also preserved across image navigation, while automatic modes recalculate for each image. Option with any arrow pans in that direction across the preview canvas; empty space is allowed while the image remains reachable. Plain arrow keys remain resource navigation. Pinch to zoom, drag to pan, and double-click to switch between manual 1:1 and Natural Fit. Zooming preserves the inspected source location as the canvas changes. The Preview menu lists the arrow navigation bindings and Option-arrow panning. The indicator shows the current backing-pixel-relative magnification and its automatic mode. Supported magnification is 1% to 1600%, with lower automatic fit values permitted for exceptionally large images. At 100%, each source pixel maps to one display backing pixel, so a 2x Retina display uses half as many logical points per source pixel as a 1x display.

JPEG and PNG are raster preview candidates. RAW extensions recognised for preview eligibility are DNG, CR2, CR3, RAF, 3FR, FFF, NEF, NRW, ARW, ORF, RW2, PEF and IIQ. Recognition is extension-only and does not establish that a camera, file variant or macOS ImageIO/Core Image decoder combination is supported. None of these RAW extensions has verified camera/decoder compatibility in this workspace; see the [M2.4 verification report](docs/milestones/M2.4-VERIFICATION.md). For RAW files, Leið first requests an existing embedded camera preview without asking ImageIO to synthesize one from the RAW image. A usable embedded preview appears while remaining RAW development stays idle. **Command-D** (also listed in the Preview menu) explicitly requests native Core Image RAW development. Deliberate zoom-in, pinch magnification, double-click magnification or 1:1 inspection can request development once the embedded preview's pixel dimensions are insufficient for the current magnification. Opening, navigating, fitting, resizing, entering fullscreen and panning do not trigger it. If no embedded preview is available, Leið automatically tries RAW development so the resource can still be inspected.

Hold the unmodified **P** key for **Peek**, a pointer-following circular 100% source-relative loupe; it opens at the mouse pointer when it is over the displayed image and otherwise at the displayed image centre. Release P to dismiss it. Peek draws the visible crop from the current decoded representation inside the preview viewport and leaves the underlying zoom, pan, inspection mode and window unchanged. Reduced representations are shown at the intended source-relative magnification with a reduced-detail indicator; geometry that cannot be confirmed is labelled unverified. Developed RAW inspection geometry uses the actual rendered output dimensions. If an embedded RAW preview cannot provide source detail at 100%, Peek requests development through the existing serialized loading coordinator; releasing P does not cancel it, and an arriving developed representation updates the loupe in place. Focus loss, navigation, preview closure, and both fullscreen entry and exit dismiss Peek. Physical pixel-accuracy measurement remains deferred.

Native development uses the system's default camera rendering and can differ from the embedded camera preview in colour, white balance, film simulation, crop and lens correction. If development fails, an available embedded preview remains interactive. Automatic magnification and Peek requests do not retry failed development; **Command-D** explicitly retries. If both representations are unavailable, the preview shows a controlled error. Development uses the same serialized loading coordinator as JPEG and PNG, so only one expensive decode or development runs at a time and the latest pending request wins. Application-controlled decoded representations retain the existing estimated 512 MiB per-image and combined representation budgets; native decoder working memory is outside those estimates. Large or unsupported RAW resources may therefore remain at embedded-preview quality or be unavailable. No real photographic fixtures were available during implementation; camera compatibility and photographic performance are not claimed as verified. See the [M2.4 verification report](docs/milestones/M2.4-VERIFICATION.md) for the actual test status and remaining checks.

## Tracker module preview

MOD, XM, S3M and IT extensions are recognised case-insensitively and use a dedicated native tracker renderer in the same preview window. The classic case-insensitive `mod.` filename prefix is also recognised (for example, `mod.song`). Leið validates each resource with libxmp; name recognition does not guarantee every variant will load. A successfully loaded module starts automatically. The renderer shows title, format, duration, channels, patterns, samples and instruments when available.

Use the native Play/Pause and Stop controls or the Preview menu. **P** toggles playback, **S** stops and returns to the beginning, and **Option-Left/Right** seeks by about five seconds. The progress control also seeks. Seeking keeps playing or paused intent and discards queued audio from the old position. Playback uses stereo signed 16-bit PCM at 48 kHz, rendered in 4,096-frame buffers with at most three buffers (about 256 ms) queued. Module input is limited to 32 MiB. libxmp duration and seek positions are estimates; sample-accurate seeking is not claimed.

Tracker playback belongs to the active preview resource. Arrow navigation stops and releases the previous module before loading another. Detached previews continue playing their current module but do not navigate adjacent resources. Fullscreen does not restart playback. Space and Command-W close the preview and stop audio; Escape keeps the established fullscreen exit or windowed-dismiss behaviour. Switching among image, Quick Look and tracker renderers keeps the one preview window; image inspection state is retained while a tracker or Quick Look resource is active.

The SwiftPM package configures the full libxmp 4.7.4 source release as a static C target linked into the Leið executable. A clean build does not require Homebrew, a network fetch, CMake or a separately installed libxmp runtime. Upstream license, contributor and ProWizard notices are included in the repository and copied into the app bundle under `Contents/Resources/Licenses`; see [third-party notices](docs/licenses/THIRD_PARTY_NOTICES.md) and [the pinned source details](Dependencies/libxmp/UPSTREAM.md). The application bundle was blocked from being built on this host. Real module collections and audible format compatibility were not available for verification; automated controlled-output tests are not evidence of audible replay fidelity.

When the browser commits a different directory, an open preview detaches: its current resource and active rendering continue, while browser selection synchronisation and adjacent-resource navigation stop. Refreshing or resorting the same directory keeps the preview attached; explicitly previewing another browser item establishes a new attached context. Quick Look document and playback state is not persisted between resources or sessions. Image caching and zoom persistence between preview sessions are not supported. Physical pixel-accuracy verification is deferred; results depend on display configuration and suitable reference material.

## Current limitations

Leið remains read-only. It does not provide file operations, recursive search, filtering or tabs. Sort preferences persist application-wide; hidden-file visibility and navigation history last only for the current application session.

See the [product vision](docs/vision.md), [M0 specification](docs/milestones/M0.md), and [M1 specification](docs/milestones/M1.md).

## Performance and inspection baseline

The M2.6 measurement definitions, available observations, owner-operated procedures and pixel-accuracy distinctions are documented in the [performance baseline](docs/performance/BASELINE.md) and [M2.6 verification report](docs/milestones/M2.6-VERIFICATION.md). Generate deterministic directory and image references in a new temporary directory with `python3 scripts/generate-reference-fixtures.py /private/tmp/leid-reference-fixtures`; the lossless PNG set includes explicit checkerboard and horizontal/vertical one-pixel patterns, while a separate JPEG carries EXIF orientation for dedicated-renderer geometry checks. Add `--include-large-images` for 6000×4000 and 10000×8000 patterns. The generator refuses to overwrite an existing destination. No real RAW fixture or physical display-pixel result is included in the baseline.
