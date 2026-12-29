
# AGENTS.md

## 1. Project

Leið is a native macOS productivity application focused on
filesystem navigation, content inspection, composable batch
operations and application discovery.

Repository:

    https://github.com/mafo02/leid

Read `docs/vision.md` before implementing functionality.

## 2. Authority

The following sources govern implementation:

1. Explicit instructions from the project owner.
2. This document.
3. The approved milestone specification.
4. Accepted architectural decisions.
5. Existing implementation and tests.
6. Product vision and directional roadmap.

If requirements conflict or are materially ambiguous,
request clarification rather than silently making a
significant architectural decision.

The product vision is not an implementation backlog.

## 3. Milestone discipline

Implement only the currently requested milestone.

Do not:

- Implement future milestones.
- Introduce speculative abstractions.
- Create placeholder modules for future capabilities.
- Add unrelated features.
- Perform unrelated refactoring.
- Introduce dependencies without approval.
- Change accepted architectural decisions without approval.

Small implementation decisions within the approved scope
may be made independently.

Material deviations must be discussed with the project
owner before implementation.

## 4. Technology

The initial technology direction is:

- Swift.
- AppKit.
- Swift Package Manager.
- Native macOS frameworks.
- Apple Silicon as the primary runtime platform.

Use the installed stable Swift toolchain.

Do not introduce:

- Electron.
- Web-based UI frameworks.
- Third-party UI frameworks.
- External runtime services.
- Third-party package dependencies.

Exceptions require explicit approval.

Prefer the standard library and native Apple frameworks.

## 5. Architecture

Keep the architecture proportional to the implemented
functionality.

Prefer:

- Clear responsibilities.
- Explicit ownership of state.
- Small, understandable components.
- Composition over unnecessary inheritance.
- Value types where appropriate.
- Testable non-UI logic.
- Explicit error handling.

Avoid:

- Speculative service layers.
- Generic plugin infrastructure.
- Dependency injection frameworks.
- Event buses without demonstrated need.
- Background daemons without demonstrated need.
- Premature modularisation.
- Abstractions with only hypothetical consumers.

Introduce package targets and architectural boundaries
when justified by implemented functionality.

## 6. macOS integration

Use supported public macOS APIs.

Do not require:

- Disabling System Integrity Protection.
- Private Apple frameworks.
- Root privileges.
- Unnecessary accessibility permissions.
- Unnecessary Full Disk Access.

Request additional permissions only when required by
approved functionality.

Respect native application lifecycle, window behaviour
and system appearance.

## 7. Concurrency and responsiveness

UI state and AppKit interactions must be managed on
the main actor as appropriate.

Potentially expensive work must not block the UI thread.

Examples include:

- Filesystem enumeration.
- Metadata extraction.
- Image decoding.
- Content hashing.
- Batch filesystem operations.

Prefer structured concurrency.

Introduce cancellation and bounded concurrency when
required by the workload.

Do not introduce asynchronous infrastructure where
synchronous execution is sufficient and inexpensive.

## 8. Filesystem safety

Never perform destructive operations implicitly.

When implementing filesystem functionality:

- Use structured URLs and filesystem APIs.
- Do not construct shell commands from filenames.
- Handle spaces and Unicode filenames correctly.
- Handle errors explicitly.
- Respect filesystem permissions.
- Consider symbolic links explicitly.
- Do not silently overwrite existing files.
- Do not silently discard failed operations.

Use isolated temporary directories for automated tests
that modify the filesystem.

Never run destructive tests against real user directories.

## 9. Dependencies

The project initially has no third-party dependencies.

Before proposing a dependency, establish:

- The problem it solves.
- Why native frameworks are insufficient.
- Maintenance implications.
- Licensing implications.
- Runtime and build implications.

Do not add the dependency without approval.

## 10. Coding conventions

Use idiomatic Swift.

Prefer descriptive names and straightforward control flow.

Avoid unnecessary comments that merely restate code.

Document:

- Non-obvious behaviour.
- Important invariants.
- Platform-specific constraints.
- Intentional trade-offs.
- Public interfaces where documentation provides value.

Use ASCII technical identifiers.

Preserve the product name Leið in user-facing text.

## 11. Testing

Every milestone must include appropriate verification.

Use automated tests for deterministic, testable behaviour.

Use documented manual verification for graphical behaviour
that cannot reasonably be covered by automated tests.

Do not:

- Remove tests to make a build pass.
- Weaken assertions without justification.
- Substitute unrelated tests for milestone verification.
- Claim that unexecuted tests passed.
- Introduce meaningless tests solely to increase coverage.

Test failures must be investigated and resolved or
explicitly reported.

## 12. Build and development workflow

The project must support terminal-oriented development.

Standard commands established by M0:

    swift build
    swift test
    ./scripts/build.sh
    ./scripts/run.sh

Do not make the Xcode graphical application a mandatory
part of the development workflow.

The installed Apple development toolchain may be required.

Generated build products must not be committed.

## 13. Git workflow

Unless instructed otherwise:

- Start from the current main branch.
- Create a dedicated milestone branch.
- Keep changes scoped to the milestone.
- Use clear commit messages.
- Push the completed milestone branch.
- Report the branch and commit SHA.

Suggested branch naming:

    milestone/m0
    milestone/m1
    milestone/m2

Do not merge into main without explicit approval.

Do not force-push, rewrite shared history or delete
unrelated branches.

Preserve existing uncommitted changes.

Use a separate Git worktree when appropriate to avoid
interference with other active development.

## 14. Definition of done

A milestone is complete only when:

- All required functionality is implemented.
- All acceptance criteria are satisfied.
- The implementation builds successfully.
- Relevant automated tests pass.
- Required manual verification has been performed or
  explicitly identified as outstanding.
- Documentation is updated.
- No unintended generated files are committed.
- The implementation is committed.
- The milestone branch is pushed when requested.

Do not stop after creating scaffolding or partial
implementation.

Do not report completion if acceptance criteria remain
unsatisfied.

If blocked, report the actual blocker and the current
implementation state.

## 15. Completion report

Provide a concise report containing:

- Milestone identifier.
- Implementation summary.
- Branch name.
- Commit SHA.
- Build verification.
- Automated test results.
- Manual verification results or outstanding checks.
- Known limitations.
- Deviations from the specification.
- Remaining blockers.

Distinguish verified results from assumptions.

## 16. Resource efficiency

Keep implementation and verification focused.

Avoid:

- Repeated repository-wide analysis without need.
- Repeated full builds when targeted verification suffices.
- Unnecessary exploratory implementations.
- Large unrelated changes.
- Excessively verbose progress reports.
- Repeatedly reading unchanged documents.

Run complete milestone verification before reporting
completion.

Resource efficiency must not compromise correctness.

## 17. Guiding principle

Implement the smallest complete solution that satisfies
the approved milestone.


## Keyboard layout independence

Leið must support non-US keyboard layouts naturally.

The Swedish keyboard layout is the initial reference
for international keyboard compatibility.

When designing keyboard interactions:

- Prefer directional keys for navigation.
- Prefer letter-based command shortcuts.
- Avoid US-specific punctuation shortcuts.
- Respect native text-editing conventions.
- Do not assume US physical key positions.
- Expose frequently used actions through menus
  or other discoverable interface elements.

Keyboard shortcuts must be evaluated for practical
usability, not merely technical availability.

Do not introduce a configurable keybinding framework
until explicitly required by an approved milestone.
