import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LeidApp

@Test func imagePreviewEligibilityRequiresOneExistingSupportedFile() throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let jpeg = root.appendingPathComponent("photo.JpG")
    let png = root.appendingPathComponent("graphic.PNG")
    let text = root.appendingPathComponent("notes.txt")
    let directory = root.appendingPathComponent("folder.png")
    try makePreviewImage(at: jpeg, type: .jpeg, width: 30, height: 20)
    try makePreviewImage(at: png, type: .png, width: 20, height: 30)
    try Data("text".utf8).write(to: text)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)

    #expect(ImagePreviewEligibility.selectedImage(in: [jpeg]) == jpeg)
    #expect(ImagePreviewEligibility.selectedImage(in: [png]) == png)
    #expect(ImagePreviewEligibility.selectedImage(in: []) == nil)
    #expect(ImagePreviewEligibility.selectedImage(in: [jpeg, png]) == nil)
    #expect(!ImagePreviewEligibility.isEligible(text))
    #expect(!ImagePreviewEligibility.isEligible(directory))
    #expect(!ImagePreviewEligibility.isEligible(root.appendingPathComponent("missing.jpg")))

    let link = root.appendingPathComponent("linked.png")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: png)
    #expect(ImagePreviewEligibility.isEligible(link))
}

@Test func previewKeyboardMagnificationShortcutsRecognizeSwedishCharacters() {
    #expect(PreviewMagnificationShortcut.action(characters: "ö", unmodifiedCharacters: "ö") == .zoomIn)
    #expect(PreviewMagnificationShortcut.action(characters: "Ö", unmodifiedCharacters: "ö") == .zoomIn)
    #expect(PreviewMagnificationShortcut.action(characters: "ä", unmodifiedCharacters: "ä") == .zoomOut)
    #expect(PreviewMagnificationShortcut.action(characters: "", unmodifiedCharacters: "ä") == .zoomOut)
    #expect(PreviewMagnificationShortcut.action(characters: "´", unmodifiedCharacters: "´") == nil)
    #expect(PreviewMagnificationShortcut.action(characters: "+", unmodifiedCharacters: "=") == nil)
}

@Test func manualMagnificationPersistsAcrossImageNavigationButFitRecalculates() {
    var state = ImageInspectionState()
    state.imageDidLoad(image: NSSize(width: 4000, height: 3000), viewport: NSSize(width: 800, height: 600),
                       backingScale: 2, preservingManualMagnification: false)
    #expect(state.mode == .naturalFit)
    #expect(state.magnification == 0.4)

    state.setManual(1.5)
    state.imageDidLoad(image: NSSize(width: 1000, height: 500), viewport: NSSize(width: 800, height: 600),
                       backingScale: 2, preservingManualMagnification: true)
    #expect(state.mode == .manual)
    #expect(state.magnification == 1.5)

    state.imageDidLoad(image: NSSize(width: 1000, height: 500), viewport: NSSize(width: 800, height: 600),
                       backingScale: 2, preservingManualMagnification: false)
    #expect(state.mode == .naturalFit)
    #expect(state.magnification == 1)
}

@Test func explicitFitModePersistsAndRefitsWhenNavigatingImages() {
    var state = ImageInspectionState()
    state.fit(image: NSSize(width: 1000, height: 800), viewport: NSSize(width: 500, height: 400), backingScale: 1)
    #expect(state.mode == .fit && state.magnification == 0.5)
    state.imageDidLoad(image: NSSize(width: 2000, height: 1000), viewport: NSSize(width: 500, height: 400),
                       backingScale: 1, preservingManualMagnification: true)
    #expect(state.mode == .fit)
    #expect(state.magnification == 0.25)
}

@Test func previewImageNavigationSkipsUnsupportedItemsAndStopsAtFolderEdges() throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("01.jpg")
    let text = root.appendingPathComponent("02.txt")
    let second = root.appendingPathComponent("03.png")
    let third = root.appendingPathComponent("04.jpeg")
    try makePreviewImage(at: first, type: .jpeg, width: 10, height: 10)
    try Data("text".utf8).write(to: text)
    try makePreviewImage(at: second, type: .png, width: 10, height: 10)
    try makePreviewImage(at: third, type: .jpeg, width: 10, height: 10)
    let items = [first, text, second, third].map { url in
        FileItem(url: url, displayName: url.lastPathComponent, kind: .regularFile,
                 fileSize: nil, modificationDate: nil, isHidden: false,
                 isSymbolicLink: false, isBrowsableDirectory: false)
    }

    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: first, direction: .next) == second)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: second, direction: .previous) == first)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: second, direction: .next) == third)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: first, direction: .previous) == nil)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: third, direction: .next) == nil)
}

@Test func imageLoaderDecodesJpegAndPngWithExpectedAspectRatio() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let jpeg = root.appendingPathComponent("landscape.jpeg")
    let png = root.appendingPathComponent("portrait.png")
    try makePreviewImage(at: jpeg, type: .jpeg, width: 60, height: 40)
    try makePreviewImage(at: png, type: .png, width: 20, height: 30)

    let jpegImage = try await Task.detached { try ImageLoader.load(jpeg) }.value
    let pngImage = try await Task.detached { try ImageLoader.load(png) }.value
    #expect(jpegImage.cgImage.width == 60)
    #expect(jpegImage.cgImage.height == 40)
    #expect(abs(jpegImage.aspectRatio - 1.5) < 0.01)
    #expect(pngImage.cgImage.width == 20)
    #expect(pngImage.cgImage.height == 30)
    #expect(abs(pngImage.aspectRatio - (2.0 / 3.0)) < 0.01)
}

@Test func imageLoaderPreservesFullResolutionAboveFormerThumbnailLimit() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    for (name, type) in [("large.jpg", UTType.jpeg), ("large.png", UTType.png)] {
        let url = root.appendingPathComponent(name)
        try makePreviewImage(at: url, type: type, width: 2048, height: 1700)
        let decoded = try await Task.detached { try ImageLoader.load(url) }.value
        #expect(decoded.pixelSize == NSSize(width: 2048, height: 1700))
        #expect(abs(decoded.aspectRatio - (2048.0 / 1700.0)) < 0.001)
    }
}

@Test func imageLoaderAppliesOrientationAndRetainsPNGAlpha() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let oriented = root.appendingPathComponent("oriented.jpg")
    let transparent = root.appendingPathComponent("transparent.png")
    try makePreviewImage(at: oriented, type: .jpeg, width: 60, height: 40, orientation: 6)
    try makePreviewImage(at: transparent, type: .png, width: 20, height: 30)
    let orientedImage = try await Task.detached { try ImageLoader.load(oriented) }.value
    let transparentImage = try await Task.detached { try ImageLoader.load(transparent) }.value
    #expect(orientedImage.pixelSize == NSSize(width: 40, height: 60))
    #expect(try ImageLoader.geometry(oriented).pixelSize == NSSize(width: 40, height: 60))
    #expect(transparentImage.cgImage.alphaInfo != .none && transparentImage.cgImage.alphaInfo != .noneSkipFirst && transparentImage.cgImage.alphaInfo != .noneSkipLast)
}

@Test func adaptivePreviewSizingUsesNaturalPixelsOrVisibleFrame() {
    let visible = NSRect(x: -1600, y: 80, width: 1440, height: 860)
    let smallAtTwoX = PreviewAdaptiveSizing.frame(imagePixelSize: NSSize(width: 800, height: 600), backingScale: 2, visibleFrame: visible)
    #expect(smallAtTwoX.size == NSSize(width: 424, height: 372))
    #expect(smallAtTwoX.midX == visible.midX && smallAtTwoX.midY == visible.midY)
    let largePortrait = PreviewAdaptiveSizing.frame(imagePixelSize: NSSize(width: 4000, height: 6000), backingScale: 2, visibleFrame: visible)
    #expect(largePortrait == visible)
    let oneAxisOverflow = PreviewAdaptiveSizing.frame(imagePixelSize: NSSize(width: 400, height: 1800), backingScale: 2, visibleFrame: visible)
    #expect(oneAxisOverflow == visible)
    let minimum = PreviewAdaptiveSizing.frame(imagePixelSize: NSSize(width: 80, height: 80), backingScale: 2,
                                               visibleFrame: NSRect(x: 0, y: 0, width: 280, height: 200))
    #expect(minimum == NSRect(x: 0, y: 0, width: 280, height: 200))
}

@Test func initialSizingLifecycleRejectsObsoleteAndUserSupersededMetadata() {
    var state = PreviewInitialSizingState()
    let first = UUID()
    let second = UUID()
    state.begin(requestID: first)
    state.begin(requestID: second)
    #expect(!state.canApply(requestID: first))
    #expect(state.canApply(requestID: second))
    state.complete(requestID: second)
    #expect(!state.canApply(requestID: second))

    state.begin(requestID: first)
    state.userDidChangeWindow()
    #expect(!state.canApply(requestID: first))
    state.begin(requestID: second)
    state.invalidate()
    #expect(!state.canApply(requestID: second))
}

@Test func fullscreenTransitionsRestoreOrDismissWithoutObsoleteSessions() {
    var state = PreviewFullscreenState()
    let windowedDismissalWasDeferred = state.requestDismissal()
    #expect(!windowedDismissalWasDeferred)
    state.willEnter()
    #expect(state.phase == .entering)
    let enteringDismissalWasDeferred = state.requestDismissal()
    #expect(enteringDismissalWasDeferred)
    state.didEnter()
    #expect(state.phase == .fullscreen && state.dismissalPending)
    state.willExit()
    #expect(state.phase == .exiting)
    let dismissalAfterExit = state.didExit()
    #expect(dismissalAfterExit)
    #expect(state.phase == .windowed && !state.dismissalPending)

    state.willEnter()
    state.didEnter()
    state.willExit()
    let normalExitDismissed = state.didExit()
    #expect(!normalExitDismissed)
    #expect(state.phase == .windowed)

    state.willEnter()
    state.didEnter()
    state.willExit()
    let failedExitHasPendingDismissal = state.exitFailed()
    #expect(!failedExitHasPendingDismissal)
    #expect(state.phase == .fullscreen)
}

@Test func naturalFitNeverUpscalesAndRecalculatesAfterViewportChanges() {
    var state = ImageInspectionState()
    state.naturalFit(image: NSSize(width: 400, height: 300), viewport: NSSize(width: 800, height: 600), backingScale: 2)
    #expect(state.mode == .naturalFit)
    #expect(state.magnification == 1)
    state.naturalFit(image: NSSize(width: 4000, height: 3000), viewport: NSSize(width: 800, height: 600), backingScale: 2)
    #expect(state.magnification == 0.4)
    state.viewportChanged(image: NSSize(width: 4000, height: 3000), viewport: NSSize(width: 400, height: 300), backingScale: 2)
    #expect(state.mode == .naturalFit)
    #expect(state.magnification == 0.2)
    state.fit(image: NSSize(width: 400, height: 300), viewport: NSSize(width: 800, height: 600), backingScale: 2)
    #expect(state.mode == .fit && state.magnification == 4)
}

@Test func viewportPanningKeepsPointerDisplacementStableAcrossMagnifications() {
    for magnification: CGFloat in [0.25, 1, 4, 16] {
        let delta = PreviewViewportGeometry.documentPanDelta(pointerDelta: NSPoint(x: 80, y: 60),
                                                              magnification: magnification, flipped: false)
        #expect(abs(delta.x * magnification + 80) < 0.001)
        #expect(abs(delta.y * magnification + 60) < 0.001)
        let flipped = PreviewViewportGeometry.documentPanDelta(pointerDelta: NSPoint(x: 0, y: 60),
                                                                magnification: magnification, flipped: true)
        #expect(abs(flipped.y * magnification - 60) < 0.001)
    }
}

@Test func sourceImageAnchorIsClampedAndStableInPresentationCoordinates() {
    let firstFrame = NSRect(x: 100, y: 80, width: 400, height: 300)
    let point = NSPoint(x: 220, y: 170)
    let anchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: point, imageFrame: firstFrame)
    #expect(anchor == NSPoint(x: 0.3, y: 0.3))
    let resizedFrame = NSRect(x: 40, y: 20, width: 200, height: 150)
    #expect(PreviewViewportGeometry.documentPoint(for: anchor, imageFrame: resizedFrame) == NSPoint(x: 100, y: 65))
    #expect(PreviewViewportGeometry.sourceAnchor(pointInDocument: NSPoint(x: 0, y: 900), imageFrame: firstFrame) == NSPoint(x: 0, y: 1))
}

@Test func sortPreferencesRestoreValidatePersistAndIsolate() {
    let suiteName = "LeidSortTests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = SortPreferenceStore(defaults: defaults)
    #expect(store.load() == BrowserSortPreference(column: .name, ascending: true))
    defaults.set("unknown", forKey: SortPreferenceStore.columnKey)
    defaults.set(false, forKey: SortPreferenceStore.directionKey)
    #expect(store.load() == BrowserSortPreference(column: .name, ascending: true))
    defaults.set("size", forKey: SortPreferenceStore.columnKey)
    defaults.set("descending", forKey: SortPreferenceStore.directionKey)
    #expect(store.load() == BrowserSortPreference(column: .name, ascending: true))
    defaults.set(NSNumber(value: 2), forKey: SortPreferenceStore.directionKey)
    #expect(store.load() == BrowserSortPreference(column: .name, ascending: true))
    for column in [BrowserSortColumn.name, .size, .modified] {
        for ascending in [true, false] {
            store.save(BrowserSortPreference(column: column, ascending: ascending))
            #expect(SortPreferenceStore(defaults: defaults).load() == BrowserSortPreference(column: column, ascending: ascending))
        }
    }
    #expect(SortPreferenceStore().load() == BrowserSortPreference(column: .name, ascending: true))
}

@Test func imageLoaderRejectsUnsafeDimensionsBeforeAllocation() {
    #expect(!ImageLoader.isSafeDimensions(width: 0, height: 100))
    #expect(!ImageLoader.isSafeDimensions(width: UInt64.max, height: 2))
    #expect(!ImageLoader.isSafeDimensions(width: 20_000, height: 20_000))
    #expect(ImageLoader.isSafeDimensions(width: 10_000, height: 10_000))
}

@Test func inspectionStateUsesBackingPixelMagnificationSemantics() {
    var state = ImageInspectionState()
    state.fit(image: NSSize(width: 6000, height: 4000), viewport: NSSize(width: 900, height: 600), backingScale: 2)
    #expect(state.mode == .fit)
    #expect(state.magnification == 0.3)
    #expect(state.presentationSize(image: NSSize(width: 6000, height: 4000), backingScale: 2) == NSSize(width: 900, height: 600))

    state.setManual(1)
    #expect(state.mode == .manual)
    #expect(state.presentationSize(image: NSSize(width: 6000, height: 4000), backingScale: 2) == NSSize(width: 3000, height: 2000))
    #expect(state.presentationSize(image: NSSize(width: 6000, height: 4000), backingScale: 1) == NSSize(width: 6000, height: 4000))
    #expect(state.documentSize(image: NSSize(width: 6000, height: 4000), viewport: NSSize(width: 900, height: 600), backingScale: 2) == NSSize(width: 3000, height: 2000))
    state.zoom(by: 1.25)
    #expect(state.magnification == 1.25)
    state.setManual(.infinity)
    #expect(state.magnification == 1.25)
}

@Test func inspectionStateFitsAndClampsMagnification() {
    var state = ImageInspectionState()
    state.fit(image: NSSize(width: 100_000, height: 80_000), viewport: NSSize(width: 500, height: 400), backingScale: 2)
    #expect(state.magnification == 0.01)
    #expect(state.effectiveMinimum == 0.01)
    state.setManual(0.001)
    #expect(state.magnification == 0.01)
    state.setManual(200)
    #expect(state.magnification == 16)
    state.fit(image: NSSize(width: 100, height: 100), viewport: NSSize(width: 500, height: 400), backingScale: 2)
    #expect(state.magnification == 8)
    state.viewportChanged(image: NSSize(width: 100, height: 100), viewport: NSSize(width: 200, height: 200), backingScale: 2)
    #expect(state.magnification == 4)
    #expect(state.documentSize(image: NSSize(width: 100, height: 100), viewport: NSSize(width: 500, height: 400), backingScale: 2) == NSSize(width: 125, height: 100))
    state.setManual(1.7)
    state.viewportChanged(image: NSSize(width: 100, height: 100), viewport: NSSize(width: 1000, height: 1000), backingScale: 1)
    #expect(state.magnification == 1.7)
}

@Test func imageLoaderReportsMissingCorruptAndUnsupportedContent() throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let missing = root.appendingPathComponent("missing.png")
    let corrupt = root.appendingPathComponent("corrupt.png")
    let unsupported = root.appendingPathComponent("text.png")
    try Data([0, 1, 2, 3, 4, 5]).write(to: corrupt)
    try Data("not an image".utf8).write(to: unsupported)

    #expect(throws: PreviewLoadingError.missing) { try ImageLoader.load(missing) }
    #expect(throws: (any Error).self) { try ImageLoader.load(corrupt) }
    #expect(throws: (any Error).self) { try ImageLoader.load(unsupported) }
}

@Test func previewStateAcceptsOnlyCurrentLoadingResultsAndDismissalInvalidatesThem() {
    var state = PreviewStateMachine()
    #expect(state.presentation == .closed)
    let first = state.begin()
    #expect(state.presentation == .loading(first))
    let second = state.begin()
    #expect(state.presentation == .loading(second))
    let obsoleteImageWasAccepted = state.showImage(for: first)
    let obsoleteErrorWasAccepted = state.showError(for: first)
    let currentErrorWasAccepted = state.showError(for: second)
    #expect(!obsoleteImageWasAccepted)
    #expect(!obsoleteErrorWasAccepted)
    #expect(currentErrorWasAccepted)
    #expect(state.presentation == .error(second))

    let third = state.begin()
    let currentImageWasAccepted = state.showImage(for: third)
    #expect(currentImageWasAccepted)
    #expect(state.presentation == .image(third))
    state.dismiss()
    #expect(state.presentation == .closed)
    let lateImageWasAccepted = state.showImage(for: third)
    let lateErrorWasAccepted = state.showError(for: third)
    #expect(!lateImageWasAccepted)
    #expect(!lateErrorWasAccepted)
    #expect(state.presentation == .closed)
}

@Test func previewPanelPlacementCentersInsideOffsetVisibleFrame() {
    let visibleFrame = NSRect(x: -2560, y: 120, width: 1920, height: 1000)
    let frame = PreviewPanelPlacement.initialOuterFrame(within: visibleFrame)
    #expect(frame.size == NSSize(width: 1536, height: 800))
    #expect(frame.origin.x == -2368)
    #expect(frame.origin.y == 220)
    #expect(frame.midX == visibleFrame.midX)
    #expect(frame.midY == visibleFrame.midY)
    #expect(frame.minX >= visibleFrame.minX)
    #expect(frame.maxX <= visibleFrame.maxX)
    #expect(frame.minY >= visibleFrame.minY)
    #expect(frame.maxY <= visibleFrame.maxY)
}

@Test func previewPanelPlacementUsesScreenRelativeSizeOnSmallUsableArea() {
    let visibleFrame = NSRect(x: 1920, y: 0, width: 640, height: 480)
    let frame = PreviewPanelPlacement.initialOuterFrame(within: visibleFrame)
    #expect(frame.size == NSSize(width: 512, height: 384))
    #expect(frame.midX == visibleFrame.midX)
    #expect(frame.midY == visibleFrame.midY)
    #expect(frame.minX >= visibleFrame.minX)
    #expect(frame.maxX <= visibleFrame.maxX)
    #expect(frame.minY >= visibleFrame.minY)
    #expect(frame.maxY <= visibleFrame.maxY)
}

@Test func previewPlacementChoosesScreenContainingMostOfBrowserWindow() {
    let leftScreen = PreviewPanelPlacement.ScreenGeometry(
        frame: NSRect(x: 0, y: 0, width: 1360, height: 1080),
        visibleFrame: NSRect(x: 0, y: 40, width: 1360, height: 1040)
    )
    let rightScreen = PreviewPanelPlacement.ScreenGeometry(
        frame: NSRect(x: 1360, y: 0, width: 1912, height: 1080),
        visibleFrame: NSRect(x: 1360, y: 40, width: 1912, height: 1040)
    )
    let browserWindow = NSRect(x: 200, y: 120, width: 960, height: 700)

    #expect(PreviewPanelPlacement.visibleFrame(for: browserWindow, screens: [leftScreen, rightScreen]) == leftScreen.visibleFrame)
}

@Test func previewPlacementUsesWindowScreenOnlyToBreakEqualOverlap() {
    let leftScreen = PreviewPanelPlacement.ScreenGeometry(
        frame: NSRect(x: 0, y: 0, width: 1360, height: 1080),
        visibleFrame: NSRect(x: 0, y: 40, width: 1360, height: 1040)
    )
    let rightScreen = PreviewPanelPlacement.ScreenGeometry(
        frame: NSRect(x: 1360, y: 0, width: 1912, height: 1080),
        visibleFrame: NSRect(x: 1360, y: 40, width: 1912, height: 1040)
    )
    let browserWindow = NSRect(x: 1000, y: 120, width: 500, height: 700)

    #expect(PreviewPanelPlacement.visibleFrame(for: browserWindow, screens: [leftScreen, rightScreen],
                                                preferredScreenFrame: rightScreen.frame) == leftScreen.visibleFrame)
    let equalOverlapWindow = NSRect(x: 1260, y: 120, width: 200, height: 700)
    #expect(PreviewPanelPlacement.visibleFrame(for: equalOverlapWindow, screens: [leftScreen, rightScreen],
                                                preferredScreenFrame: rightScreen.frame) == rightScreen.visibleFrame)
}

@Test @MainActor func imageAssignmentAndLayoutDoNotResizePreviewPanel() async throws {
    #expect(ImagePreviewPanel.previewCollectionBehavior.contains(.fullScreenPrimary))
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let largeImageURL = root.appendingPathComponent("large.png")
    try makePreviewImage(at: largeImageURL, type: .png, width: 2400, height: 1600)
    let image = try await Task.detached { try ImageLoader.load(largeImageURL) }.value

    _ = NSApplication.shared
    let panel = ImagePreviewPanel(
        contentRect: NSRect(origin: .zero, size: NSSize(width: 320, height: 240)),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    defer { panel.close() }
    let contentController = ImagePreviewContentController()
    panel.contentViewController = contentController
    let visibleFrame = NSRect(x: 200, y: 100, width: 1200, height: 900)
    let initialPanelFrame = PreviewAdaptiveSizing.frame(imagePixelSize: image.pixelSize, backingScale: 1,
                                                        visibleFrame: visibleFrame)
    panel.setFrame(initialPanelFrame, display: false)
    panel.contentView?.layoutSubtreeIfNeeded()
    panel.makeKeyAndOrderFront(nil)

    #expect(panel.frame == initialPanelFrame)
    #expect(panel.frame.size == visibleFrame.size)
    contentController.show(image: image)
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == initialPanelFrame)

    #expect(contentController.handle(keyCode: 19, modifiers: [.command], characters: "2", unmodifiedCharacters: "2"))
    #expect(contentController.handle(keyCode: 126, modifiers: [.command], characters: "", unmodifiedCharacters: ""))
    #expect(!contentController.handle(keyCode: 126, modifiers: [.command, .shift], characters: "", unmodifiedCharacters: ""))
    #expect(contentController.handle(keyCode: 123, modifiers: [.option], characters: "", unmodifiedCharacters: ""))
    #expect(contentController.handle(keyCode: 126, modifiers: [], characters: "", unmodifiedCharacters: ""))

    #expect(contentController.handle(keyCode: 18, command: true))
    #expect(contentController.handle(keyCode: 126, command: true))
    #expect(contentController.handle(keyCode: 125, command: true))
    #expect(contentController.handle(keyCode: 29, command: true))
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == initialPanelFrame)

    #expect(contentController.handle(keyCode: 18, command: true))
    #expect(contentController.currentMagnification == 1)
    #expect(contentController.handle(keyCode: 126, command: true))
    let manuallyZoomedMagnification = contentController.currentMagnification
    contentController.showLoading(preservingInspection: true)
    contentController.show(image: image, preservingInspection: true)
    #expect(contentController.currentMagnification == manuallyZoomedMagnification)
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == initialPanelFrame)

    #expect(contentController.handle(keyCode: 29, command: true))
    let initialViewportSize = contentController.viewportSize
    let initialFitMagnification = contentController.currentMagnification
    panel.setContentSize(NSSize(width: 650, height: 480))
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(contentController.viewportSize != initialViewportSize)
    #expect(contentController.isFitMode)
    #expect(contentController.currentMagnification < initialFitMagnification)

    #expect(contentController.handle(keyCode: 18, command: true))
    panel.setContentSize(NSSize(width: 1000, height: 780))
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(contentController.viewportSize != initialViewportSize)
    #expect(!contentController.isFitMode)
    #expect(contentController.currentMagnification == 1)

    panel.setContentSize(NSSize(width: 940, height: 700))
    panel.contentView?.layoutSubtreeIfNeeded()
    let manuallyResizedFrame = panel.frame
    contentController.show(image: image)
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == manuallyResizedFrame)
    #expect(contentController.handle(keyCode: 18, command: true))
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == manuallyResizedFrame)
}

@Test func previewLoadingCooperatesWithTaskCancellation() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let image = root.appendingPathComponent("image.png")
    try makePreviewImage(at: image, type: .png, width: 20, height: 10)
    let gate = PreviewCancellationGate()
    let task = Task.detached {
        await gate.suspend()
        return try ImageLoader.load(image)
    }
    await gate.waitUntilSuspended()
    task.cancel()
    await gate.release()
    do {
        _ = try await task.value
        Issue.record("Expected cancellation before image decoding")
    } catch is CancellationError {
        // Expected: the decoder checks cancellation before opening the source.
    } catch {
        Issue.record("Unexpected cancellation error: \(error)")
    }
}

private func makePreviewTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LeidPreviewTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    return directory
}

private func makePreviewImage(at url: URL, type: UTType, width: Int, height: Int, orientation: Int? = nil) throws {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        throw PreviewLoadingError.decodingFailed
    }
    let properties: CFDictionary? = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
    CGImageDestinationAddImage(destination, image, properties)
    guard CGImageDestinationFinalize(destination) else { throw PreviewLoadingError.decodingFailed }
}

private actor PreviewCancellationGate {
    private var suspended = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?
    private var suspendedContinuation: CheckedContinuation<Void, Never>?

    func suspend() async {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
            suspended = true
            suspendedContinuation?.resume()
            suspendedContinuation = nil
        }
    }

    func waitUntilSuspended() async {
        guard !suspended else { return }
        await withCheckedContinuation { suspendedContinuation = $0 }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}
