import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImagePreviewEligibility {
    static func selectedImage(in urls: Set<URL>, fileManager: FileManager = .default) -> URL? {
        guard urls.count == 1, let url = urls.first, isEligible(url, fileManager: fileManager) else { return nil }
        return url
    }

    static func isEligible(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        guard ["jpg", "jpeg", "png"].contains(ext) else { return false }
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }
}

enum PreviewLoadingError: LocalizedError {
    case missing
    case unreadable
    case unsupported
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .missing: "The image is no longer available."
        case .unreadable: "The image could not be read."
        case .unsupported: "This file does not contain a supported JPEG or PNG image."
        case .decodingFailed: "The image could not be decoded."
        }
    }
}

enum ImageLoader {
    static let maximumPixelDimension = 1600

    static func load(_ url: URL) throws -> DecodedPreviewImage {
        try Task.checkCancellation()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw PreviewLoadingError.missing
        }
        guard !isDirectory.boolValue else { throw PreviewLoadingError.unsupported }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw PreviewLoadingError.unreadable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw PreviewLoadingError.unreadable
        }
        try Task.checkCancellation()
        guard let typeIdentifier = CGImageSourceGetType(source), let imageType = UTType(typeIdentifier as String),
              imageType.conforms(to: .jpeg) || imageType.conforms(to: .png) else {
            throw PreviewLoadingError.unsupported
        }
        guard CGImageSourceGetCount(source) > 0 else { throw PreviewLoadingError.decodingFailed }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw PreviewLoadingError.decodingFailed
        }
        try Task.checkCancellation()
        return DecodedPreviewImage(cgImage: image)
    }
}

struct DecodedPreviewImage: @unchecked Sendable {
    let cgImage: CGImage
    var aspectRatio: CGFloat { CGFloat(cgImage.width) / CGFloat(cgImage.height) }
}

enum PreviewPanelPlacement {
    static let initialPanelSizeFraction: CGFloat = 0.8

    struct ScreenGeometry {
        let frame: NSRect
        let visibleFrame: NSRect
    }

    static func visibleFrame(for windowFrame: NSRect, screens: [ScreenGeometry],
                             preferredScreenFrame: NSRect? = nil) -> NSRect? {
        let areas = screens.map { intersectionArea(windowFrame, $0.frame) }
        guard let largestIntersection = areas.max(), largestIntersection > 0 else { return nil }
        let matchingScreens = zip(screens, areas).filter { $0.1 == largestIntersection }.map(\.0)
        return (matchingScreens.first { $0.frame == preferredScreenFrame } ?? matchingScreens.first)?.visibleFrame
    }

    static func centeredFrame(ofSize size: NSSize, within visibleFrame: NSRect) -> NSRect {
        let width = min(size.width, visibleFrame.width)
        let height = min(size.height, visibleFrame.height)
        return NSRect(
            x: visibleFrame.minX + (visibleFrame.width - width) / 2,
            y: visibleFrame.minY + (visibleFrame.height - height) / 2,
            width: width,
            height: height
        )
    }

    static func initialOuterFrame(within visibleFrame: NSRect) -> NSRect {
        centeredFrame(
            ofSize: NSSize(width: visibleFrame.width * initialPanelSizeFraction,
                           height: visibleFrame.height * initialPanelSizeFraction),
            within: visibleFrame
        )
    }

    private static func intersectionArea(_ first: NSRect, _ second: NSRect) -> CGFloat {
        let intersection = first.intersection(second)
        guard !intersection.isNull else { return 0 }
        return intersection.width * intersection.height
    }
}

enum PreviewPresentation: Equatable {
    case closed
    case loading(UUID)
    case image(UUID)
    case error(UUID)
}

struct PreviewStateMachine: Equatable {
    private(set) var presentation: PreviewPresentation = .closed

    var activeRequestID: UUID? {
        switch presentation {
        case .closed: nil
        case .loading(let id), .image(let id), .error(let id): id
        }
    }

    mutating func begin() -> UUID {
        let id = UUID()
        presentation = .loading(id)
        return id
    }

    @discardableResult
    mutating func showImage(for id: UUID) -> Bool {
        guard presentation == .loading(id) else { return false }
        presentation = .image(id)
        return true
    }

    @discardableResult
    mutating func showError(for id: UUID) -> Bool {
        guard presentation == .loading(id) else { return false }
        presentation = .error(id)
        return true
    }

    mutating func dismiss() {
        presentation = .closed
    }
}

@MainActor
final class ImagePreviewContentController: NSViewController {
    private let imageView = PreviewImageView()
    private let spinner = NSProgressIndicator()
    private let messageLabel = NSTextField(labelWithString: "")

    override func loadView() {
        let root = PreviewBackgroundView()
        root.translatesAutoresizingMaskIntoConstraints = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.alignment = .center
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byWordWrapping
        root.addSubview(imageView)
        root.addSubview(spinner)
        root.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            imageView.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            imageView.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            imageView.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            spinner.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            messageLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 24),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24)
        ])
        view = root
        showLoading()
    }

    func showLoading() {
        imageView.image = nil
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
        spinner.startAnimation(nil)
    }

    func show(image: DecodedPreviewImage) {
        spinner.stopAnimation(nil)
        messageLabel.isHidden = true
        imageView.image = NSImage(cgImage: image.cgImage, size: NSSize(width: image.cgImage.width, height: image.cgImage.height))
    }

    func show(error: Error) {
        imageView.image = nil
        spinner.stopAnimation(nil)
        messageLabel.stringValue = error.localizedDescription
        messageLabel.isHidden = false
    }

    func clear() {
        spinner.stopAnimation(nil)
        imageView.image = nil
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
    }
}

@MainActor
private final class PreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }
}

@MainActor
private final class PreviewBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor
final class ImagePreviewPanel: NSPanel {
    var dismissAction: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 53 {
            dismissAction?()
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class ImagePreviewController: NSObject, NSWindowDelegate {
    private weak var owner: BrowserViewController?
    private let panel: ImagePreviewPanel
    private let contentController = ImagePreviewContentController()
    private var state = PreviewStateMachine()
    private var loadingTask: Task<Void, Never>?

    init(owner: BrowserViewController) {
        self.owner = owner
        panel = ImagePreviewPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 320, height: 240)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        panel.title = "Image Preview"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 320, height: 240)
        panel.delegate = self
        panel.dismissAction = { [weak self] in self?.dismiss() }
        panel.contentViewController = contentController
    }

    func present(url: URL) {
        let isNewPreviewSession = state.presentation == .closed
        loadingTask?.cancel()
        let requestID = state.begin()
        panel.title = url.lastPathComponent
        contentController.showLoading()
        if isNewPreviewSession { sizeAndCenterPanelForNewSession() }
        panel.makeKeyAndOrderFront(nil)

        loadingTask = Task { [weak self] in
            let work = Task.detached(priority: .userInitiated) {
                try ImageLoader.load(url)
            }
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard let self, self.state.activeRequestID == requestID else { return }
            switch result {
            case .success(let image):
                if self.state.showImage(for: requestID) { self.contentController.show(image: image) }
            case .failure(let error):
                guard !(error is CancellationError), self.state.showError(for: requestID) else { return }
                self.contentController.show(error: error)
            }
            self.loadingTask = nil
        }
    }

    func dismiss() {
        guard state.presentation != .closed else { return }
        state.dismiss()
        loadingTask?.cancel()
        loadingTask = nil
        contentController.clear()
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        state.dismiss()
        loadingTask?.cancel()
        loadingTask = nil
        contentController.clear()
        owner?.previewDidDismiss(self)
    }

    private func sizeAndCenterPanelForNewSession() {
        let screens = NSScreen.screens.map { PreviewPanelPlacement.ScreenGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let browserWindow = owner?.view.window
        let visibleFrame: NSRect?
        if let browserWindow {
            visibleFrame = PreviewPanelPlacement.visibleFrame(
                for: browserWindow.frame,
                screens: screens,
                preferredScreenFrame: browserWindow.screen?.frame
            ) ?? browserWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        } else {
            visibleFrame = NSScreen.main?.visibleFrame
        }
        guard let visibleFrame else { panel.center(); return }
        let frame = PreviewPanelPlacement.initialOuterFrame(within: visibleFrame)
        panel.minSize = NSSize(width: min(panel.minSize.width, frame.width),
                               height: min(panel.minSize.height, frame.height))
        panel.setFrame(frame, display: false)
    }
}
