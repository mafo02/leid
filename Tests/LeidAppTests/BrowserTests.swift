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

@Test func browserSortOrdersNameSizeAndModifiedInBothDirections() {
    let root = URL(fileURLWithPath: "/tmp/sort-test")
    let directory = FileItem(url: root.appendingPathComponent("folder"), displayName: "folder", kind: .directory,
                             fileSize: nil, modificationDate: nil, isHidden: false,
                             isSymbolicLink: false, isBrowsableDirectory: true)
    let alpha = FileItem(url: root.appendingPathComponent("alpha"), displayName: "alpha", kind: .regularFile,
                         fileSize: 10, modificationDate: Date(timeIntervalSince1970: 20), isHidden: false,
                         isSymbolicLink: false, isBrowsableDirectory: false)
    let beta = FileItem(url: root.appendingPathComponent("beta"), displayName: "beta", kind: .regularFile,
                        fileSize: 30, modificationDate: Date(timeIntervalSince1970: 10), isHidden: false,
                        isSymbolicLink: false, isBrowsableDirectory: false)
    let items = [beta, alpha, directory]
    var sort = BrowserSortState()

    #expect(sort.sorted(items).map(\.displayName) == ["folder", "alpha", "beta"])
    sort.update(columnKey: "size", ascending: true)
    #expect(sort.sorted(items).map(\.displayName) == ["folder", "alpha", "beta"])
    sort.update(columnKey: "size", ascending: false)
    #expect(sort.sorted(items).map(\.displayName) == ["folder", "beta", "alpha"])
    sort.update(columnKey: "modified", ascending: true)
    #expect(sort.sorted(items).map(\.displayName) == ["folder", "beta", "alpha"])
    sort.update(columnKey: "modified", ascending: false)
    #expect(sort.sorted(items).map(\.displayName) == ["folder", "alpha", "beta"])
    sort.update(columnKey: "name", ascending: false)
    #expect(sort.sorted(items).map(\.displayName) == ["folder", "beta", "alpha"])
}

@Test func firstSelectionMatchesSortedVisibleOrderForEverySortPreference() {
    let root = URL(fileURLWithPath: "/tmp/sorted-selection")
    let folder = FileItem(url: root.appendingPathComponent("z-folder"), displayName: "z-folder", kind: .directory,
                          fileSize: nil, modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: true)
    let small = FileItem(url: root.appendingPathComponent("a-small"), displayName: "a-small", kind: .regularFile,
                         fileSize: 1, modificationDate: Date(timeIntervalSince1970: 30), isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false)
    let large = FileItem(url: root.appendingPathComponent("b-large"), displayName: "b-large", kind: .regularFile,
                         fileSize: 30, modificationDate: Date(timeIntervalSince1970: 10), isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false)
    let items = [large, small, folder]

    for column in [BrowserSortColumn.name, .size, .modified] {
        for ascending in [true, false] {
            let sort = BrowserSortState(column: column, ascending: ascending)
            #expect(BrowserSelection.firstVisibleURL(in: items, sortedBy: sort) == sort.sorted(items).first?.url)
            #expect(sort.sorted(items).first?.isBrowsableDirectory == true)
        }
    }
}

@Test func browserStateKeepsSelectionByURLAcrossRefreshTransitions() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let a = root.appendingPathComponent("a")
    let b = root.appendingPathComponent("b")
    let c = root.appendingPathComponent("c")
    for url in [a, b, c] { try Data().write(to: url) }

    var state = BrowserState(current: root)
    let initial = try DirectoryReader.read(root)
    let firstRequest = state.beginRequest(to: root)
    let didCommitInitial = state.commit(initial, for: firstRequest.id)
    #expect(didCommitInitial)
    state.updateSelection([a, b])

    let refresh = state.beginRequest(to: root)
    state.updateSelection([b, c])
    let reordered = DirectorySnapshot(directory: root, items: Array(initial.items.reversed()))
    let didCommitRefresh = state.commit(reordered, for: refresh.id)
    #expect(didCommitRefresh)
    #expect(state.selectedURLs == [b, c])

    state.updateSelection([a, b])
    let hiddenChange = state.beginRequest(to: root, showsHiddenItems: true)
    let hiddenItems = [a, c].map { testItem($0) }
    let didCommitVisibility = state.commit(DirectorySnapshot(directory: root, items: hiddenItems), for: hiddenChange.id)
    #expect(didCommitVisibility)
    #expect(state.selectedURLs == [a])

    let child = root.appendingPathComponent("child")
    try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
    let navigation = state.beginRequest(to: child, direction: .new, selectsFirstItem: true)
    let didCommitNavigation = state.commit(
        DirectorySnapshot(directory: child, items: [testItem(child.appendingPathComponent("inside"))]),
        for: navigation.id
    )
    #expect(didCommitNavigation)
    #expect(state.selectedURLs == [child.appendingPathComponent("inside")])
    #expect(sameFileLocation(state.history.current, child))
}

@Test func browserStateDropsRemovedItemsAndDoesNotTransferSelectionByRow() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let selected = root.appendingPathComponent("selected")
    let replacement = root.appendingPathComponent("replacement")
    try Data().write(to: selected)
    var state = BrowserState(current: root)
    let initial = state.beginRequest(to: root)
    let didCommitInitial = state.commit(DirectorySnapshot(directory: root, items: [testItem(selected)]), for: initial.id)
    #expect(didCommitInitial)
    state.updateSelection([selected])

    try FileManager.default.removeItem(at: selected)
    try Data().write(to: replacement)
    let refresh = state.beginRequest(to: root)
    let didCommitRefresh = state.commit(DirectorySnapshot(directory: root, items: [testItem(replacement)]), for: refresh.id)
    #expect(didCommitRefresh)
    #expect(state.selectedURLs.isEmpty)
}

@Test func browserStateOnlyCurrentRequestCanCommitOrClearLoadingState() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let firstDirectory = root.appendingPathComponent("first")
    let secondDirectory = root.appendingPathComponent("second")
    try FileManager.default.createDirectory(at: firstDirectory, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: secondDirectory, withIntermediateDirectories: false)
    var state = BrowserState(current: root)
    let initial = state.beginRequest(to: root)
    let didCommitInitial = state.commit(DirectorySnapshot(directory: root, items: []), for: initial.id)
    #expect(didCommitInitial)

    let older = state.beginRequest(to: firstDirectory, direction: .new, selectsFirstItem: true)
    let latest = state.beginRequest(to: secondDirectory, direction: .new, selectsFirstItem: true)
    let didCommitObsolete = state.commit(DirectorySnapshot(directory: firstDirectory, items: []), for: older.id)
    let didFailObsolete = state.fail(requestID: older.id)
    #expect(!didCommitObsolete)
    #expect(!didFailObsolete)
    #expect(state.activeRequest?.id == latest.id)
    #expect(sameFileLocation(state.history.current, root))

    let didFailLatest = state.fail(requestID: latest.id)
    #expect(didFailLatest)
    #expect(state.activeRequest == nil)
    #expect(sameFileLocation(state.history.current, root))
    #expect(state.history.backward.isEmpty)

    let pending = state.beginRequest(to: firstDirectory, direction: .new)
    let currentLocation = state.beginRequest(to: root)
    let didCommitPending = state.commit(DirectorySnapshot(directory: firstDirectory, items: []), for: pending.id)
    #expect(!didCommitPending)
    #expect(state.activeRequest?.id == currentLocation.id)
    let didCommitCurrent = state.commit(DirectorySnapshot(directory: root, items: []), for: currentLocation.id)
    #expect(didCommitCurrent)
    #expect(sameFileLocation(state.history.current, root))
    #expect(state.history.backward.isEmpty)
}

@Test func hiddenVisibilityCommitsWithSnapshotAndFailurePreservesBoth() throws {
    let root = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let visible = testItem(root.appendingPathComponent("visible"))
    let hidden = testItem(root.appendingPathComponent(".hidden"), hidden: true)
    var state = BrowserState(current: root)
    let initial = state.beginRequest(to: root)
    let didCommitInitial = state.commit(DirectorySnapshot(directory: root, items: [visible]), for: initial.id)
    #expect(didCommitInitial)

    let showHidden = state.beginRequest(to: root, showsHiddenItems: true)
    #expect(state.showsHiddenItems == false)
    let didCommitShowing = state.commit(DirectorySnapshot(directory: root, items: [visible, hidden]), for: showHidden.id)
    #expect(didCommitShowing)
    #expect(state.showsHiddenItems)
    #expect(state.snapshot?.items.count == 2)

    let hideHidden = state.beginRequest(to: root, showsHiddenItems: false)
    let didFailHiding = state.fail(requestID: hideHidden.id)
    #expect(didFailHiding)
    #expect(state.showsHiddenItems)
    #expect(state.snapshot?.items.count == 2)
}

@Test func rapidVisibilityChangesOnlyCommitLatestSnapshotAndSetting() {
    let root = URL(fileURLWithPath: "/tmp/leid-visibility-state")
    let visible = testItem(root.appendingPathComponent("visible"))
    let hidden = testItem(root.appendingPathComponent(".hidden"), hidden: true)
    var state = BrowserState(current: root)
    let initial = state.beginRequest(to: root)
    let didCommitInitial = state.commit(DirectorySnapshot(directory: root, items: [visible]), for: initial.id)
    #expect(didCommitInitial)

    let show = state.beginRequest(to: root, showsHiddenItems: true)
    let hide = state.beginRequest(to: root, showsHiddenItems: false)
    let didCommitObsoleteShow = state.commit(DirectorySnapshot(directory: root, items: [visible, hidden]), for: show.id)
    #expect(!didCommitObsoleteShow)
    #expect(state.showsHiddenItems == false)
    #expect(state.snapshot?.items == [visible])

    let didCommitLatestHide = state.commit(DirectorySnapshot(directory: root, items: [visible]), for: hide.id)
    #expect(didCommitLatestHide)
    #expect(state.showsHiddenItems == false)
    #expect(state.snapshot?.items == [visible])
}

@Test func pathEditingOwnsDraftUntilSubmissionOrCancellation() {
    var editing = PathEditingState()
    editing.begin(with: "/committed")
    editing.updateDraft("/draft being edited")
    #expect(editing.locationDidChange(to: "/new committed") == nil)
    #expect(editing.draft == "/draft being edited")

    let restored = editing.cancel(committedPath: "/committed")
    #expect(restored == "/committed")
    #expect(!editing.isEditing)

    editing.begin(with: "/committed")
    editing.updateDraft("/submitted destination")
    let submitted = editing.submit("/submitted destination")
    #expect(submitted == "/submitted destination")
    #expect(!editing.isEditing)
    #expect(editing.locationDidChange(to: "/submitted destination") == "/submitted destination")
}

@Test func directoryReaderHonorsCancellationBeforeEnumeration() async {
    let gate = CancellationGate()
    let task = Task.detached {
        await gate.suspend()
        return try DirectoryReader.read(FileManager.default.temporaryDirectory)
    }
    await gate.waitUntilSuspended()
    task.cancel()
    await gate.release()
    do {
        _ = try await task.value
        Issue.record("Expected cancellation before enumeration")
    } catch is CancellationError {
        // Expected: enumeration checks cancellation before filesystem work begins.
    } catch {
        Issue.record("Unexpected cancellation error: \(error)")
    }
}

private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LeidTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

private func testItem(_ url: URL, hidden: Bool = false) -> FileItem {
    FileItem(url: normalizedFileURL(url), displayName: url.lastPathComponent, kind: .regularFile,
             fileSize: nil, modificationDate: nil, isHidden: hidden,
             isSymbolicLink: false, isBrowsableDirectory: false)
}

private actor CancellationGate {
    private var isSuspended = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var suspendedContinuation: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
            isSuspended = true
            suspendedContinuation?.resume()
            suspendedContinuation = nil
        }
    }

    func waitUntilSuspended() async {
        guard !isSuspended else { return }
        await withCheckedContinuation { suspendedContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}
