import AppKit
import OSLog

enum ImagePreviewEligibility {
    static func selectedImage(in urls: Set<URL>, fileManager: FileManager = .default) -> URL? {
        guard urls.count == 1, let url = urls.first, isEligible(url, fileManager: fileManager) else { return nil }
        return url
    }

    static func isEligible(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard url.isFileURL else { return false }
        guard supportsImageExtension(url) else { return false }
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func supportsImageExtension(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png"].contains(url.pathExtension.lowercased()) || RawImageFormat.forURL(url) != nil
    }
}

enum PreviewImageNavigationDirection: Equatable { case previous, next }

enum PreviewArrowOperation: Equatable {
    case previousImage
    case nextImage
    case pan(dx: CGFloat, dy: CGFloat)
}

enum PreviewArrowCommand {
    static func operation(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> PreviewArrowOperation? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        switch (keyCode, flags) {
        case (123, []), (126, []): return .previousImage
        case (124, []), (125, []): return .nextImage
        case (123, [.option]): return .pan(dx: -1, dy: 0)
        case (124, [.option]): return .pan(dx: 1, dy: 0)
        case (126, [.option]): return .pan(dx: 0, dy: 1)
        case (125, [.option]): return .pan(dx: 0, dy: -1)
        default: return nil
        }
    }
}

enum PreviewResizePolicy {
    static func isActualUserResize(liveResizeStarted: Bool, isFullscreen: Bool,
                                   startSize: NSSize?, currentSize: NSSize) -> Bool {
        liveResizeStarted && !isFullscreen && startSize.map { $0 != currentSize } == true
    }
}

enum PreviewImageNavigation {
    static func imageURLs(in items: [FileItem]) -> [URL] {
        items.filter { !$0.isBrowsableDirectory && ImagePreviewEligibility.supportsImageExtension($0.url) }.map(\.url)
    }

    static func adjacentImage(in items: [FileItem], currentURL: URL,
                              direction: PreviewImageNavigationDirection) -> URL? {
        adjacentImage(in: imageURLs(in: items), currentURL: currentURL, direction: direction)
    }

    static func adjacentImage(in images: [URL], currentURL: URL,
                              direction: PreviewImageNavigationDirection) -> URL? {
        guard let index = images.firstIndex(where: { sameFileLocation($0, currentURL) }) else { return nil }
        let destination = index + (direction == .next ? 1 : -1)
        guard images.indices.contains(destination) else { return nil }
        return images[destination]
    }
}

enum PreviewMagnificationShortcut: Equatable {
    case zoomIn
    case zoomOut

    static func action(characters: String, unmodifiedCharacters: String) -> Self? {
        let producedCharacters = characters.lowercased() + unmodifiedCharacters.lowercased()
        if producedCharacters.contains("ö") { return .zoomIn }
        if producedCharacters.contains("ä") { return .zoomOut }
        return nil
    }
}

enum PreviewPeekKeyCommand {
    static func isUnmodifiedP(characters: String, unmodifiedCharacters: String,
                              modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        return [characters, unmodifiedCharacters].contains { $0.caseInsensitiveCompare("p") == .orderedSame }
    }

    static func isP(characters: String, unmodifiedCharacters: String) -> Bool {
        [characters, unmodifiedCharacters].contains { $0.caseInsensitiveCompare("p") == .orderedSame }
    }
}

struct PreviewPeekState: Equatable {
    private(set) var isKeyDown = false
    private(set) var isVisible = false

    @discardableResult
    mutating func press(isRepeat: Bool) -> Bool {
        guard !isRepeat, !isKeyDown else { return false }
        isKeyDown = true
        isVisible = true
        return true
    }

    mutating func release() { isKeyDown = false; isVisible = false }
    mutating func dismiss() { isKeyDown = false; isVisible = false }
}

enum PreviewPeekDetail: Equatable {
    case fullSource
    case reduced
    case geometryUnverified
    case developing
    case unavailable
}

enum PreviewPeekPlacement {
    static func initialCenter(mouseInWindow: NSPoint?, displayedImageFrameInWindow: NSRect,
                              imageCenterInWindow: NSPoint) -> NSPoint {
        guard let mouseInWindow, displayedImageFrameInWindow.contains(mouseInWindow) else {
            return imageCenterInWindow
        }
        return mouseInWindow
    }
}

enum PreviewPeekGeometry {
    static let loupeDiameter: CGFloat = 320

    static func representationCrop(sourceSize: NSSize, representationSize: NSSize,
                                   anchor: NSPoint, backingScale: CGFloat,
                                   diameter: CGFloat = loupeDiameter) -> CGRect {
        guard sourceSize.width > 0, sourceSize.height > 0,
              representationSize.width > 0, representationSize.height > 0 else { return .zero }
        let scale = ImageInspectionState.validScale(backingScale)
        let width = diameter * scale * representationSize.width / sourceSize.width
        let height = diameter * scale * representationSize.height / sourceSize.height
        let centerX = min(1, max(0, anchor.x)) * representationSize.width
        let centerY = min(1, max(0, anchor.y)) * representationSize.height
        return CGRect(x: centerX - width / 2, y: centerY - height / 2,
                      width: width, height: height)
    }

    static func hasFullSourceDetail(sourceSize: NSSize?, representationSize: NSSize?,
                                    geometryIsCompatible: Bool) -> Bool {
        guard geometryIsCompatible, let sourceSize, let representationSize,
              sourceSize.width > 0, sourceSize.height > 0 else { return false }
        return representationSize.width >= sourceSize.width && representationSize.height >= sourceSize.height
    }
}

struct PreviewInitialSizingState: Equatable {
    static let presentationBudget = Duration.milliseconds(75)

    private(set) var requestID: UUID?
    private(set) var completed = false
    private(set) var userChangedWindow = false
    private(set) var isPresentationPending = false
    private(set) var presentationDeadline: ContinuousClock.Instant?

    mutating func begin(requestID: UUID, at now: ContinuousClock.Instant = .now) {
        self.requestID = requestID
        completed = false
        userChangedWindow = false
        isPresentationPending = true
        presentationDeadline = now.advanced(by: Self.presentationBudget)
    }

    mutating func invalidate() {
        requestID = nil
        isPresentationPending = false
        presentationDeadline = nil
    }
    mutating func userDidChangeWindow() {
        userChangedWindow = true
        requestID = nil
        isPresentationPending = false
        presentationDeadline = nil
    }
    @discardableResult
    mutating func complete(requestID: UUID) -> Bool {
        guard canApply(requestID: requestID) else { return false }
        completed = true
        self.requestID = nil
        isPresentationPending = false
        presentationDeadline = nil
        return true
    }
    func canApply(requestID: UUID) -> Bool {
        self.requestID == requestID && isPresentationPending && !completed && !userChangedWindow
    }

    func canApplyAdaptiveFrame(requestID: UUID, at now: ContinuousClock.Instant = .now) -> Bool {
        guard canApply(requestID: requestID), let presentationDeadline else { return false }
        return now < presentationDeadline
    }
}

enum PreviewFullscreenPhase: Equatable { case windowed, entering, fullscreen, exiting }

struct PreviewFullscreenState: Equatable {
    private(set) var phase: PreviewFullscreenPhase = .windowed
    private(set) var dismissalPending = false

    mutating func willEnter() { phase = .entering }
    mutating func didEnter() { phase = .fullscreen }
    mutating func willExit() { phase = .exiting }
    @discardableResult
    mutating func didExit() -> Bool {
        phase = .windowed
        let shouldDismiss = dismissalPending
        dismissalPending = false
        return shouldDismiss
    }
    @discardableResult
    mutating func exitFailed() -> Bool {
        phase = .fullscreen
        return dismissalPending
    }
    @discardableResult
    mutating func requestDismissal() -> Bool {
        guard phase != .windowed else { return false }
        dismissalPending = true
        return true
    }
}

enum PreviewViewportGeometry {
    static func documentPanDelta(pointerDelta: NSPoint, magnification: CGFloat, flipped: Bool) -> NSPoint {
        let scale = ImageInspectionState.validScale(magnification)
        return NSPoint(x: -pointerDelta.x / scale,
                       y: (flipped ? 1 : -1) * pointerDelta.y / scale)
    }

    static func keyboardPanDelta(contentDirection: NSPoint, viewportSize: NSSize,
                                 magnification: CGFloat, flipped: Bool) -> NSPoint {
        let scale = ImageInspectionState.validScale(magnification)
        return NSPoint(x: contentDirection.x * viewportSize.width / scale,
                       y: (flipped ? -contentDirection.y : contentDirection.y) * viewportSize.height / scale)
    }

    static func clampedScrollOrigin(_ proposed: NSPoint, documentSize: NSSize,
                                    viewportSize: NSSize) -> NSPoint {
        let maximumX = max(0, documentSize.width - viewportSize.width)
        let maximumY = max(0, documentSize.height - viewportSize.height)
        return NSPoint(x: min(maximumX, max(0, proposed.x)),
                       y: min(maximumY, max(0, proposed.y)))
    }

    static func scrollOriginPreserving(sourceAnchor: NSPoint, imageFrame: NSRect,
                                       currentDocumentPoint: NSPoint, currentOrigin: NSPoint,
                                       documentSize: NSSize, viewportSize: NSSize) -> NSPoint {
        let target = documentPoint(for: sourceAnchor, imageFrame: imageFrame)
        return clampedScrollOrigin(
            NSPoint(x: currentOrigin.x + target.x - currentDocumentPoint.x,
                    y: currentOrigin.y + target.y - currentDocumentPoint.y),
            documentSize: documentSize, viewportSize: viewportSize)
    }

    static func sourceAnchor(pointInDocument: NSPoint, imageFrame: NSRect) -> NSPoint {
        let x = imageFrame.width > 0 ? (pointInDocument.x - imageFrame.minX) / imageFrame.width : 0.5
        let y = imageFrame.height > 0 ? (pointInDocument.y - imageFrame.minY) / imageFrame.height : 0.5
        return NSPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    static func documentPoint(for anchor: NSPoint, imageFrame: NSRect) -> NSPoint {
        NSPoint(x: imageFrame.minX + min(1, max(0, anchor.x)) * imageFrame.width,
                y: imageFrame.minY + min(1, max(0, anchor.y)) * imageFrame.height)
    }
}

enum PreviewAdaptiveSizing {
    static let minimumOuterSize = NSSize(width: 320, height: 240)
    static let chromeAllowance = NSSize(width: 24, height: 72)

    static func frame(imagePixelSize: NSSize, backingScale: CGFloat, visibleFrame: NSRect) -> NSRect {
        let scale = ImageInspectionState.validScale(backingScale)
        let naturalOuter = NSSize(width: imagePixelSize.width / scale + chromeAllowance.width,
                                  height: imagePixelSize.height / scale + chromeAllowance.height)
        let fits = naturalOuter.width <= visibleFrame.width && naturalOuter.height <= visibleFrame.height
        let requested = fits
            ? NSSize(width: max(minimumOuterSize.width, naturalOuter.width), height: max(minimumOuterSize.height, naturalOuter.height))
            : visibleFrame.size
        return PreviewWindowPlacement.centeredFrame(ofSize: requested, within: visibleFrame)
    }
}

enum ImageInspectionMode: Equatable { case naturalFit, fit, manual }

struct ImageInspectionState: Equatable {
    static let minimumMagnification: CGFloat = 0.01
    static let maximumMagnification: CGFloat = 16
    static let zoomStep: CGFloat = 1.25

    private(set) var mode: ImageInspectionMode = .naturalFit
    private(set) var magnification: CGFloat = 1
    private(set) var fitMagnification: CGFloat = 1

    var effectiveMinimum: CGFloat { min(Self.minimumMagnification, fitMagnification) }

    mutating func fit(image: NSSize, viewport: NSSize, backingScale: CGFloat) {
        calculateFit(image: image, viewport: viewport, backingScale: backingScale, allowUpscale: true)
        mode = .fit
    }

    mutating func naturalFit(image: NSSize, viewport: NSSize, backingScale: CGFloat) {
        calculateFit(image: image, viewport: viewport, backingScale: backingScale, allowUpscale: false)
        mode = .naturalFit
    }

    private mutating func calculateFit(image: NSSize, viewport: NSSize, backingScale: CGFloat, allowUpscale: Bool) {
        let scale = Self.validScale(backingScale)
        let widthFit = max(0, viewport.width) * scale / max(1, image.width)
        let heightFit = max(0, viewport.height) * scale / max(1, image.height)
        let candidate = min(widthFit, heightFit)
        let limited = allowUpscale ? candidate : min(1, candidate)
        fitMagnification = limited.isFinite && limited > 0 ? min(limited, Self.maximumMagnification) : 1
        magnification = fitMagnification
    }

    mutating func setManual(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        magnification = min(Self.maximumMagnification, max(effectiveMinimum, value))
        mode = .manual
    }

    mutating func zoom(by factor: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        setManual(magnification * factor)
    }

    mutating func viewportChanged(image: NSSize, viewport: NSSize, backingScale: CGFloat) {
        if mode == .fit { fit(image: image, viewport: viewport, backingScale: backingScale) }
        else if mode == .naturalFit { naturalFit(image: image, viewport: viewport, backingScale: backingScale) }
    }

    mutating func userInitiatedResize(image: NSSize?, viewport: NSSize, backingScale: CGFloat) {
        if mode == .naturalFit { mode = .fit }
        guard mode == .fit, let image else { return }
        fit(image: image, viewport: viewport, backingScale: backingScale)
    }

    mutating func imageDidLoad(image: NSSize, viewport: NSSize, backingScale: CGFloat,
                               preservingManualMagnification: Bool) {
        if preservingManualMagnification && mode == .manual { return }
        if preservingManualMagnification && mode == .fit {
            fit(image: image, viewport: viewport, backingScale: backingScale)
            return
        }
        naturalFit(image: image, viewport: viewport, backingScale: backingScale)
    }

    mutating func select(_ mode: ImageInspectionMode, magnification: CGFloat? = nil) {
        self.mode = mode
        if mode == .manual, let magnification, magnification.isFinite, magnification > 0 {
            self.magnification = min(Self.maximumMagnification, max(effectiveMinimum, magnification))
        }
    }

    func presentationSize(image: NSSize, backingScale: CGFloat) -> NSSize {
        let scale = Self.validScale(backingScale)
        return NSSize(width: image.width * magnification / scale,
                      height: image.height * magnification / scale)
    }

    func documentSize(image: NSSize, viewport: NSSize, backingScale: CGFloat) -> NSSize {
        let imageSize = NSSize(width: image.width / Self.validScale(backingScale),
                               height: image.height / Self.validScale(backingScale))
        let scale = Self.validScale(magnification)
        return NSSize(width: imageSize.width + viewport.width / scale,
                      height: imageSize.height + viewport.height / scale)
    }

    static func validScale(_ scale: CGFloat) -> CGFloat { scale.isFinite && scale > 0 ? scale : 1 }
}

enum PreviewWindowPlacement {
    static let initialWindowSizeFraction: CGFloat = 0.8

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
            ofSize: NSSize(width: visibleFrame.width * initialWindowSizeFraction,
                           height: visibleFrame.height * initialWindowSizeFraction),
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
    case quickLook(UUID)
    case tracker(UUID)
    case error(UUID)
}

struct PreviewStateMachine: Equatable {
    private(set) var presentation: PreviewPresentation = .closed

    var activeRequestID: UUID? {
        switch presentation {
        case .closed: nil
        case .loading(let id), .image(let id), .quickLook(let id), .tracker(let id), .error(let id): id
        }
    }

    mutating func begin() -> UUID {
        let id = UUID()
        presentation = .loading(id)
        return id
    }

    @discardableResult
    mutating func showImage(for id: UUID) -> Bool {
        if presentation == .loading(id) {
            presentation = .image(id)
            return true
        }
        return presentation == .image(id)
    }

    @discardableResult
    mutating func showError(for id: UUID) -> Bool {
        guard presentation == .loading(id) else { return false }
        presentation = .error(id)
        return true
    }

    @discardableResult
    mutating func showQuickLook(for id: UUID) -> Bool {
        guard presentation == .loading(id) else { return false }
        presentation = .quickLook(id)
        return true
    }

    @discardableResult
    mutating func showTracker(for id: UUID) -> Bool {
        guard presentation == .loading(id) else { return false }
        presentation = .tracker(id)
        return true
    }

    mutating func dismiss() {
        presentation = .closed
    }
}

struct PreviewAttachmentState: Equatable {
    private(set) var isAttached = true

    mutating func detach() { isAttached = false }
    mutating func establishBrowserContext() { isAttached = true }
}

@MainActor
final class ImagePreviewContentController: NSViewController {
    private let scrollView = PreviewScrollView()
    private let documentView = PreviewDocumentView()
    private let imageView = PreviewImageView()
    private let peekOverlay = PreviewPeekOverlayView()
    private let spinner = NSProgressIndicator()
    private let messageLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "")
    private let zoomOutButton = NSButton()
    private let zoomInButton = NSButton()
    private let fitButton = NSButton()
    private let oneToOneButton = NSButton()
    private let naturalFitButton = NSButton()
    private var image: DecodedPreviewImage?
    private var sourcePixelSize: NSSize?
    private var imageRequestID: UUID?
    private var representationQuality: ImageRepresentationQuality?
    private var qualityStatus: PreviewRepresentationStatus?
    private var representationType: ImageRepresentationType?
    private var representationIdentity: PreviewResourceIdentity?
    private var representationGeometryIsCompatible = true
    var deliberateMagnificationAction: ((CGFloat) -> Void)?
    var explicitRAWDevelopmentAction: (() -> Void)?
    var peekRAWDevelopmentAction: ((RAWDevelopmentTrigger) -> Void)?
    private var peekState = PreviewPeekState()
    private var peekPointerInWindow = NSPoint.zero
    private var inspection = ImageInspectionState()
    private var isApplyingMagnification = false
    var onDismiss: (() -> Void)?
    var viewportSize: NSSize { scrollView.contentView.frame.size }
    var currentMagnification: CGFloat { inspection.magnification }
    var currentSourcePixelSize: NSSize? { sourcePixelSize }
    var currentRepresentationPixelSize: NSSize? { image?.pixelSize }
    var currentRepresentationDecodedBytes: UInt64 {
        guard let image else { return 0 }
        return image.estimatedDecodedBytes ?? UInt64.max
    }
    var currentRepresentationQuality: ImageRepresentationQuality? { representationQuality }
    var currentQualityStatus: PreviewRepresentationStatus? { qualityStatus }
    var currentRepresentationType: ImageRepresentationType? { representationType }
    var currentRepresentationIdentity: PreviewResourceIdentity? { representationIdentity }
    var currentRepresentationGeometryIsCompatible: Bool { representationGeometryIsCompatible }
    var currentDocumentFrame: NSRect { documentView.frame }
    var currentDisplayedImageFrame: NSRect { imageView.frame }
    var isPreviewImageVisible: Bool { image != nil && !imageView.isHidden }
    var isFitMode: Bool { inspection.mode != .manual }
    var inspectionSnapshot: WindowedInspectionSnapshot { WindowedInspectionSnapshot(mode: inspection.mode, magnification: inspection.magnification) }
    var currentSourceAnchorAtViewportCenter: NSPoint? { sourceAnchorAtViewportCenter() }
    var isPeekVisible: Bool { peekState.isVisible }
    var currentPeekAnchor: NSPoint? { peekOverlay.sourceAnchor }
    var isPeekRepresentationRetained: Bool { peekOverlay.retainsRepresentation }
    var currentPeekDetail: PreviewPeekDetail? { peekOverlay.detailLevel }

    func activateNaturalFit() {
        inspection.select(.naturalFit)
        guard let sourcePixelSize else { updateControls(); return }
        inspection.naturalFit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
    }

    func activateFullscreenFit() {
        inspection.select(.fit)
        guard let sourcePixelSize else { updateControls(); return }
        inspection.fit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
    }

    func restoreInspection(_ snapshot: WindowedInspectionSnapshot) {
        inspection.select(snapshot.mode, magnification: snapshot.magnification)
        guard let sourcePixelSize else { updateControls(); return }
        switch snapshot.mode {
        case .naturalFit: inspection.naturalFit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        case .fit: inspection.fit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        case .manual: inspection.setManual(snapshot.magnification)
        }
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
    }

    override func loadView() {
        let root = PreviewBackgroundView()
        root.translatesAutoresizingMaskIntoConstraints = false
        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 6
        controls.translatesAutoresizingMaskIntoConstraints = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.allowsMagnification = true
        scrollView.minMagnification = ImageInspectionState.minimumMagnification
        scrollView.maxMagnification = ImageInspectionState.maximumMagnification
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Self.canvasColor
        scrollView.contentView.drawsBackground = true
        scrollView.contentView.backgroundColor = Self.canvasColor
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.magnificationChanged = { [weak self] value, anchor in self?.nativeMagnificationChanged(value, anchorInWindow: anchor) }
        imageView.translatesAutoresizingMaskIntoConstraints = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.inspectionController = self
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.alignment = .center
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.lineBreakMode = .byWordWrapping
        configure(zoomOutButton, symbol: "minus.magnifyingglass", label: "Zoom out", action: #selector(zoomOut))
        configure(zoomInButton, symbol: "plus.magnifyingglass", label: "Zoom in", action: #selector(zoomIn))
        configure(fitButton, symbol: "arrow.up.left.and.arrow.down.right", label: "Fit to window", action: #selector(fitToWindow))
        configure(naturalFitButton, symbol: "viewfinder", label: "Natural fit", action: #selector(naturalFit))
        configure(oneToOneButton, symbol: "1.magnifyingglass", label: "Pixel-accurate 1:1", action: #selector(oneToOne))
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        [zoomOutButton, zoomLabel, zoomInButton, naturalFitButton, fitButton, oneToOneButton].forEach(controls.addArrangedSubview)
        documentView.addSubview(imageView)
        scrollView.documentView = documentView
        root.addSubview(scrollView)
        peekOverlay.translatesAutoresizingMaskIntoConstraints = false
        peekOverlay.isHidden = true
        root.addSubview(peekOverlay)
        root.addSubview(controls)
        root.addSubview(spinner)
        root.addSubview(messageLabel)
        NSLayoutConstraint.activate([
            controls.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            controls.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            controls.heightAnchor.constraint(equalToConstant: 28),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            peekOverlay.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            peekOverlay.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            peekOverlay.topAnchor.constraint(equalTo: scrollView.topAnchor),
            peekOverlay.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            messageLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 24),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24)
        ])
        root.layoutAction = { [weak self] in self?.viewportChanged() }
        view = root
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(viewportChanged), name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        showLoading()
    }

    static let canvasColor = NSColor(srgbRed: 16.0 / 255.0, green: 16.0 / 255.0, blue: 16.0 / 255.0, alpha: 1)

    func showLoading(preservingInspection: Bool = false) {
        dismissPeek()
        image = nil
        sourcePixelSize = nil
        imageRequestID = nil
        representationQuality = nil
        qualityStatus = nil
        representationType = nil
        representationIdentity = nil
        representationGeometryIsCompatible = true
        imageView.image = nil
        imageView.frame = .zero
        if !preservingInspection {
            inspection = ImageInspectionState()
            scrollView.magnification = 1
        }
        setControlsEnabled(false)
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
        spinner.startAnimation(nil)
    }

    func show(representation: ImageRepresentation, status: PreviewRepresentationStatus,
              preservingInspection: Bool = false) {
        if imageRequestID == representation.requestID, let representationQuality,
           self.representationType == representation.type,
           representation.quality < representationQuality { return }
        let isQualityReplacement = imageRequestID == representation.requestID && image != nil
        let inspectedAnchor = isQualityReplacement ? sourceAnchorAtViewportCenter() : nil
        let isCompatibleReplacement = isQualityReplacement && representation.geometryIsCompatible &&
            sourcePixelSize == representation.sourcePixelSize
        imageRequestID = representation.requestID
        representationQuality = representation.quality
        qualityStatus = status
        representationType = representation.type
        representationIdentity = representation.sourceIdentity
        representationGeometryIsCompatible = representation.geometryIsCompatible
        image = representation.image
        sourcePixelSize = representation.sourcePixelSize
        spinner.stopAnimation(nil)
        messageLabel.isHidden = true
        imageView.image = NSImage(cgImage: representation.image.cgImage,
                                  size: NSSize(width: representation.sourcePixelSize.width,
                                               height: representation.sourcePixelSize.height))
        updatePeekOverlay()
        if isCompatibleReplacement {
            setControlsEnabled(true)
            updateControls()
            return
        }
        if !preservingInspection && !isQualityReplacement { inspection = ImageInspectionState() }
        inspection.imageDidLoad(image: representation.sourcePixelSize, viewport: scrollView.contentView.frame.size,
                                backingScale: windowScale,
                                preservingManualMagnification: preservingInspection || isQualityReplacement)
        lastViewportSize = scrollView.contentView.frame.size
        lastBackingScale = windowScale
        applyMagnification(sourceAnchor: isQualityReplacement ? (inspectedAnchor ?? NSPoint(x: 0.5, y: 0.5))
                                                              : NSPoint(x: 0.5, y: 0.5),
                           centeringAnchor: true)
        updatePeekOverlay()
        setControlsEnabled(true)
        updateControls()
    }

    func show(image: DecodedPreviewImage, preservingInspection: Bool = false) {
        show(representation: ImageRepresentation(requestID: imageRequestID ?? UUID(), sourcePixelSize: image.pixelSize,
                                                 image: image, quality: .full),
             status: .full, preservingInspection: preservingInspection)
    }

    func show(error: Error) {
        dismissPeek()
        self.image = nil
        sourcePixelSize = nil
        imageRequestID = nil
        representationQuality = nil
        qualityStatus = nil
        representationType = nil
        representationIdentity = nil
        representationGeometryIsCompatible = true
        imageView.image = nil
        setControlsEnabled(false)
        spinner.stopAnimation(nil)
        messageLabel.stringValue = error.localizedDescription
        messageLabel.isHidden = false
    }

    func clear() {
        dismissPeek()
        spinner.stopAnimation(nil)
        image = nil
        sourcePixelSize = nil
        imageRequestID = nil
        representationQuality = nil
        qualityStatus = nil
        representationType = nil
        representationIdentity = nil
        representationGeometryIsCompatible = true
        imageView.image = nil
        imageView.frame = .zero
        inspection = ImageInspectionState()
        scrollView.magnification = 1
        setControlsEnabled(false)
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
    }

    private var windowScale: CGFloat { ImageInspectionState.validScale(view.window?.backingScaleFactor ?? 1) }

    @discardableResult
    func pressPeek(isRepeat: Bool, pointerInWindow: NSPoint? = nil) -> Bool {
        guard image != nil else { return false }
        guard peekState.press(isRepeat: isRepeat) else { return true }
        peekPointerInWindow = pointerInWindow ?? initialPeekCenter()
        peekOverlay.isHidden = false
        updatePeekOverlay()
        if representationType == .embeddedRAW,
           !PreviewPeekGeometry.hasFullSourceDetail(sourceSize: sourcePixelSize,
                                                    representationSize: image?.pixelSize,
                                                    geometryIsCompatible: representationGeometryIsCompatible) {
            peekRAWDevelopmentAction?(.peek)
        }
        return true
    }

    private func initialPeekCenter() -> NSPoint {
        guard let window = view.window else { return NSPoint(x: view.bounds.midX, y: view.bounds.midY) }
        let mouse = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let displayedImageFrame = imageView.convert(imageView.bounds, to: nil)
        let imageCenter = NSPoint(x: displayedImageFrame.midX, y: displayedImageFrame.midY)
        return PreviewPeekPlacement.initialCenter(mouseInWindow: mouse,
                                                  displayedImageFrameInWindow: displayedImageFrame,
                                                  imageCenterInWindow: imageCenter)
    }

    @discardableResult
    func releasePeek() -> Bool {
        guard peekState.isKeyDown || peekState.isVisible else { return false }
        peekState.release()
        peekOverlay.clear()
        peekOverlay.isHidden = true
        return true
    }

    func dismissPeek() {
        peekState.dismiss()
        peekOverlay.clear()
        peekOverlay.isHidden = true
    }

    func updatePeekPointer(_ pointerInWindow: NSPoint) {
        guard peekState.isVisible else { return }
        peekPointerInWindow = pointerInWindow
        updatePeekOverlay()
    }

    private func updatePeekOverlay() {
        guard peekState.isVisible, let image, let sourcePixelSize else { return }
        let pointInRoot = view.convert(peekPointerInWindow, from: nil)
        let center = peekOverlay.convert(pointInRoot, from: view)
        let pointInClip = scrollView.contentView.convert(peekPointerInWindow, from: nil)
        let pointInDocument = documentView.convert(pointInClip, from: scrollView.contentView)
        let anchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: pointInDocument,
                                                          imageFrame: imageView.frame)
        let detail: PreviewPeekDetail
        if case .developing? = qualityStatus { detail = .developing }
        else if case .developmentUnavailable? = qualityStatus { detail = .unavailable }
        else if representationQuality == .reduced {
            detail = .reduced
        } else if representationQuality == .unknown || !representationGeometryIsCompatible {
            detail = .geometryUnverified
        } else {
            detail = .fullSource
        }
        peekOverlay.update(image: image.cgImage, sourceSize: sourcePixelSize,
                           sourceAnchor: anchor, center: center,
                           backingScale: windowScale, detail: detail)
    }

    func backingScaleDidChange() { viewportChanged() }

    func fullscreenPresentationWillBegin() {
        dismissPeek()
        imageView.isHidden = true
    }

    func fullscreenPresentationDidCancel() {
        dismissPeek()
        imageView.isHidden = false
    }

    func fullscreenPresentationDidChange() {
        dismissPeek()
        let shouldCentreImage = inspection.mode != .manual
        view.layoutSubtreeIfNeeded()
        scrollView.layoutSubtreeIfNeeded()
        scrollView.contentView.layoutSubtreeIfNeeded()
        guard image != nil, let sourcePixelSize else {
            imageView.isHidden = false
            return
        }
        inspection.viewportChanged(image: sourcePixelSize,
                                   viewport: scrollView.contentView.frame.size,
                                   backingScale: windowScale)
        lastViewportSize = scrollView.contentView.frame.size
        lastBackingScale = windowScale
        if shouldCentreImage {
            applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
        } else {
            applyMagnification(anchor: nil)
        }
        imageView.isHidden = false
    }

    func userInitiatedWindowResize(preservingSourceAnchor: NSPoint? = nil) {
        let wasManual = inspection.mode == .manual
        let sourceAnchor = wasManual
            ? (preservingSourceAnchor ?? sourceAnchorAtViewportCenter() ?? NSPoint(x: 0.5, y: 0.5))
            : NSPoint(x: 0.5, y: 0.5)
        inspection.userInitiatedResize(image: sourcePixelSize,
                                       viewport: scrollView.contentView.frame.size,
                                       backingScale: windowScale)
        lastViewportSize = scrollView.contentView.frame.size
        lastBackingScale = windowScale
        applyMagnification(sourceAnchor: sourceAnchor, centeringAnchor: true)
        updateControls()
    }

    func previewWindowDidBecomeKey() {
        guard image != nil else { return }
        applyMagnification(anchor: nil)
    }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.bezelStyle = .toolbar
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = action
    }

    private func setControlsEnabled(_ enabled: Bool) {
        [zoomOutButton, zoomInButton, naturalFitButton, fitButton, oneToOneButton].forEach { $0.isEnabled = enabled }
    }

    private func updateDocumentSize() {
        guard image != nil, let sourcePixelSize else { return }
        let scale = ImageInspectionState.validScale(windowScale)
        let imageSize = NSSize(width: sourcePixelSize.width / scale, height: sourcePixelSize.height / scale)
        let documentSize = inspection.documentSize(image: sourcePixelSize,
                                                   viewport: scrollView.contentView.frame.size,
                                                   backingScale: windowScale)
        let documentFrame = NSRect(origin: .zero, size: documentSize)
        let imageFrame = NSRect(x: (documentSize.width - imageSize.width) / 2,
                                y: (documentSize.height - imageSize.height) / 2,
                                width: imageSize.width, height: imageSize.height)
        if documentView.frame != documentFrame { documentView.frame = documentFrame }
        if imageView.frame != imageFrame { imageView.frame = imageFrame }
    }

    private func applyMagnification(anchor: NSPoint?) {
        guard image != nil, sourcePixelSize != nil else { return }
        let pointInDocument = documentView.convert(anchor ?? viewportCenter, from: scrollView.contentView)
        let sourceAnchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: pointInDocument, imageFrame: imageView.frame)
        applyMagnification(sourceAnchor: sourceAnchor)
    }

    private func applyMagnification(sourceAnchor: NSPoint, centeringAnchor: Bool = false) {
        guard image != nil, sourcePixelSize != nil else { return }
        guard !isApplyingMagnification else { return }
        isApplyingMagnification = true
        defer { isApplyingMagnification = false }
        scrollView.minMagnification = inspection.effectiveMinimum
        updateDocumentSize()
        guard scrollView.window?.isVisible == true else {
            updateControls()
            return
        }
        let stableAnchor = PreviewViewportGeometry.documentPoint(for: sourceAnchor, imageFrame: imageView.frame)
        scrollView.setMagnification(inspection.magnification, centeredAt: stableAnchor)
        if centeringAnchor {
            centerSourceAnchor(sourceAnchor)
        } else {
            preserveSourceAnchor(sourceAnchor, atViewportPoint: viewportCenter)
        }
        updateControls()
        updatePeekOverlay()
    }

    private func centerSourceAnchor(_ anchor: NSPoint) {
        let clipView = scrollView.contentView
        let target = PreviewViewportGeometry.documentPoint(for: anchor, imageFrame: imageView.frame)
        let current = documentView.convert(viewportCenter, from: clipView)
        let origin = NSPoint(x: clipView.bounds.origin.x + target.x - current.x,
                            y: clipView.bounds.origin.y + target.y - current.y)
        clipView.scroll(to: origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    private func updateControls() {
        let percent = Int((inspection.magnification * 100).rounded())
        let qualitySuffix: String
        switch qualityStatus {
        case .upgrading: qualitySuffix = " · Loading full quality"
        case .limited: qualitySuffix = " · Reduced quality"
        case .embedded: qualitySuffix = " · Embedded preview"
        case .developing: qualitySuffix = " · Developing RAW…"
        case .developed: qualitySuffix = " · Developed RAW"
        case .developmentUnavailable: qualitySuffix = " · RAW development unavailable"
        case .full, .none: qualitySuffix = ""
        }
        switch inspection.mode {
        case .naturalFit: zoomLabel.stringValue = "Natural · \(percent)%\(qualitySuffix)"
        case .fit: zoomLabel.stringValue = "Fit · \(percent)%\(qualitySuffix)"
        case .manual: zoomLabel.stringValue = "\(percent)%\(qualitySuffix)"
        }
        zoomOutButton.isEnabled = image != nil && inspection.magnification > inspection.effectiveMinimum
        zoomInButton.isEnabled = sourcePixelSize != nil && inspection.magnification < ImageInspectionState.maximumMagnification
        fitButton.isEnabled = sourcePixelSize != nil
        naturalFitButton.isEnabled = sourcePixelSize != nil
        oneToOneButton.isEnabled = sourcePixelSize != nil
    }

    @objc private func zoomIn() { zoom(by: ImageInspectionState.zoomStep, anchor: viewportCenter) }
    @objc private func zoomOut() { zoom(by: 1 / ImageInspectionState.zoomStep, anchor: viewportCenter) }
    @objc private func fitToWindow() {
        guard let sourcePixelSize else { return }
        inspection.fit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
    }
    @objc private func naturalFit() {
        guard let sourcePixelSize else { return }
        inspection.naturalFit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
    }
    @objc private func oneToOne() {
        inspection.setManual(1)
        applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
        deliberateMagnificationAction?(inspection.magnification)
    }

    private var viewportCenter: NSPoint {
        NSPoint(x: scrollView.contentView.bounds.midX, y: scrollView.contentView.bounds.midY)
    }

    private func zoom(by factor: CGFloat, anchor: NSPoint?) {
        guard image != nil else { return }
        let previousMagnification = inspection.magnification
        inspection.zoom(by: factor)
        applyMagnification(anchor: anchor)
        if factor > 1 && inspection.magnification > previousMagnification {
            deliberateMagnificationAction?(inspection.magnification)
        }
    }

    private func sourceAnchorAtViewportCenter() -> NSPoint? {
        sourceAnchor(atViewportPoint: viewportCenter)
    }

    private func sourceAnchor(atViewportPoint point: NSPoint) -> NSPoint? {
        guard sourcePixelSize != nil else { return nil }
        let documentPoint = documentView.convert(point, from: scrollView.contentView)
        return PreviewViewportGeometry.sourceAnchor(pointInDocument: documentPoint, imageFrame: imageView.frame)
    }

    func nativeMagnificationChanged(_ value: CGFloat, anchorInWindow: NSPoint) {
        guard image != nil else { return }
        let previousMagnification = inspection.magnification
        let sourceDocumentPoint = documentView.convert(anchorInWindow, from: nil)
        let sourceAnchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: sourceDocumentPoint,
                                                                imageFrame: imageView.frame)
        inspection.setManual(value)
        updateDocumentSize()
        let viewportPoint = scrollView.contentView.convert(anchorInWindow, from: nil)
        preserveSourceAnchor(sourceAnchor, atViewportPoint: viewportPoint)
        updateControls()
        updatePeekOverlay()
        if inspection.magnification > previousMagnification { deliberateMagnificationAction?(inspection.magnification) }
    }

    private func preserveSourceAnchor(_ sourceAnchor: NSPoint, atViewportPoint point: NSPoint) {
        let clip = scrollView.contentView
        let currentDocumentPoint = documentView.convert(point, from: clip)
        let origin = PreviewViewportGeometry.scrollOriginPreserving(
            sourceAnchor: sourceAnchor,
            imageFrame: imageView.frame,
            currentDocumentPoint: currentDocumentPoint,
            currentOrigin: clip.bounds.origin,
            documentSize: documentView.frame.size,
            viewportSize: clip.bounds.size)
        _ = panViewport(to: origin)
    }

    @objc private func viewportChanged() {
        guard !isApplyingMagnification, !scrollView.isHandlingNativeMagnification else { return }
        guard image != nil else { return }
        let viewport = scrollView.contentView.frame.size
        let oldScale = lastBackingScale
        let viewportDidResize = lastViewportSize != viewport
        lastViewportSize = viewport
        lastBackingScale = windowScale
        if oldScale != windowScale || viewportDidResize {
            guard let sourcePixelSize else { return }
            inspection.viewportChanged(image: sourcePixelSize, viewport: viewport, backingScale: windowScale)
            applyMagnification(anchor: nil)
        } else {
            updateDocumentSize()
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        updatePeekOverlay()
    }

    private var lastBackingScale: CGFloat = 1
    private var lastViewportSize: NSSize?

    func handle(keyCode: UInt16, command: Bool) -> Bool {
        guard command, image != nil else { return false }
        switch keyCode {
        case 29: fitToWindow(); return true
        case 18: oneToOne(); return true
        case 126: zoomIn(); return true
        case 125: zoomOut(); return true
        case 19: naturalFit(); return true
        default: return false
        }
    }

    func handleMagnificationShortcut(characters: String, unmodifiedCharacters: String) -> Bool {
        guard image != nil,
              let action = PreviewMagnificationShortcut.action(characters: characters,
                                                               unmodifiedCharacters: unmodifiedCharacters) else { return false }
        switch action {
        case .zoomIn: zoomIn()
        case .zoomOut: zoomOut()
        }
        return true
    }

    func toggleDoubleClick(at point: NSPoint) {
        guard let sourcePixelSize else { return }
        let previousMagnification = inspection.magnification
        if inspection.mode != .manual { inspection.setManual(1); applyMagnification(anchor: point) }
        else {
            inspection.naturalFit(image: sourcePixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
            applyMagnification(sourceAnchor: NSPoint(x: 0.5, y: 0.5), centeringAnchor: true)
        }
        if inspection.magnification > previousMagnification {
            deliberateMagnificationAction?(inspection.magnification)
        }
    }

    @discardableResult
    func pan(dx: CGFloat, dy: CGFloat) -> Bool {
        guard image != nil else { return false }
        let clip = scrollView.contentView
        let delta = PreviewViewportGeometry.keyboardPanDelta(
            contentDirection: NSPoint(x: dx * 0.1, y: dy * 0.1),
            viewportSize: clip.frame.size,
            magnification: inspection.magnification,
            flipped: clip.isFlipped
        )
        return panViewport(to: NSPoint(x: clip.bounds.origin.x + delta.x,
                                      y: clip.bounds.origin.y + delta.y))
    }

    @discardableResult
    func panViewport(to proposedOrigin: NSPoint) -> Bool {
        guard image != nil else { return false }
        let clip = scrollView.contentView
        let origin = PreviewViewportGeometry.clampedScrollOrigin(proposedOrigin,
                                                                 documentSize: documentView.frame.size,
                                                                 viewportSize: clip.bounds.size)
        guard origin != clip.bounds.origin else { return false }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        updatePeekOverlay()
        return true
    }

    func performCommand(_ command: PreviewContentCommand) {
        switch command {
        case .fit: fitToWindow()
        case .naturalFit: naturalFit()
        case .oneToOne: oneToOne()
        }
    }

    func handle(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, characters: String, unmodifiedCharacters: String) -> Bool {
        guard image != nil else { return false }
        let command = modifiers.contains(.command)
        let option = modifiers.contains(.option)
        let control = modifiers.contains(.control)
        if command && !option && !control && !modifiers.contains(.shift) {
            if PreviewRAWDevelopmentShortcut.matches(characters: characters, unmodifiedCharacters: unmodifiedCharacters) {
                guard representationType == .embeddedRAW else { return false }
                explicitRAWDevelopmentAction?()
                return true
            }
            if let action = PreviewMagnificationShortcut.action(characters: characters, unmodifiedCharacters: unmodifiedCharacters) {
                action == .zoomIn ? zoomIn() : zoomOut()
                return true
            }
            switch keyCode {
            case 29: fitToWindow(); return true
            case 18: oneToOne(); return true
            case 19: naturalFit(); return true
            case 126: zoomIn(); return true
            case 125: zoomOut(); return true
            default: return false
            }
        }
        if case let .pan(dx, dy)? = PreviewArrowCommand.operation(keyCode: keyCode, modifiers: modifiers) {
            return pan(dx: dx, dy: dy)
        }
        return false
    }

    func setDevelopmentStatus(_ status: PreviewRepresentationStatus) {
        guard image != nil else { return }
        qualityStatus = status
        updateControls()
        updatePeekOverlay()
    }

}

struct WindowedInspectionSnapshot: Equatable {
    let mode: ImageInspectionMode
    let magnification: CGFloat
}

enum PreviewContentCommand { case fit, naturalFit, oneToOne }

@MainActor
private final class PreviewScrollView: NSScrollView {
    var magnificationChanged: ((CGFloat, NSPoint) -> Void)?
    private(set) var isHandlingNativeMagnification = false
    override func magnify(with event: NSEvent) {
        let anchorInWindow = event.locationInWindow
        isHandlingNativeMagnification = true
        defer { isHandlingNativeMagnification = false }
        super.magnify(with: event)
        magnificationChanged?(magnification, anchorInWindow)
    }
}

@MainActor
private final class PreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    weak var inspectionController: ImagePreviewContentController?

    override func mouseDown(with event: NSEvent) {
        inspectionController?.updatePeekPointer(event.locationInWindow)
        if event.clickCount == 2 {
            let anchor = enclosingScrollView?.contentView.convert(event.locationInWindow, from: nil) ?? .zero
            inspectionController?.toggleDoubleClick(at: anchor)
            return
        }
        let start = event.locationInWindow
        let origin = enclosingScrollView?.contentView.bounds.origin ?? .zero
        while true {
            guard let next = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture, inMode: .eventTracking, dequeue: true) else { break }
            if next.type == .leftMouseUp { break }
            guard let clip = enclosingScrollView?.contentView else { continue }
            let current = next.locationInWindow
            inspectionController?.updatePeekPointer(current)
            let delta = PreviewViewportGeometry.documentPanDelta(
                pointerDelta: NSPoint(x: current.x - start.x, y: current.y - start.y),
                magnification: (inspectionController?.currentMagnification ?? 1),
                flipped: clip.isFlipped
            )
            _ = inspectionController?.panViewport(to: NSPoint(x: origin.x + delta.x,
                                                              y: origin.y + delta.y))
        }
    }
}

@MainActor
private final class PreviewPeekOverlayView: NSView {
    private var cgImage: CGImage?
    private var image: NSImage?
    private var sourceSize = NSSize.zero
    private var anchor = NSPoint(x: 0.5, y: 0.5)
    private var pointerCenter = NSPoint.zero
    private var backingScale: CGFloat = 1
    private var detail: PreviewPeekDetail = .reduced
    var sourceAnchor: NSPoint? { image == nil ? nil : anchor }
    var retainsRepresentation: Bool { image != nil || cgImage != nil }
    var detailLevel: PreviewPeekDetail? { image == nil ? nil : detail }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(image cgImage: CGImage, sourceSize: NSSize, sourceAnchor: NSPoint,
                center: NSPoint, backingScale: CGFloat, detail: PreviewPeekDetail) {
        if self.cgImage !== cgImage {
            self.cgImage = cgImage
            image = NSImage(cgImage: cgImage,
                            size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        self.sourceSize = sourceSize
        anchor = sourceAnchor
        pointerCenter = center
        self.backingScale = ImageInspectionState.validScale(backingScale)
        self.detail = detail
        needsDisplay = true
    }

    func clear() {
        cgImage = nil
        image = nil
        sourceSize = .zero
        anchor = NSPoint(x: 0.5, y: 0.5)
        pointerCenter = .zero
        detail = .reduced
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let cgImage else { return }
        let diameter = PreviewPeekGeometry.loupeDiameter
        let loupeRect = NSRect(x: pointerCenter.x - diameter / 2,
                               y: pointerCenter.y - diameter / 2,
                               width: diameter, height: diameter)
        NSGraphicsContext.saveGraphicsState()
        let circle = NSBezierPath(ovalIn: loupeRect)
        circle.addClip()
        ImagePreviewContentController.canvasColor.setFill()
        loupeRect.fill()
        let crop = PreviewPeekGeometry.representationCrop(
            sourceSize: sourceSize,
            representationSize: NSSize(width: cgImage.width, height: cgImage.height),
            anchor: anchor, backingScale: backingScale
        )
        image.draw(in: loupeRect, from: crop, operation: .sourceOver,
                   fraction: 1, respectFlipped: false, hints: nil)
        let label = detailLabel
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let textSize = (label as NSString).size(withAttributes: attributes)
        let badge = NSRect(x: loupeRect.midX - textSize.width / 2 - 7,
                           y: loupeRect.minY + 12,
                           width: textSize.width + 14, height: textSize.height + 5)
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        (label as NSString).draw(at: NSPoint(x: badge.minX + 7, y: badge.minY + 2),
                                 withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.72).setStroke()
        let border = NSBezierPath(ovalIn: loupeRect.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    private var detailLabel: String {
        switch detail {
        case .fullSource: "100%"
        case .reduced: "100% · Reduced detail"
        case .geometryUnverified: "100% · Geometry unverified"
        case .developing: "100% · Developing RAW…"
        case .unavailable: "100% · Development unavailable"
        }
    }
}

@MainActor
private final class PreviewDocumentView: NSView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func draw(_ dirtyRect: NSRect) {
        ImagePreviewContentController.canvasColor.setFill()
        dirtyRect.fill()
    }
}

@MainActor
private final class PreviewBackgroundView: NSView {
    var layoutAction: (() -> Void)?

    override func layout() {
        super.layout()
        layoutAction?()
    }

    override func draw(_ dirtyRect: NSRect) {
        ImagePreviewContentController.canvasColor.setFill()
        dirtyRect.fill()
    }

    override var isOpaque: Bool { true }
}

@MainActor
final class ImagePreviewWindow: NSWindow {
    static let previewCollectionBehavior: NSWindow.CollectionBehavior = [.fullScreenPrimary]

    var dismissAction: (() -> Void)?
    var navigateAction: ((PreviewImageNavigationDirection) -> Void)?
    var toggleFullscreenAction: (() -> Void)?
    var toggleTrackerPlaybackAction: (() -> Void)?
    var stopTrackerPlaybackAction: (() -> Void)?
    var commonKeyDown: ((NSEvent) -> Bool)?
    var commonKeyUp: ((NSEvent) -> Bool)?
    var imageRendererIsActive = true
    var trackerRendererIsActive = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func mouseMoved(with event: NSEvent) {
        (contentViewController as? ImagePreviewContentController)?.updatePeekPointer(event.locationInWindow)
        super.mouseMoved(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        (contentViewController as? ImagePreviewContentController)?.updatePeekPointer(event.locationInWindow)
        super.mouseDragged(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, commonKeyDown?(event) == true { return }
        if event.type == .keyUp, commonKeyUp?(event) == true { return }
        super.sendEvent(event)
    }

    override func performClose(_ sender: Any?) {
        if let dismissAction { dismissAction() }
        else { super.performClose(sender) }
    }

    @objc func previousImage(_ sender: Any?) { navigateAction?(.previous) }
    @objc func nextImage(_ sender: Any?) { navigateAction?(.next) }
    @objc func dismissPreview(_ sender: Any?) { dismissAction?() }
    @objc func togglePreviewFullscreen(_ sender: Any?) { toggleFullscreenAction?() }
    @objc func toggleTrackerPlayback(_ sender: Any?) { toggleTrackerPlaybackAction?() }
    @objc func stopTrackerPlayback(_ sender: Any?) { stopTrackerPlaybackAction?() }
    @objc func previewFit(_ sender: Any?) {
        guard imageRendererIsActive else { return }
        (contentViewController as? ImagePreviewContentController)?.performCommand(.fit)
    }
    @objc func previewNaturalFit(_ sender: Any?) {
        guard imageRendererIsActive else { return }
        (contentViewController as? ImagePreviewContentController)?.performCommand(.naturalFit)
    }
    @objc func previewOneToOne(_ sender: Any?) {
        guard imageRendererIsActive else { return }
        (contentViewController as? ImagePreviewContentController)?.performCommand(.oneToOne)
    }
    @objc func developRAW(_ sender: Any?) {
        guard imageRendererIsActive else { return }
        (contentViewController as? ImagePreviewContentController)?.explicitRAWDevelopmentAction?()
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if [#selector(toggleTrackerPlayback(_:)), #selector(stopTrackerPlayback(_:))]
            .contains(where: { $0 == menuItem.action }) {
            return trackerRendererIsActive
        }
        if menuItem.action == #selector(developRAW(_:)) {
            return imageRendererIsActive &&
                (contentViewController as? ImagePreviewContentController)?.currentRepresentationType == .embeddedRAW
        }
        if [#selector(previewFit(_:)), #selector(previewNaturalFit(_:)), #selector(previewOneToOne(_:))]
            .contains(where: { $0 == menuItem.action }) {
            return imageRendererIsActive
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if imageRendererIsActive,
           PreviewPeekKeyCommand.isUnmodifiedP(characters: event.characters ?? "",
                                                unmodifiedCharacters: event.charactersIgnoringModifiers ?? "",
                                                modifiers: modifiers) {
            _ = (contentViewController as? ImagePreviewContentController)?.pressPeek(
                isRepeat: event.isARepeat)
            return
        }
        if modifiers == [.control, .command], event.keyCode == 3 {
            toggleFullscreenAction?()
            return
        }
        if modifiers == [.command], event.keyCode == 13 {
            dismissAction?()
            return
        }
        if modifiers.isEmpty, event.keyCode == 49 {
            dismissAction?()
            return
        }
        if modifiers.isEmpty, event.keyCode == 53 {
            if styleMask.contains(.fullScreen) { toggleFullscreenAction?() }
            else { dismissAction?() }
            return
        }
        if imageRendererIsActive,
           let contentController = contentViewController as? ImagePreviewContentController,
           contentController.handle(keyCode: event.keyCode, modifiers: modifiers,
                                    characters: event.characters ?? "",
                                    unmodifiedCharacters: event.charactersIgnoringModifiers ?? "") {
            return
        }
        if let arrowOperation = PreviewArrowCommand.operation(keyCode: event.keyCode, modifiers: modifiers) {
            switch arrowOperation {
            case .previousImage: navigateAction?(.previous)
            case .nextImage: navigateAction?(.next)
            case .pan:
                guard imageRendererIsActive else { super.keyDown(with: event); return }
                _ = (contentViewController as? ImagePreviewContentController)?.handle(
                    keyCode: event.keyCode, modifiers: modifiers,
                    characters: event.characters ?? "",
                    unmodifiedCharacters: event.charactersIgnoringModifiers ?? "")
            }
            return
        }
        if [123, 124, 125, 126].contains(event.keyCode),
           !modifiers.intersection([.command, .option, .control, .shift]).isEmpty {
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if imageRendererIsActive,
           PreviewPeekKeyCommand.isP(characters: event.characters ?? "",
                                     unmodifiedCharacters: event.charactersIgnoringModifiers ?? ""),
           (contentViewController as? ImagePreviewContentController)?.releasePeek() == true {
            return
        }
        super.keyUp(with: event)
    }
}

@MainActor
final class ImagePreviewController: NSObject, NSWindowDelegate {
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "ImagePreview")
    private var liveResizeStartSize: NSSize?
    private var liveResizeStartAnchor: NSPoint?
    private weak var owner: BrowserViewController?
    private let window: ImagePreviewWindow
    private let imageRenderer: ImagePreviewRenderer
    private var contentController: ImagePreviewContentController { imageRenderer.contentController }
    private let quickLookRenderer = QuickLookPreviewRenderer()
    private var trackerRenderer: TrackerPreviewRenderer?
    private var rendererTransitionTask: Task<Void, Never>?
    private var rendererTransitionToken: UUID?
    private var activeRenderer: PreviewRendererKind = .image
    private var state = PreviewStateMachine()
    private var currentURL: URL?
    private var initialSizing = PreviewInitialSizingState()
    private var presentationBudgetTask: Task<Void, Never>?
    private var requestStartedAt: ContinuousClock.Instant?
    private var isApplyingInitialFrame = false
    private var windowedInspection: WindowedInspectionSnapshot?
    private var fullscreenInspection: WindowedInspectionSnapshot?
    private var retainedImageInspection: WindowedInspectionSnapshot?
    private var fullscreenState = PreviewFullscreenState()
    private var attachment = PreviewAttachmentState()
    private var needsFullscreenRendererFinalization = false
    private var isFullscreenFinalizationScheduled = false
    var isAttachedToBrowser: Bool { attachment.isAttached }
    var previewWindow: ImagePreviewWindow { window }
    var rendererKind: PreviewRendererKind { activeRenderer }
    var inspectionSnapshot: WindowedInspectionSnapshot { contentController.inspectionSnapshot }
    var isPeekVisible: Bool { contentController.isPeekVisible }
    var isQuickLookRendererDisposed: Bool { quickLookRenderer.isDisposed }
    var isTrackerRendererDisposed: Bool { trackerRenderer?.isDisposed ?? false }
    var isInitialPresentationPending: Bool { initialSizing.isPresentationPending }

    init(owner: BrowserViewController, coordinator: ImageLoadingCoordinator = .shared) {
        self.owner = owner
        imageRenderer = ImagePreviewRenderer(coordinator: coordinator)
        window = ImagePreviewWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 320, height: 240)),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init()
        window.acceptsMouseMovedEvents = true
        window.title = "Image Preview"
        window.level = .normal
        window.isOpaque = true
        window.backgroundColor = ImagePreviewContentController.canvasColor
        window.collectionBehavior = ImagePreviewWindow.previewCollectionBehavior
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 240)
        window.delegate = self
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(observeWindowActivation(_:)),
                                                   name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidResignActive(_:)),
                                               name: NSApplication.didResignActiveNotification, object: NSApp)
        window.dismissAction = { [weak self] in self?.dismissFromAnyPresentation() }
        window.navigateAction = { [weak self] direction in self?.navigateImage(direction) }
        window.toggleFullscreenAction = { [weak self] in self?.toggleFullscreen() }
        window.toggleTrackerPlaybackAction = { [weak self] in self?.trackerRenderer?.togglePlayback() }
        window.stopTrackerPlaybackAction = { [weak self] in self?.trackerRenderer?.stopPlayback() }
        window.commonKeyDown = { [weak self] event in self?.handleCommonKeyDown(event) ?? false }
        window.commonKeyUp = { [weak self] event in self?.handleCommonKeyUp(event) ?? false }
        window.contentViewController = contentController
        imageRenderer.onMetadata = { [weak self] requestID, geometry in
            self?.presentInitialWindow(requestID: requestID, geometry: geometry)
        }
        imageRenderer.onReady = { [weak self] requestID in
            guard let self, self.state.showImage(for: requestID) else { return }
            if self.needsFullscreenRendererFinalization,
               self.fullscreenState.phase == .fullscreen,
               !self.isFullscreenFinalizationScheduled {
                self.finalizeFullscreenRendererPresentation()
            }
        }
        imageRenderer.onFailure = { [weak self] requestID, _ in
            guard let self else { return }
            self.presentInitialWindow(requestID: requestID, geometry: nil)
            _ = self.state.showError(for: requestID)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func present(url: URL, preservingInspection: Bool = false) {
        if initialSizing.isPresentationPending {
            dismiss()
            return
        }
        let isNewPreviewSession = state.presentation == .closed
        contentController.dismissPeek()
        let wasDetached = !attachment.isAttached
        attachment.establishBrowserContext()
        if wasDetached { logger.info("preview_session_attached") }
        let effectivePreservation = preservingInspection ||
            (!isNewPreviewSession && contentController.inspectionSnapshot.mode == .manual)
        let requestID = state.begin()
        requestStartedAt = .now
        currentURL = url
        if isNewPreviewSession {
            initialSizing.begin(requestID: requestID)
        } else if preservingInspection {
            initialSizing.invalidate()
        }
        window.title = url.lastPathComponent
        let destinationRenderer = PreviewResourcePolicy.renderer(for: url)
        if (activeRenderer == .tracker && destinationRenderer != .tracker) || rendererTransitionTask != nil {
            scheduleRendererTransition(destinationRenderer, url: url, requestID: requestID,
                                       isNewPreviewSession: isNewPreviewSession,
                                       preservingInspection: effectivePreservation)
            return
        }
        activateRenderer(destinationRenderer, url: url, requestID: requestID,
                         isNewPreviewSession: isNewPreviewSession,
                         preservingInspection: effectivePreservation)
    }

    private func scheduleRendererTransition(_ renderer: PreviewRendererKind, url: URL,
                                            requestID: UUID, isNewPreviewSession: Bool,
                                            preservingInspection: Bool) {
        let previousTask = rendererTransitionTask
        let token = UUID()
        rendererTransitionToken = token
        rendererTransitionTask = Task { [weak self] in
            await previousTask?.value
            guard let self, self.state.activeRequestID == requestID else {
                if self?.rendererTransitionToken == token { self?.rendererTransitionTask = nil }
                return
            }
            if self.activeRenderer == .tracker && renderer != .tracker {
                await self.trackerRenderer?.deactivate()
            }
            guard self.state.activeRequestID == requestID else {
                if self.rendererTransitionToken == token { self.rendererTransitionTask = nil }
                return
            }
            self.activateRenderer(renderer, url: url, requestID: requestID,
                                  isNewPreviewSession: isNewPreviewSession,
                                  preservingInspection: preservingInspection)
            if self.rendererTransitionToken == token {
                self.rendererTransitionToken = nil
                self.rendererTransitionTask = nil
            }
        }
    }

    private func activateRenderer(_ renderer: PreviewRendererKind, url: URL, requestID: UUID,
                                  isNewPreviewSession: Bool, preservingInspection: Bool) {
        switch renderer {
        case .image:
            activateImageRenderer(url: url, requestID: requestID,
                                  isNewPreviewSession: isNewPreviewSession,
                                  preservingInspection: preservingInspection)
        case .quickLook:
            activateQuickLookRenderer(url: url, requestID: requestID,
                                      isNewPreviewSession: isNewPreviewSession,
                                      preservingInspection: !isNewPreviewSession || preservingInspection)
        case .tracker:
            activateTrackerRenderer(url: url, requestID: requestID,
                                    isNewPreviewSession: isNewPreviewSession,
                                    preservingInspection: preservingInspection)
        }
    }

    private func trackerRendererForActivation() -> TrackerPreviewRenderer {
        if let trackerRenderer { return trackerRenderer }
        let renderer = TrackerPreviewRenderer()
        trackerRenderer = renderer
        return renderer
    }

    private func activateImageRenderer(url: URL, requestID: UUID,
                                       isNewPreviewSession: Bool, preservingInspection: Bool) {
        let isReturningFromOtherRenderer = activeRenderer != .image
        quickLookRenderer.deactivate()
        if isReturningFromOtherRenderer {
            contentController.restoreInspection(retainedImageInspection ?? windowedInspection ?? contentController.inspectionSnapshot)
            retainedImageInspection = nil
        }
        activeRenderer = .image
        window.imageRendererIsActive = true
        window.trackerRendererIsActive = false
        window.contentViewController = contentController
        switch fullscreenState.phase {
        case .windowed:
            needsFullscreenRendererFinalization = false
            contentController.fullscreenPresentationDidCancel()
        case .entering, .fullscreen:
            needsFullscreenRendererFinalization = true
            contentController.fullscreenPresentationWillBegin()
        case .exiting:
            needsFullscreenRendererFinalization = true
            break
        }
        if isNewPreviewSession { sizeAndCenterWindowForNewSession() }
        imageRenderer.activate(url: url, requestID: requestID, preservingInspection: preservingInspection)
        logger.debug("renderer_selected id=\(requestID.uuidString, privacy: .public) renderer=image")
        if isNewPreviewSession {
            startPresentationBudget(for: requestID)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func activateQuickLookRenderer(url: URL, requestID: UUID,
                                           isNewPreviewSession: Bool, preservingInspection: Bool) {
        if activeRenderer == .image {
            retainedImageInspection = contentController.inspectionSnapshot
        }
        contentController.dismissPeek()
        needsFullscreenRendererFinalization = false
        imageRenderer.deactivate(preservingInspection: preservingInspection)
        activeRenderer = .quickLook
        window.imageRendererIsActive = false
        window.trackerRendererIsActive = false
        window.contentViewController = quickLookRenderer
        let available = quickLookRenderer.activate(url: url, requestID: requestID,
                                                   requestStartedAt: requestStartedAt)
        guard state.showQuickLook(for: requestID) else { return }
        logger.debug("renderer_selected id=\(requestID.uuidString, privacy: .public) renderer=quicklook")
        if !available {
            logger.info("quicklook_unavailable id=\(requestID.uuidString, privacy: .public)")
        }
        if isNewPreviewSession {
            presentQuickLookInitialWindow(requestID: requestID)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func activateTrackerRenderer(url: URL, requestID: UUID,
                                         isNewPreviewSession: Bool, preservingInspection: Bool) {
        if activeRenderer == .image {
            retainedImageInspection = contentController.inspectionSnapshot
        }
        contentController.dismissPeek()
        needsFullscreenRendererFinalization = false
        quickLookRenderer.deactivate()
        imageRenderer.deactivate(preservingInspection: preservingInspection)
        let trackerRenderer = trackerRendererForActivation()
        activeRenderer = .tracker
        window.imageRendererIsActive = false
        window.trackerRendererIsActive = true
        window.contentViewController = trackerRenderer
        guard state.showTracker(for: requestID) else { return }
        logger.debug("renderer_selected id=\(requestID.uuidString, privacy: .public) renderer=tracker")
        trackerRenderer.activate(dataURL: url, resourceName: url.lastPathComponent, requestID: requestID)
        if isNewPreviewSession {
            sizeAndCenterWindowForNewSession()
            initialSizing.complete(requestID: requestID)
        }
        window.makeKeyAndOrderFront(nil)
    }

    private func presentQuickLookInitialWindow(requestID: UUID) {
        guard state.activeRequestID == requestID,
              initialSizing.canApply(requestID: requestID) else { return }
        sizeAndCenterWindowForQuickLookSession()
        guard initialSizing.complete(requestID: requestID) else { return }
        window.makeKeyAndOrderFront(nil)
        logger.info("preview_window_presented id=\(requestID.uuidString, privacy: .public) renderer=quicklook elapsed_ms=\(self.elapsedMillisecondsSinceRequestStart(), privacy: .public)")
    }

    func detachFromBrowser() {
        guard attachment.isAttached else { return }
        attachment.detach()
        logger.info("preview_session_detached")
        if !initialSizing.isPresentationPending { initialSizing.invalidate() }
    }

    func dismiss() {
        guard state.presentation != .closed else { return }
        state.dismiss()
        presentationBudgetTask?.cancel()
        presentationBudgetTask = nil
        initialSizing.invalidate()
        currentURL = nil
        quickLookRenderer.dispose()
        imageRenderer.close()
        if let trackerRenderer {
            Task { [weak self] in
                guard let self else { return }
                await trackerRenderer.dispose()
                self.window.close()
            }
        } else { window.close() }
    }

    func windowWillClose(_ notification: Notification) {
        state.dismiss()
        presentationBudgetTask?.cancel()
        presentationBudgetTask = nil
        initialSizing.invalidate()
        currentURL = nil
        quickLookRenderer.dispose()
        imageRenderer.close()
        if let trackerRenderer { Task { await trackerRenderer.dispose() } }
        owner?.previewDidDismiss(self)
    }

    private func navigateImage(_ direction: PreviewImageNavigationDirection) {
        guard isAttachedToBrowser, let currentURL,
              let nextURL = owner?.adjacentPreviewResource(to: currentURL, direction: direction) else { return }
        owner?.previewDidNavigate(to: nextURL)
        attachment.establishBrowserContext()
        present(url: nextURL, preservingInspection: true)
    }

    private func handleCommonKeyDown(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let characters = event.characters ?? ""
        let unmodifiedCharacters = event.charactersIgnoringModifiers ?? ""

        if activeRenderer == .image,
           PreviewPeekKeyCommand.isUnmodifiedP(characters: characters,
                                                unmodifiedCharacters: unmodifiedCharacters,
                                                modifiers: modifiers) {
            _ = contentController.pressPeek(isRepeat: event.isARepeat)
            return true
        }
        if modifiers == [.control, .command], event.keyCode == 3 {
            toggleFullscreen()
            return true
        }
        if modifiers == [.command], event.keyCode == 13 {
            dismissFromAnyPresentation()
            return true
        }

        if activeRenderer == .tracker,
           let trackerCommand = TrackerKeyboardCommand.command(keyCode: event.keyCode,
                                                               unmodifiedCharacters: unmodifiedCharacters,
                                                               modifiers: modifiers,
                                                               isRepeat: event.isARepeat) {
            switch trackerCommand {
            case .togglePlayback:
                trackerRenderer?.togglePlayback()
            case .stopPlayback:
                trackerRenderer?.stopPlayback()
            case .seekBackward:
                trackerRenderer?.seek(by: -5_000)
            case .seekForward:
                trackerRenderer?.seek(by: 5_000)
            }
            return true
        }
        if modifiers.isEmpty, event.keyCode == 49 {
            dismissFromAnyPresentation()
            return true
        }
        if modifiers.isEmpty, event.keyCode == 53 {
            if window.styleMask.contains(.fullScreen) { toggleFullscreen() }
            else { dismiss() }
            return true
        }

        if activeRenderer == .image,
           contentController.handle(keyCode: event.keyCode, modifiers: modifiers,
                                    characters: characters,
                                    unmodifiedCharacters: unmodifiedCharacters) {
            return true
        }
        guard let arrowOperation = PreviewArrowCommand.operation(keyCode: event.keyCode, modifiers: modifiers) else {
            return false
        }
        switch arrowOperation {
        case .previousImage: navigateImage(.previous)
        case .nextImage: navigateImage(.next)
        case .pan:
            guard activeRenderer == .image else { return false }
            _ = contentController.handle(keyCode: event.keyCode, modifiers: modifiers,
                                         characters: characters,
                                         unmodifiedCharacters: unmodifiedCharacters)
        }
        return true
    }

    private func handleCommonKeyUp(_ event: NSEvent) -> Bool {
        guard activeRenderer == .image,
              PreviewPeekKeyCommand.isP(characters: event.characters ?? "",
                                        unmodifiedCharacters: event.charactersIgnoringModifiers ?? "") else { return false }
        return contentController.releasePeek()
    }

    private func startPresentationBudget(for requestID: UUID) {
        presentationBudgetTask?.cancel()
        guard let deadline = initialSizing.presentationDeadline else { return }
        presentationBudgetTask = Task { [weak self] in
            do {
                try await ContinuousClock().sleep(until: deadline)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.presentInitialWindow(requestID: requestID, geometry: nil)
        }
    }

    private func presentInitialWindow(requestID: UUID, geometry: PreviewImageGeometry?) {
        guard state.activeRequestID == requestID,
              initialSizing.canApply(requestID: requestID) else { return }
        if let geometry, initialSizing.canApplyAdaptiveFrame(requestID: requestID),
           !window.styleMask.contains(.fullScreen), let visibleFrame = targetVisibleFrame() {
            let screen = targetScreen()
            let frame = PreviewAdaptiveSizing.frame(imagePixelSize: geometry.pixelSize,
                                                    backingScale: screen?.backingScaleFactor ?? 1,
                                                    visibleFrame: visibleFrame)
            isApplyingInitialFrame = true
            window.setFrame(frame, display: false, animate: false)
            isApplyingInitialFrame = false
        }
        guard initialSizing.complete(requestID: requestID) else { return }
        presentationBudgetTask?.cancel()
        presentationBudgetTask = nil
        window.makeKeyAndOrderFront(nil)
        logger.info("preview_window_presented id=\(requestID.uuidString, privacy: .public) renderer=image metadata_available=\(geometry != nil) elapsed_ms=\(self.elapsedMillisecondsSinceRequestStart(), privacy: .public)")
    }

    private func elapsedMillisecondsSinceRequestStart() -> Int {
        guard let requestStartedAt else { return 0 }
        let duration = requestStartedAt.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard let browserWindow = owner?.viewIfLoaded?.window else { return NSScreen.main }
        let geometries = screens.map { PreviewWindowPlacement.ScreenGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let chosenVisible = PreviewWindowPlacement.visibleFrame(for: browserWindow.frame, screens: geometries,
                                                                preferredScreenFrame: browserWindow.screen?.frame)
        return screens.first { $0.visibleFrame == chosenVisible } ?? browserWindow.screen ?? NSScreen.main
    }

    private func targetVisibleFrame() -> NSRect? { targetScreen()?.visibleFrame }

    private func toggleFullscreen() {
        guard state.presentation != .closed else { return }
        logWindowState("fullscreen-toggle-requested")
        window.toggleFullScreen(nil)
    }

    private func logWindowState(_ event: String) {
        let phase = String(describing: fullscreenState.phase)
        let previewIsKey = window.isKeyWindow
        let previewIsMain = window.isMainWindow
        let appKeyIsPreview = NSApp.keyWindow === window
        let appMainIsPreview = NSApp.mainWindow === window
        let isVisible = window.isVisible
        let level = window.level.rawValue
        let canBecomeMain = window.canBecomeMain
        let canBecomeKey = window.canBecomeKey
        let appIsActive = NSApp.isActive
        let browserWindow = owner?.viewIfLoaded?.window
        let browserIsVisible = browserWindow?.isVisible ?? false
        let browserIsKey = browserWindow?.isKeyWindow ?? false
        let browserIsMain = browserWindow?.isMainWindow ?? false
        let browserLevel = browserWindow?.level.rawValue ?? -1
        let windowOcclusion = window.occlusionState.rawValue
        let browserOcclusion = browserWindow?.occlusionState.rawValue ?? 0
        logger.info("Preview window event=\(event, privacy: .public) phase=\(phase, privacy: .public) appActive=\(appIsActive) previewKey=\(previewIsKey) previewMain=\(previewIsMain) appKeyIsPreview=\(appKeyIsPreview) appMainIsPreview=\(appMainIsPreview) visible=\(isVisible) occlusion=\(windowOcclusion) level=\(level) canBecomeKey=\(canBecomeKey) canBecomeMain=\(canBecomeMain) browserKey=\(browserIsKey) browserMain=\(browserIsMain) browserVisible=\(browserIsVisible) browserOcclusion=\(browserOcclusion) browserLevel=\(browserLevel)")
    }

    @objc private func observeWindowActivation(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let isPreview = window === self.window
        let isBrowser = window === owner?.viewIfLoaded?.window
        guard isPreview || isBrowser else { return }
        let role = isPreview ? "preview" : "browser"
        let transition: String
        switch notification.name {
        case NSWindow.didBecomeKeyNotification: transition = "became-key"
        case NSWindow.didResignKeyNotification: transition = "resigned-key"
        case NSWindow.didBecomeMainNotification: transition = "became-main"
        case NSWindow.didResignMainNotification: transition = "resigned-main"
        default: return
        }
        if isPreview && notification.name == NSWindow.didResignKeyNotification {
            contentController.dismissPeek()
        }
        logWindowState("\(role)-\(transition)")
    }

    @objc private func applicationDidResignActive(_ notification: Notification) {
        contentController.dismissPeek()
    }

    func windowWillMove(_ notification: Notification) {
        if !isApplyingInitialFrame { initialSizing.userDidChangeWindow() }
    }

    func windowWillStartLiveResize(_ notification: Notification) {
        guard activeRenderer == .image, !window.styleMask.contains(.fullScreen) else { return }
        liveResizeStartSize = window.frame.size
        liveResizeStartAnchor = contentController.currentSourceAnchorAtViewportCenter
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        liveResizeStartSize = nil
        liveResizeStartAnchor = nil
    }

    func windowDidResize(_ notification: Notification) {
        if !isApplyingInitialFrame && !window.styleMask.contains(.fullScreen) {
            initialSizing.userDidChangeWindow()
        }
        guard activeRenderer == .image,
              PreviewResizePolicy.isActualUserResize(liveResizeStarted: liveResizeStartSize != nil,
                                                     isFullscreen: window.styleMask.contains(.fullScreen),
                                                     startSize: liveResizeStartSize,
                                                     currentSize: window.frame.size) else { return }
        contentController.userInitiatedWindowResize(preservingSourceAnchor: liveResizeStartAnchor)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        logWindowState("will-enter-fullscreen-before-policy")
        liveResizeStartSize = nil
        liveResizeStartAnchor = nil
        fullscreenState.willEnter()
        initialSizing.invalidate()
        windowedInspection = contentController.inspectionSnapshot
        if activeRenderer == .image {
            retainedImageInspection = nil
            needsFullscreenRendererFinalization = false
            contentController.fullscreenPresentationWillBegin()
            contentController.activateFullscreenFit()
        }
        logWindowState("will-enter-fullscreen")
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullscreenState.didEnter()
        logWindowState("did-enter-fullscreen")
        isFullscreenFinalizationScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isFullscreenFinalizationScheduled = false
            guard self.fullscreenState.phase == .fullscreen,
                  self.activeRenderer == .image else { return }
            self.finalizeFullscreenRendererPresentation()
        }
        if fullscreenState.dismissalPending { window.toggleFullScreen(nil) }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        logWindowState("will-exit-fullscreen-before-policy")
        liveResizeStartSize = nil
        liveResizeStartAnchor = nil
        fullscreenState.willExit()
        if activeRenderer == .image { contentController.fullscreenPresentationDidCancel() }
        fullscreenInspection = contentController.inspectionSnapshot
        if let snapshot = windowedInspection { contentController.restoreInspection(snapshot) }
        if activeRenderer == .quickLook { retainedImageInspection = windowedInspection }
        logWindowState("will-exit-fullscreen")
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if activeRenderer == .image { contentController.dismissPeek() }
        windowedInspection = nil
        fullscreenInspection = nil
        let shouldDismiss = fullscreenState.didExit()
        logWindowState("did-exit-fullscreen")
        if activeRenderer == .image { finalizeFullscreenRendererPresentation() }
        if shouldDismiss { dismiss() }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        if activeRenderer == .image { contentController.fullscreenPresentationDidCancel() }
        let shouldDismiss = fullscreenState.didExit()
        logWindowState("failed-to-enter-fullscreen")
        if let snapshot = windowedInspection { contentController.restoreInspection(snapshot) }
        if activeRenderer == .quickLook { retainedImageInspection = windowedInspection }
        windowedInspection = nil
        fullscreenInspection = nil
        if shouldDismiss { dismiss() }
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        if let snapshot = fullscreenInspection { contentController.restoreInspection(snapshot) }
        if activeRenderer == .quickLook { retainedImageInspection = fullscreenInspection }
        fullscreenInspection = nil
        let shouldDismiss = fullscreenState.exitFailed()
        logWindowState("failed-to-exit-fullscreen")
        if shouldDismiss { dismiss() }
    }

    private func dismissFromAnyPresentation() {
        if window.styleMask.contains(.fullScreen) || fullscreenState.phase != .windowed {
            guard fullscreenState.requestDismissal() else { return }
            if fullscreenState.phase == .fullscreen { window.toggleFullScreen(nil) }
        } else { dismiss() }
    }

    private func finalizeFullscreenRendererPresentation() {
        guard activeRenderer == .image else { return }
        contentController.fullscreenPresentationDidChange()
        needsFullscreenRendererFinalization = false
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        if activeRenderer == .image { contentController.backingScaleDidChange() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if activeRenderer == .image { contentController.previewWindowDidBecomeKey() }
    }

    private func sizeAndCenterWindowForNewSession() {
        let visibleFrame = targetVisibleFrame()
        guard let visibleFrame else { window.center(); return }
        let frame = PreviewWindowPlacement.initialOuterFrame(within: visibleFrame)
        window.minSize = NSSize(width: min(PreviewAdaptiveSizing.minimumOuterSize.width, frame.width),
                               height: min(PreviewAdaptiveSizing.minimumOuterSize.height, frame.height))
        isApplyingInitialFrame = true
        window.setFrame(frame, display: false)
        isApplyingInitialFrame = false
    }

    private func sizeAndCenterWindowForQuickLookSession() {
        guard let visibleFrame = targetVisibleFrame() else { window.center(); return }
        let frame = PreviewWindowPlacement.initialOuterFrame(within: visibleFrame)
        window.minSize = NSSize(width: min(PreviewAdaptiveSizing.minimumOuterSize.width, frame.width),
                               height: min(PreviewAdaptiveSizing.minimumOuterSize.height, frame.height))
        isApplyingInitialFrame = true
        window.setFrame(frame, display: false)
        isApplyingInitialFrame = false
    }
}
