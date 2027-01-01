// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Leid",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "CLibXMP",
            path: "Sources/CLibXMP",
            exclude: [
                "src/depackers/ice_unpack_fn.c",
                "src/depackers/lhasa/bit_stream_reader.c",
                "src/depackers/lhasa/lh_new_decoder.c",
                "src/depackers/lhasa/pma_common.c",
                "src/depackers/lhasa/tree_decode.c"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("LIBXMP_STATIC"),
                .define("_REENTRANT"),
                .define("HAVE_DIRENT"),
                .define("HAVE_FNMATCH"),
                .define("HAVE_MKSTEMP"),
                .define("HAVE_POWF"),
                .define("HAVE_UMASK")
            ]
        ),
        .executableTarget(
            name: "LeidApp",
            dependencies: ["CLibXMP"],
            path: "Sources/LeidApp"
        ),
        .testTarget(
            name: "LeidAppTests",
            dependencies: ["LeidApp"],
            path: "Tests/LeidAppTests"
        )
    ]
)
