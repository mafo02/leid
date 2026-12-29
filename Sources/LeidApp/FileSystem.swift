import Foundation

enum FileItemKind: Equatable, Sendable {
    case regularFile
    case directory
    case package
    case symbolicLink
    case other
}

struct FileItem: Identifiable, Equatable, Sendable {
    let url: URL
    let displayName: String
    let kind: FileItemKind
    let fileSize: Int64?
    let modificationDate: Date?
    let isHidden: Bool
    let isSymbolicLink: Bool
    let isBrowsableDirectory: Bool

    var id: URL { url }
}

struct DirectorySnapshot: Sendable {
    let directory: URL
    let items: [FileItem]

    var visibleCount: Int { items.count }
}

func normalizedFileURL(_ url: URL) -> URL {
    URL(fileURLWithPath: url.path).standardizedFileURL
}

func sameFileLocation(_ lhs: URL, _ rhs: URL) -> Bool {
    func path(_ url: URL) -> String {
        let value = url.standardizedFileURL.path
        return value.count > 1 && value.hasSuffix("/") ? String(value.dropLast()) : value
    }
    return path(lhs) == path(rhs)
}

struct DirectoryRequestTracker: Sendable {
    private(set) var currentID: UUID?

    mutating func begin() -> UUID {
        let id = UUID()
        currentID = id
        return id
    }

    func isCurrent(_ id: UUID) -> Bool { currentID == id }
}

enum BrowserSelection {
    static func reconcile(_ selectedURLs: Set<URL>, with visibleItems: [FileItem]) -> Set<URL> {
        selectedURLs.intersection(Set(visibleItems.map(\.url)))
    }
}

enum DirectoryReaderError: LocalizedError {
    case notFound
    case notDirectory

    var errorDescription: String? {
        switch self {
        case .notFound: "The selected location does not exist or is unavailable."
        case .notDirectory: "The selected location is not a directory."
        }
    }
}

enum DirectoryReader {
    static func read(_ directory: URL, showHidden: Bool = false) throws -> DirectorySnapshot {
        let directory = normalizedFileURL(directory)
        var directoryFlag: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &directoryFlag) else {
            throw DirectoryReaderError.notFound
        }
        guard directoryFlag.boolValue else {
            throw DirectoryReaderError.notDirectory
        }

        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
                                         .fileSizeKey, .contentModificationDateKey, .isHiddenKey],
            options: []
        )

        var items: [FileItem] = []
        items.reserveCapacity(urls.count)
        for url in urls {
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey,
                                                              .isSymbolicLinkKey, .fileSizeKey,
                                                              .contentModificationDateKey, .isHiddenKey])
                let isLink = values.isSymbolicLink == true
                let hidden = url.lastPathComponent.hasPrefix(".") || values.isHidden == true
                guard showHidden || !hidden else { continue }

                var linkTargetIsDirectory: ObjCBool = false
                let targetIsDirectory = isLink
                    ? FileManager.default.fileExists(atPath: url.resolvingSymlinksInPath().path, isDirectory: &linkTargetIsDirectory) && linkTargetIsDirectory.boolValue
                    : values.isDirectory == true
                let kind: FileItemKind
                if isLink {
                    kind = .symbolicLink
                } else if targetIsDirectory && values.isPackage == true {
                    kind = .package
                } else if targetIsDirectory {
                    kind = .directory
                } else if values.isDirectory == false {
                    kind = .regularFile
                } else {
                    kind = .other
                }

                items.append(FileItem(
                    url: normalizedFileURL(url),
                    displayName: url.lastPathComponent,
                    kind: kind,
                    fileSize: targetIsDirectory ? nil : values.fileSize.map(Int64.init),
                    modificationDate: values.contentModificationDate,
                    isHidden: hidden,
                    isSymbolicLink: isLink,
                    isBrowsableDirectory: isLink && targetIsDirectory || kind == .directory
                ))
            } catch {
                // A disappearing or unreadable child should not hide the rest of the snapshot.
                items.append(FileItem(
                    url: normalizedFileURL(url),
                    displayName: url.lastPathComponent,
                    kind: .other,
                    fileSize: nil,
                    modificationDate: nil,
                    isHidden: url.lastPathComponent.hasPrefix("."),
                    isSymbolicLink: false,
                    isBrowsableDirectory: false
                ))
            }
        }

        items.sort(by: orderedBefore)
        return DirectorySnapshot(directory: directory, items: items)
    }

    static func orderedBefore(_ lhs: FileItem, _ rhs: FileItem) -> Bool {
        if lhs.isBrowsableDirectory != rhs.isBrowsableDirectory {
            return lhs.isBrowsableDirectory
        }
        let comparison = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if comparison != .orderedSame { return comparison == .orderedAscending }
        return lhs.url.path.compare(rhs.url.path, options: [.literal]) == .orderedAscending
    }
}

enum BrowserPath {
    static func resolve(_ input: String, relativeTo currentDirectory: URL,
                        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        let expanded: String
        if input == "~" {
            expanded = homeDirectory.path
        } else if input.hasPrefix("~/") {
            expanded = homeDirectory.appendingPathComponent(String(input.dropFirst(2))).path
        } else {
            expanded = input
        }
        let candidate = expanded.hasPrefix("/")
            ? URL(fileURLWithPath: expanded)
            : currentDirectory.appendingPathComponent(expanded)
        return normalizedFileURL(candidate)
    }
}

struct NavigationHistory: Equatable, Sendable {
    private(set) var current: URL
    private(set) var backward: [URL] = []
    private(set) var forward: [URL] = []

    init(current: URL) {
        self.current = normalizedFileURL(current)
    }

    mutating func commit(_ destination: URL, as direction: Direction = .new) {
        let destination = normalizedFileURL(destination)
        guard !sameFileLocation(destination, current) else { return }
        switch direction {
        case .new:
            backward.append(current)
            forward.removeAll()
        case .back:
            guard backward.last.map({ sameFileLocation($0, destination) }) == true else { return }
            backward.removeLast()
            forward.append(current)
        case .forward:
            guard forward.last.map({ sameFileLocation($0, destination) }) == true else { return }
            forward.removeLast()
            backward.append(current)
        }
        current = destination
    }

    var backDestination: URL? { backward.last }
    var forwardDestination: URL? { forward.last }

    enum Direction: Sendable { case new, back, forward }
}
