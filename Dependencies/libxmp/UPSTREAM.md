# Vendored libxmp source

- Upstream: <https://github.com/libxmp/libxmp>
- Release: 4.7.4, upstream release tag `libxmp-4.7.4`
- Source archive: <https://github.com/libxmp/libxmp/releases/download/libxmp-4.7.4/libxmp-4.7.4.tar.gz>
- SHA-256: `a25583aa3b031c78ba0b4e83387fa596fb05742622e60f60d1540ee2af79b8d9`
- Selection: full libxmp, not libxmp-lite
- Build: unmodified upstream `src` C sources and `include/xmp.h` are vendored under `Sources/CLibXMP` and compiled as a SwiftPM C target. The Leið-specific `LeidXMPBridge.c` is separate from upstream source.

The upstream source archive was verified against its published release
checksum before extraction. Upstream C source and headers have whitespace-only
normalization for repository checks; replay algorithms were not changed. The
vendored subset omits upstream build-system files, docs, tests and libxmp-lite
sources; it includes the full-library core, ProWizard loaders and depackers
selected by the release's full-library CMake source list. Five helper `.c`
files that upstream textually includes from other translation units are
retained for those includes and excluded from separate SwiftPM compilation.
Required copyright and licensing notices are retained in `docs/licenses/` and copied
into the application bundle by `scripts/build.sh`.

Because source is included in the repository, a clean checkout does not need
Homebrew, network access, CMake, or a separately installed libxmp runtime.
