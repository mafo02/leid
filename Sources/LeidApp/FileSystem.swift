import Foundation
import CoreFoundation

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

enum BrowserSelection {
    static func reconcile(_ selectedURLs: Set<URL>, with visibleItems: [FileItem]) -> Set<URL> {
        selectedURLs.intersection(Set(visibleItems.map(\.url)))
    }

    static func firstVisibleURL(in items: [FileItem], sortedBy sortState: BrowserSortState) -> URL? {
        sortState.sorted(items).first?.url
    }
}

enum BrowserSortColumn: String, Equatable {
    case name
    case size
    case modified
}

struct BrowserSortPreference: Equatable {
    let column: BrowserSortColumn
    let ascending: Bool
}

struct SortPreferenceStore {
    static let columnKey = "browser.sort.column"
    static let directionKey = "browser.sort.ascending"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> BrowserSortPreference {
        let rawDirection = defaults.object(forKey: Self.directionKey) as? NSNumber
        guard let rawColumn = defaults.string(forKey: Self.columnKey),
              let column = BrowserSortColumn(rawValue: rawColumn),
              let rawDirection, CFGetTypeID(rawDirection) == CFBooleanGetTypeID() else {
            return BrowserSortPreference(column: .name, ascending: true)
        }
        return BrowserSortPreference(column: column, ascending: rawDirection.boolValue)
    }

    func save(_ preference: BrowserSortPreference) {
        defaults.set(preference.column.rawValue, forKey: Self.columnKey)
        defaults.set(preference.ascending, forKey: Self.directionKey)
    }
}

struct BrowserSortState: Equatable {
    private(set) var column: BrowserSortColumn = .name
    private(set) var ascending = true

    init(column: BrowserSortColumn = .name, ascending: Bool = true) {
        self.column = column
        self.ascending = ascending
    }

    var preference: BrowserSortPreference { BrowserSortPreference(column: column, ascending: ascending) }

    mutating func update(columnKey: String?, ascending: Bool) {
        guard let columnKey, let column = BrowserSortColumn(rawValue: columnKey) else { return }
        self.column = column
        self.ascending = ascending
    }

    func sorted(_ items: [FileItem]) -> [FileItem] {
        items.sorted(by: orderedBefore)
    }

    private func orderedBefore(_ lhs: FileItem, _ rhs: FileItem) -> Bool {
        if lhs.isBrowsableDirectory != rhs.isBrowsableDirectory {
            return lhs.isBrowsableDirectory
        }

        let comparison: ComparisonResult
        switch column {
        case .name:
            comparison = lhs.displayName.localizedStandardCompare(rhs.displayName)
        case .size:
            comparison = compareOptional(lhs.fileSize, rhs.fileSize)
        case .modified:
            comparison = compareOptional(lhs.modificationDate, rhs.modificationDate)
        }
        if comparison != .orderedSame {
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }

        let nameComparison = lhs.displayName.localizedStandardCompare(rhs.displayName)
        if nameComparison != .orderedSame { return nameComparison == .orderedAscending }
        return lhs.url.path.compare(rhs.url.path, options: [.literal]) == .orderedAscending
    }

    private func compareOptional<Value: Comparable>(_ lhs: Value?, _ rhs: Value?) -> ComparisonResult {
        switch (lhs, rhs) {
        case let (left?, right?):
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
            return .orderedSame
        case (nil, nil): return .orderedSame
        case (nil, _?): return .orderedDescending
        case (_?, nil): return .orderedAscending
        }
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
        try Task.checkCancellation()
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
            try Task.checkCancellation()
            do {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey,
                                                              .isSymbolicLinkKey, .fileSizeKey,
                                                              .contentModificationDateKey, .isHiddenKey])
                try Task.checkCancellation()
                let isLink = values.isSymbolicLink == true
                let hidden = url.lastPathComponent.hasPrefix(".") || values.isHidden == true
                guard showHidden || !hidden else { continue }

                var linkTargetIsDirectory: ObjCBool = false
                let targetIsDirectory = isLink
                    ? FileManager.default.fileExists(atPath: url.resolvingSymlinksInPath().path, isDirectory: &linkTargetIsDirectory) && linkTargetIsDirectory.boolValue
                    : values.isDirectory == true
                try Task.checkCancellation()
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
                if error is CancellationError { throw error }
                try Task.checkCancellation()
                // A disappearing or unreadable child should not hide the rest of the snapshot.
                let isDotHidden = url.lastPathComponent.hasPrefix(".")
                guard showHidden || !isDotHidden else { continue }
                items.append(FileItem(
                    url: normalizedFileURL(url),
                    displayName: url.lastPathComponent,
                    kind: .other,
                    fileSize: nil,
                    modificationDate: nil,
                    isHidden: isDotHidden,
                    isSymbolicLink: false,
                    isBrowsableDirectory: false
                ))
            }
        }

        try Task.checkCancellation()
        items.sort(by: orderedBefore)
        try Task.checkCancellation()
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

    enum Direction: Equatable, Sendable { case new, back, forward }
}

struct BrowserRequest: Equatable, Sendable {
    let id: UUID
    let directory: URL
    let direction: NavigationHistory.Direction?
    let showsHiddenItems: Bool
    let selectsFirstItem: Bool
}

struct BrowserState: Sendable {
    private(set) var history: NavigationHistory
    private(set) var snapshot: DirectorySnapshot?
    private(set) var selectedURLs: Set<URL> = []
    private(set) var showsHiddenItems = false
    private(set) var activeRequest: BrowserRequest?

    init(current: URL) {
        history = NavigationHistory(current: current)
    }

    mutating func beginRequest(to directory: URL,
                               direction: NavigationHistory.Direction? = nil,
                               showsHiddenItems: Bool? = nil,
                               selectsFirstItem: Bool = false) -> BrowserRequest {
        let request = BrowserRequest(
            id: UUID(),
            directory: normalizedFileURL(directory),
            direction: direction,
            showsHiddenItems: showsHiddenItems ?? self.showsHiddenItems,
            selectsFirstItem: selectsFirstItem
        )
        activeRequest = request
        return request
    }

    mutating func updateSelection(_ urls: Set<URL>) {
        selectedURLs = BrowserSelection.reconcile(urls, with: snapshot?.items ?? [])
    }

    @discardableResult
    mutating func commit(_ snapshot: DirectorySnapshot, for requestID: UUID) -> Bool {
        guard let request = activeRequest, request.id == requestID else { return false }
        guard sameFileLocation(snapshot.directory, request.directory) else { return false }
        if let direction = request.direction {
            history.commit(snapshot.directory, as: direction)
        }
        self.snapshot = snapshot
        showsHiddenItems = request.showsHiddenItems
        if request.direction != nil {
            selectedURLs = []
            if request.selectsFirstItem, let first = snapshot.items.first {
                selectedURLs.insert(first.url)
            }
        } else {
            selectedURLs = BrowserSelection.reconcile(selectedURLs, with: snapshot.items)
        }
        activeRequest = nil
        return true
    }

    @discardableResult
    mutating func fail(requestID: UUID) -> Bool {
        guard activeRequest?.id == requestID else { return false }
        activeRequest = nil
        return true
    }
}

struct PathEditingState: Equatable, Sendable {
    private(set) var draft: String?

    var isEditing: Bool { draft != nil }

    mutating func begin(with value: String) {
        draft = value
    }

    mutating func updateDraft(_ value: String) {
        guard isEditing else { return }
        draft = value
    }

    mutating func endEditing() {
        draft = nil
    }

    mutating func submit(_ value: String) -> String {
        draft = nil
        return value
    }

    mutating func cancel(committedPath: String) -> String {
        draft = nil
        return committedPath
    }

    func locationDidChange(to committedPath: String) -> String? {
        isEditing ? nil : committedPath
    }
}
