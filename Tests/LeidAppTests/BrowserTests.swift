import Foundation
import Testing
@testable import LeidApp

@Test func directoryReaderListsOnlyImmediateItemsAndHandlesNamesAndMetadata() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let nested = root.appendingPathComponent("Folder")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
    try Data("abcde".utf8).write(to: root.appendingPathComponent("space name.txt"))
    try Data("unicode".utf8).write(to: root.appendingPathComponent("leið 🐈.txt"))
    try Data("nested".utf8).write(to: nested.appendingPathComponent("inside.txt"))
    try Data("hidden".utf8).write(to: root.appendingPathComponent(".secret"))

    let snapshot = try DirectoryReader.read(root)
    #expect(snapshot.items.map(\.displayName).contains("space name.txt"))
    #expect(snapshot.items.map(\.displayName).contains("leið 🐈.txt"))
    #expect(snapshot.items.map(\.displayName).contains("Folder"))
    #expect(!snapshot.items.map(\.displayName).contains("inside.txt"))
    #expect(!snapshot.items.map(\.displayName).contains(".secret"))
    #expect(snapshot.items.first(where: { $0.displayName == "space name.txt" })?.fileSize == 5)
    #expect(snapshot.items.first(where: { $0.displayName == "Folder" })?.isBrowsableDirectory == true)
    #expect(try DirectoryReader.read(root, showHidden: true).items.contains { $0.displayName == ".secret" && $0.isHidden })

    let empty = root.appendingPathComponent("Empty")
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
    #expect(try DirectoryReader.read(empty).items.isEmpty)
}

@Test func directoryReaderIdentifiesLinksAndPackages() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let target = root.appendingPathComponent("Target")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
    let link = root.appendingPathComponent("Folder Link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    let brokenLink = root.appendingPathComponent("Broken Link")
    try FileManager.default.createSymbolicLink(at: brokenLink, withDestinationURL: root.appendingPathComponent("Missing"))
    let app = root.appendingPathComponent("Example.app")
    try FileManager.default.createDirectory(at: app, withIntermediateDirectories: false)

    let items = try DirectoryReader.read(root, showHidden: true).items
    #expect(items.first(where: { $0.displayName == "Folder Link" })?.isSymbolicLink == true)
    #expect(items.first(where: { $0.displayName == "Folder Link" })?.isBrowsableDirectory == true)
    #expect(items.first(where: { $0.displayName == "Broken Link" })?.isSymbolicLink == true)
    #expect(items.first(where: { $0.displayName == "Broken Link" })?.isBrowsableDirectory == false)
    #expect(items.first(where: { $0.displayName == "Example.app" })?.kind == .package)
    #expect(items.first(where: { $0.displayName == "Example.app" })?.isBrowsableDirectory == false)
}

@Test func orderingGroupsDirectoriesAndUsesNaturalNameOrder() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    for name in ["Folder10", "Folder2"] {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: false)
    }
    for name in ["file20.txt", "file10.txt", "file2.txt"] {
        try Data().write(to: root.appendingPathComponent(name))
    }
    let names = try DirectoryReader.read(root).items.map(\.displayName)
    #expect(Array(names.prefix(2)) == ["Folder2", "Folder10"])
    #expect(Array(names.suffix(3)) == ["file2.txt", "file10.txt", "file20.txt"])
    let repeatedNames = try DirectoryReader.read(root).items.map(\.url)
    #expect(names == repeatedNames.map(\.lastPathComponent))
}

@Test func navigationHistorySupportsBackForwardAndInvalidatesForwardEntries() {
    let home = URL(fileURLWithPath: "/tmp/leid-home")
    let first = home.appendingPathComponent("first")
    let second = home.appendingPathComponent("second")
    let third = home.appendingPathComponent("third")
    var history = NavigationHistory(current: home)
    #expect(history.backDestination == nil)
    #expect(history.forwardDestination == nil)
    history.commit(first)
    history.commit(second)
    #expect(history.backDestination == first)
    history.commit(first, as: .back)
    #expect(history.forwardDestination == second)
    history.commit(second, as: .forward)
    #expect(history.backDestination == first)
    history.commit(first, as: .back)
    history.commit(third)
    #expect(history.forwardDestination == nil)
    let unchanged = history
    history.commit(third)
    #expect(history == unchanged)
    let root = URL(fileURLWithPath: "/")
    #expect(root.deletingLastPathComponent().standardizedFileURL == root)
}

@Test func pathResolutionSupportsAbsoluteHomeRelativeAndUnicodePaths() {
    let home = URL(fileURLWithPath: "/Users/tester")
    let current = home.appendingPathComponent("Projects/Leið")
    #expect(BrowserPath.resolve("/tmp/a b", relativeTo: current, homeDirectory: home).path == "/tmp/a b")
    #expect(BrowserPath.resolve("~/Documents/leið", relativeTo: current, homeDirectory: home).path == "/Users/tester/Documents/leið")
    #expect(BrowserPath.resolve("../folder with space", relativeTo: current, homeDirectory: home).path == "/Users/tester/Projects/folder with space")
    #expect(BrowserPath.resolve("~", relativeTo: current, homeDirectory: home) == home)
}

@Test func failedDirectoryReadDoesNotCommitNavigationAndRejectsFiles() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("file.txt")
    try Data().write(to: file)
    var history = NavigationHistory(current: root)
    #expect(throws: DirectoryReaderError.notDirectory) { try DirectoryReader.read(file) }
    #expect(throws: DirectoryReaderError.notFound) {
        try DirectoryReader.read(root.appendingPathComponent("missing"))
    }
    #expect(sameFileLocation(history.current, root))
    #expect(history.backDestination == nil)
    history.commit(root)
    #expect(sameFileLocation(history.current, root))
}

@Test func selectionReconciliationUsesURLsAndDropsRemovedItems() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("first")
    let second = root.appendingPathComponent("second")
    try Data().write(to: first)
    try Data().write(to: second)
    let initial = try DirectoryReader.read(root).items
    let selected: Set<URL> = [first, second]
    let reordered = Array(initial.reversed())
    #expect(BrowserSelection.reconcile(selected, with: reordered) == selected)
    try FileManager.default.removeItem(at: second)
    let refreshed = try DirectoryReader.read(root).items
    #expect(BrowserSelection.reconcile(selected, with: refreshed) == [first])
    #expect(BrowserSelection.reconcile(selected, with: []) == [])
}

@Test func newestDirectoryRequestWinsIndependentOfCompletionOrder() {
    var tracker = DirectoryRequestTracker()
    let older = tracker.begin()
    let newer = tracker.begin()
    #expect(!tracker.isCurrent(older))
    #expect(tracker.isCurrent(newer))
}

private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LeidTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}
