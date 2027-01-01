# Leið performance baseline — M2.6

## Status and provenance

This document defines the first reproducible baseline procedure and records the measurements that were available in this workspace. The application workload measurements remain **unestablished** because the active Swift compiler cannot compile a package manifest against the installed macOS SDK. No application timing, memory, CPU or RAW result is inferred from fixture-generation time or old build products.

| Field | Value |
|---|---|
| Source baseline | accepted M2.5 `f0430e4c0c85eca76c17bc78e9e44fe70e7b35b5`; M2.6 measurement branch started at spec commit `6bc0e09ff8c187b9465c1827fdabe92befe5bc2c` |
| Reference hardware | MacBook Air `MacBookAir10,1`, Apple M1, 8 cores (4 performance, 4 efficiency), 16 GiB unified memory |
| OS | macOS 27.2.1, build 26B131 |
| Swift reported by `xcrun swift --version` | Apple Swift 6.4.4, build `6.4.4.3.6`, target arm64-apple-macosx27.2.0 |
| SDK/compiler identity reported by failed package manifest build | macOS SDK interfaces were built with Swift `6.4.4.3.15`; active compiler is `6.4.4.3.6` |
| Developer directory | `/Library/Developer/CommandLineTools`; Xcode is not installed in `/Applications` |
| Configuration | `swift build` default Debug; no comparable Release app measurement could be produced |
| Storage | `df -h .` reported 331 GiB available on the workspace volume during this run |
| Display | `system_profiler SPDisplaysDataType` reports the built-in Apple M1 GPU; it did not provide active display resolution or backing scale in the captured output |
| App measurement commit | Not available: source instrumentation could not be built or run |

The source revision for future comparable measurements must be the exact commit under test. Record external display arrangement, effective resolution, backing scale and macOS scaling mode with each graphical run. `system_profiler` output is not enough to establish physical panel pixel correspondence.

## Definitions and event evidence

Use the `com.mafo02.leid` unified logging subsystem. The M2.6 instrumentation adds these low-frequency events:

| Event | Meaning and limit |
|---|---|
| `startup_to_directory_presented` | AppDelegate construction through initial directory snapshot commit and table presentation. Includes initial enumeration. Not process-exec-to-first-pixel time. |
| `directory_enumerated` | Navigation request through the available directory snapshot. Includes filesystem enumeration, per-entry metadata and DirectoryReader's initial ordering. |
| `directory_sorted` | Browser's effective visible-order sorting and preview-resource list construction. |
| `directory_presented` | Navigation or refresh request through snapshot commit, effective sorting, table reload and presentation state update. This is the end-to-end browser result; do not add it to component durations. |
| `browser_sort_presented` | User sort request through reordered rows and selection restoration. Includes table presentation. |
| `metadata_ready` | Image request metadata operation duration and orientation-corrected source dimensions. |
| `decode_ready` | One serialized raster/embedded preview/development operation's elapsed time, output dimensions and estimated decoded bytes. |
| `initial_representation_ready`, `full_representation_ready`, `raw_embedded_acquisition`, `raw_development_ready` | Existing coordinator stage events. `raw_development_ready` reports `decoder_elapsed_ms` from the native development call path; `raw_development_applied` separately reports time from the development request to main-actor representation application. Neither establishes compositor-visible readiness. |
| `representation_applied` | Main-actor application of an image representation, including renderer-activation-to-application duration, representation type/quality, output dimensions and estimated allocation. For a RAW development request, use the separate `raw_development_applied` duration. |
| `preview_window_presented` | Time to `makeKeyAndOrderFront`; this is ordering, not proof that the compositor displayed pixels. `metadata_available=false` identifies the 75 ms presentation-budget fallback or metadata failure. |
| `quicklook_item_assigned` | Correlated request ID and request-to-assignment duration. It is not Quick Look render readiness. |
| Existing `decode_concurrency`, cancellation, obsolete-result and renderer lifecycle events | Use to characterise active expensive operation count, request rejection, renderer changes and disposal. |

Elapsed durations use `ContinuousClock`. IDs correlate a request's events without including paths or user resource names. Process memory, native decoder/Quick Look working allocations and OS-level CPU use must be collected separately; Leið's 512 MiB decoded-representation budget is not a process memory cap.

Collect events during a workload with:

```sh
log stream --style compact --level debug --predicate 'subsystem == "com.mafo02.leid"'
```

Use `--level debug` to retain both `info` measurement events and `debug` lifecycle/cancellation/concurrency events such as `decode_concurrency`, `renderer_deactivated`, `request_cancelled` and `obsolete_result_rejected`. The newer browser, metadata, decode, representation-application, RAW development and Quick Look assignment measurement records are emitted at `info`; an `--level info` stream would omit the debug-level context needed for cancellation and resource-lifecycle characterization.

Keep raw exports private. Remove names and paths before sharing. Capture process memory with Activity Monitor or Instruments and name the metric (for example, Activity Monitor Memory or physical footprint); do not silently substitute one memory metric for another. Use Activity Monitor's process CPU observation or Instruments for CPU. For application-controlled retained bytes, use decoded allocation values and the existing coordinator snapshot/test hooks.

## Available measurements

No Leið runtime observations are recorded because this workspace's compiler/SDK mismatch prevented building the M2.6 source and tests. The following fixture-tool measurements are reproducibility checks, not application performance results:

| Workload | Observations | Result |
|---|---:|---|
| Generate all standard directory and image fixtures | 1 | 3.99 s wall, 2.45 s user CPU, 1.50 s system CPU; `/usr/bin/time -p` on the reference MacBook Air |
| Generated fixture output | 1 | `du -sh`: 81M as reported by macOS; 20,000 top-level entries in the large-directory fixture |
| Repeatability and safety | 2 | Two runs of the complete current standard generator, including the sips-generated JPEG, were byte-for-byte identical; reusing an existing destination was rejected without replacing its contents |
| Reference pattern validation | 1 | Explicit checkerboard, horizontal one-pixel lines and vertical one-pixel lines decoded to their expected alternating pixel values |
| Orientation fixtures | 1 | `file` identified the dedicated-renderer JPEG as 800×600 with EXIF orientation upper-right (6); TIFF raw dimensions 800×600 and orientation 6 were reported by `tiffinfo` |
| Other fixture geometry | 1 | PNG small: 640×480; transparent-pattern PNG: 1200×800 |

Each is a single observation and is not summarized as a median or representative application value. Standard fixture generation writes 21,100 directory entries (the three fixture sizes total 21,100 entries, including directories) plus nine synthetic images. Directories include regular files, subdirectories, deterministic size patterns, timestamps and Unicode names. Lossless PNG references include dedicated checkerboard, horizontal-line and vertical-line patterns, coordinate/grid lines, asymmetric corner markers and transparency. The TIFF preserves an orientation tag; the JPEG carries EXIF orientation 6 and exercises the dedicated Leið image renderer. The JPEG is only for routing/orientation verification, not exact pixel comparison. `--include-large-images` additionally creates 6000×4000 and 10000×8000 PNG patterns and is intentionally excluded from the standard generator timing above. The JPEG is encoded with macOS `sips`; no third-party package is used.

## Application observations

| Category | Observed values |
|---|---|
| Startup/idle process memory and CPU | Not measured; no fresh M2.6 app could be built and launched |
| 100/1,000/20,000-entry directory enumeration, sorting and presentation | Not measured |
| Name/size/modified ascending and descending sort | Not measured |
| Refresh with unchanged, added and removed entries | Not measured |
| Small and progressive raster readiness | Not measured |
| Decode concurrency, cancellation and rapid navigation | Not measured in this run |
| RAW embedded preview and native development | Not available; no owner-provided photographic fixtures |
| Repeated raster cycles and repeated RAW development | Not measured |
| Image → Quick Look → image, mixed resources and detached preview | Not measured |
| Leið vs native Quick Look visible readiness/memory | Not measured; provider content readiness and service memory need separate observation |
| 100% inspection and Peek visible pixels | Not measured on the display |

Do not treat the old `build/Leið.app` bundle or `.build/debug/LeidApp` already present in the workspace as an M2.6 build. `./scripts/run.sh` does not rebuild it; on this host LaunchServices returned `kLSNoExecutableErr` despite the bundle path containing an executable file.

## Reproduction procedure

1. Record the exact Git commit (`git rev-parse HEAD`), hardware, OS, `xcrun swift --version`, active developer directory, build configuration, available storage, external displays, backing scales, filesystem type and whether fixtures reside on internal storage. State whether resource cache state is unknown, warm or otherwise established; launching a new process does not make storage cold.
2. Generate fixtures into a new isolated temporary directory. The generator refuses to replace an existing destination:

   ```sh
   python3 scripts/generate-reference-fixtures.py /private/tmp/leid-m26-fixtures
   # Optional large raster patterns:
   python3 scripts/generate-reference-fixtures.py /private/tmp/leid-m26-fixtures-large --include-large-images
   ```

   Do not point the generator at a user directory. Keep generated fixtures out of Git.
3. Use a Release build for primary timing. Run the established tests and build commands first, then build/launch the exact tested source. Keep Debug observations in a separate table. If the machine cannot produce a comparable Release build, state the blocker and do not compare Debug to Release.
4. For inexpensive browser configurations collect five observations each for startup, 100/1,000/20,000 entries, each sort column/direction and refresh cases. Record raw individual event durations, median/min/max, item count and selection outcome. `directory_enumerated`, `directory_sorted`, `browser_sort_presented` and `directory_presented` have overlapping scopes; report each as a component or end-to-end metric without summing overlaps.
5. For small and large raster resources collect five observations each for first request in a process, later resources, repeated same-resource use and different-resource navigation. Preserve metadata, first representation, full representation and application events separately. Run rapid navigation/cancellation cases and report peak `decode_concurrency`.
6. With each owner-provided RAW fixture, record anonymized ID, extension, size, source dimensions, embedded dimensions, developed dimensions, trigger, allocation and development outcome. Take three observations for initial characterization (five preferred where practical). Do not infer camera compatibility from extension recognition.
7. For resource use, measure startup idle baseline, peak during workload, immediate post-dismissal and a fixed 60-second settling observation. Run at least 20 raster preview/dismiss cycles and preferably five RAW develop/dismiss cycles. Repeat once where feasible. Report process footprint, resident memory and Leið allocation as different metrics. A stable nonzero residual or native cache is not a leak.
8. Perform 10 alternating Leið/Quick Look observations for each identical available JPEG/PDF workload where practical; at minimum collect three if manual workload is expensive. Time item assignment separately from first manually observed useful content. Record the observer and stopwatch/screen-recording method. Do not compare Quick Look provider-process memory to Leið process memory as if they were the same process boundary.
9. Run the pixel-accuracy procedures in the M2.6 verification report at both 1× and 2× backing scales if available. Record application geometry separately from screenshot/backing-pixel comparison and from physical display panel pixels.

For short series report individual observations plus median, minimum and maximum. Three observations are an explicitly reduced initial baseline; five are preferred. Do not publish p95/p99 or other tail claims from small samples. Record visible latency as owner-observed if compositor output is not directly instrumented.

## Quick Look comparison limits

Quick Look assignment and `makeKeyAndOrderFront` are instrumentable in Leið, but native provider rendering completion is opaque. For fair observations, alternate Leið and Quick Look order, use the same local resource and define “first useful visible preview” before timing. Keep an embedded RAW preview distinct from a developed RAW image. Quick Look's provider/service memory is not necessarily in the Leið process. No comparative observations have been made here, so no performance superiority claim is made.
