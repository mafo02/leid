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
    let contentController = ImagePreviewContentController()
    panel.contentViewController = contentController
    let visibleFrame = NSRect(x: 200, y: 100, width: 1200, height: 900)
    let initialPanelFrame = PreviewPanelPlacement.initialOuterFrame(within: visibleFrame)
    panel.setFrame(initialPanelFrame, display: false)
    panel.contentView?.layoutSubtreeIfNeeded()

    #expect(panel.frame.size == NSSize(width: 960, height: 720))
    contentController.show(image: image)
    panel.contentView?.layoutSubtreeIfNeeded()
    #expect(panel.frame == initialPanelFrame)

    panel.setContentSize(NSSize(width: 940, height: 700))
    panel.contentView?.layoutSubtreeIfNeeded()
    let manuallyResizedFrame = panel.frame
    contentController.show(image: image)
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

private func makePreviewImage(at url: URL, type: UTType, width: Int, height: Int) throws {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
        throw PreviewLoadingError.decodingFailed
    }
    CGImageDestinationAddImage(destination, image, nil)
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
