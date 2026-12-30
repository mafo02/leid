
# Leið — Product Vision

## 1. Introduction

Leið is a native macOS application for navigating, discovering,
inspecting and transforming local resources.

The name Leið originates from Icelandic and Old Norse, carrying
meanings associated with a path, way, route or journey.

Leið aims to combine the immediacy and composability of Unix
tools with the convenience and refinement of a native graphical
application.

It is primarily a personal productivity tool, developed
incrementally through practical everyday use.

## 2. Vision

Find. Navigate. Transform.

Leið should provide a coherent environment for:

- Navigating the filesystem.
- Discovering applications, files and directories.
- Inspecting content without opening external applications.
- Performing composable batch operations.
- Creating and reusing personal workflows.

Leið is not intended to reproduce every feature of Finder
or Spotlight.

Instead, it should provide a better experience for selected
everyday workflows.

## 3. Product capabilities

### 3.1 Browser

A fast, keyboard-oriented filesystem browser.

Potential capabilities:

- File and directory navigation.
- Single-pane and dual-pane layouts.
- Directory history.
- Bookmarks and project workspaces.
- Filtering and sorting.
- Multi-selection.
- File operations.
- Contextual actions.
- Editable filesystem paths.
- Developer-oriented filesystem metadata.

The browser should remain useful without requiring knowledge
of its more advanced capabilities.

### 3.2 Preview

A first-class content inspection capability.

Image inspection is a particularly important use case.

The image previewer should eventually support:

- Full-resolution image rendering.
- Continuous magnification.
- Trackpad pinch gestures.
- Panning.
- Fit-to-window mode.
- Pixel-accurate 1:1 magnification.
- Navigation between adjacent images.
- Optional preservation of zoom and position between images.
- Image metadata inspection.
- Colour-managed rendering.
- Responsive handling of large images.

Additional preview formats may include:

- Plain text.
- Source code.
- Markdown.
- PDF.
- Audio.
- Video.

Native macOS Quick Look may be used for formats where a
dedicated renderer provides insufficient additional value.

Preview functionality should be reusable across Leið.

### 3.3 Pipeline

A composable filesystem query and transformation capability.

The pipeline should bring the expressive power of Unix
pipelines into a graphical environment.

Conceptual operations include:

- source: establish an input collection.
- filter: select matching items.
- map: transform items or derive values.
- sort: establish processing order.
- each: perform an action on each item.

Additional operations may be introduced when justified by
practical use cases.

Example conceptual pipeline:

    source selection
    | filter extension == "png"
    | filter image.width >= 2048
    | map name = lower(name)
    | each rename(name)

This syntax is illustrative and does not constitute a
language specification.

The pipeline should operate on structured, typed items
rather than unstructured filename strings.

Read-only evaluation should be separated from operations
that modify the filesystem.

Users should be able to inspect intermediate results and
preview planned filesystem changes before execution.

### 3.4 Recipes

Reusable definitions of common workflows.

Recipes may eventually support:

- Persistent pipeline definitions.
- Parameterised operations.
- Invocation from the browser.
- Invocation from the launcher.
- Text-based representation.
- Version control.
- Command-line execution.

Recipes should emerge from the pipeline capability rather
than introduce a separate workflow engine prematurely.

### 3.5 Launcher

A lightweight alternative to the Spotlight user experience.

Potential capabilities:

- Global keyboard activation.
- Application discovery and launching.
- Fuzzy search.
- File and directory discovery.
- Project discovery.
- Contextual actions.
- Recipe invocation.
- Integration with the browser and previewer.

Leið may leverage existing macOS search infrastructure
rather than maintaining its own filesystem index.

## 4. Design principles

### 4.1 Native first

Prefer native macOS frameworks and platform conventions.

Introduce third-party dependencies only when they provide
clear and demonstrable value.

### 4.2 Local first

Core functionality must work without network connectivity.

Leið should not require:

- User accounts.
- Cloud services.
- API tokens.
- External AI services.
- Telemetry infrastructure.

### 4.3 Keyboard first

Frequently used operations should be accessible through
the keyboard.

Mouse and trackpad interaction must remain natural and
fully supported.

### 4.4 Responsive by design

The interface must remain responsive during filesystem
operations, metadata retrieval and content decoding.

Potentially expensive operations must not block the
main UI thread.

Cancellation and bounded resource consumption should
be considered when introducing asynchronous operations.

### 4.5 Composability

Capabilities should compose naturally.

The browser, launcher, previewer and pipeline should
share functionality where doing so provides concrete value.

Shared abstractions should emerge from implemented use
cases rather than speculative requirements.

### 4.6 Safety and predictability

Filesystem operations must be understandable and predictable.

Batch operations should support:

- Read-only evaluation.
- Execution previews.
- Conflict detection.
- Explicit execution.
- Progress reporting.
- Cancellation where practical.
- Operation outcome reporting.

Undo should be supported where technically feasible.

Leið must not imply that arbitrary filesystem operations
are atomic or universally reversible.

### 4.7 Visual restraint

The interface should prioritise content over decoration.

Prefer:

- Clear typography.
- Compact information density.
- Consistent spacing.
- Minimal visual noise.
- Native light and dark appearance.
- Subtle visual feedback.

Visual identity should complement functionality rather
than dominate it.

### 4.8 Progressive complexity

Start with the smallest useful implementation.

Introduce architectural boundaries, abstractions and
additional processes only when justified by actual needs.

Avoid building infrastructure for hypothetical future
requirements.

### 4.9 Performance through measurement

Performance should be evaluated through practical use
and reproducible measurements.

The initial reference platform is an Apple M1 MacBook Air.

Resource efficiency matters, including:

- Startup latency.
- Interaction latency.
- Memory consumption.
- Idle CPU consumption.
- Energy consumption.

Specific performance budgets will be established when
relevant functionality is implemented.

### 4.10 Resource-oriented interaction

Leið capabilities should operate on resources such as
files, directories, applications and collections. An
interaction context may provide a resource and useful
navigation or selection context, but it does not own the
resource itself. Capabilities should retain the resource
context they need when an originating browser or launcher
context changes.

### 4.11 Independent session lifecycles

Inspection, playback and other resource interactions may
outlive the browser action that started them. Their
lifecycle should depend on their active resource and user
intent rather than incidental changes to the originating
view. Sessions should remain understandable and bounded;
this principle does not imply a general session framework.

### 4.12 Contextual actions

Actions should be available near the resource or selection
they apply to, while remaining discoverable through native
menus and keyboard interaction. Context should inform an
action without requiring a global action registry or
command-palette architecture.

### 4.13 Composable operations

Operations should be small enough to combine into useful
workflows and should preserve clear inputs, outputs and
effects. Shared composition should emerge from implemented
use cases rather than a speculative component framework.

## 5. Initial technology direction

- Swift.
- AppKit.
- Swift Package Manager.
- Native macOS frameworks.
- Local application bundle.
- Terminal-oriented development workflow.
- Single repository.
- No third-party dependencies initially.

These choices may be revisited through explicit
architectural discussion.

## 6. Directional roadmap

| Milestone | Direction |
|-----------|-----------|
| M0 | Native application bootstrap |
| M1 | Minimal filesystem browser |
| M2 | Image preview |
| M3 | Everyday browser usability |
| M4 | File operations |
| M5 | Pipeline foundation |
| M6 | Interactive batch workspace |
| M7 | Launcher foundation |
| M8 | Integrated workflows |

Only the currently approved milestone constitutes an
implementation commitment.

Future milestones are directional and may be reordered,
split, replaced or removed.

## 7. Initial non-goals

- Complete replacement of Finder at the operating system level.
- Replacement of macOS Spotlight indexing infrastructure.
- Cross-platform compatibility.
- Cloud synchronisation.
- Plugin marketplace.
- Embedded AI assistant.
- General-purpose scripting language.
- Background daemon without demonstrated need.
- Custom rendering engine without demonstrated need.

## 8. Naming

| Context | Name |
|---------|------|
| Product | Leið |
| Repository | leid |
| Swift package | Leid |
| Application bundle | Leið.app |
| Bundle identifier | com.mafo02.leid |

User-facing naming should preserve the original spelling.

Technical identifiers should use ASCII where appropriate.

## 9. Development philosophy

Leið should become useful before it becomes comprehensive.

Each milestone should produce a working, verifiable
increment that can inform subsequent design decisions.

The project should remain small enough to understand,
maintain and evolve without unnecessary ceremony.
