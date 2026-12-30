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
        guard supportsImageExtension(url) else { return false }
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    static func supportsImageExtension(_ url: URL) -> Bool {
        ["jpg", "jpeg", "png"].contains(url.pathExtension.lowercased())
    }
}

enum PreviewImageNavigationDirection: Equatable { case previous, next }

enum PreviewImageNavigation {
    static func adjacentImage(in items: [FileItem], currentURL: URL,
                              direction: PreviewImageNavigationDirection) -> URL? {
        let images = items.filter { !$0.isBrowsableDirectory && ImagePreviewEligibility.supportsImageExtension($0.url) }.map(\.url)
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
    static let maximumDecodedBytes: UInt64 = 512 * 1024 * 1024

    static func geometry(_ url: URL) throws -> PreviewImageGeometry {
        try Task.checkCancellation()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw PreviewLoadingError.missing }
        guard !isDirectory.boolValue, FileManager.default.isReadableFile(atPath: url.path) else { throw PreviewLoadingError.unreadable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source), let imageType = UTType(type as String),
              imageType.conforms(to: .jpeg) || imageType.conforms(to: .png),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0 else { throw PreviewLoadingError.unsupported }
        try Task.checkCancellation()
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let swapsAxes = (5...8).contains(orientation)
        let dimensions = NSSize(width: width.doubleValue, height: height.doubleValue)
        return PreviewImageGeometry(pixelSize: swapsAxes ? NSSize(width: dimensions.height, height: dimensions.width) : dimensions)
    }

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
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.uint64Value > 0, height.uint64Value > 0 else {
            throw PreviewLoadingError.decodingFailed
        }
        guard isSafeDimensions(width: width.uint64Value, height: height.uint64Value),
              width.uint64Value <= UInt64(Int.max), height.uint64Value <= UInt64(Int.max) else {
            throw PreviewLoadingError.decodingFailed
        }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width.intValue, height.intValue),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw PreviewLoadingError.decodingFailed
        }
        try Task.checkCancellation()
        return DecodedPreviewImage(cgImage: image)
    }

    static func isSafeDimensions(width: UInt64, height: UInt64) -> Bool {
        guard width > 0, height > 0 else { return false }
        let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (estimatedBytes, byteOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
        return !pixelOverflow && !byteOverflow && estimatedBytes <= maximumDecodedBytes
    }
}

struct PreviewImageGeometry: Equatable, Sendable {
    let pixelSize: NSSize
}

struct PreviewInitialSizingState: Equatable {
    private(set) var requestID: UUID?
    private(set) var completed = false
    private(set) var userChangedWindow = false

    mutating func begin(requestID: UUID) {
        self.requestID = requestID
        completed = false
        userChangedWindow = false
    }

    mutating func invalidate() { requestID = nil }
    mutating func userDidChangeWindow() { userChangedWindow = true; requestID = nil }
    mutating func complete(requestID: UUID) {
        guard canApply(requestID: requestID) else { return }
        completed = true
        self.requestID = nil
    }
    func canApply(requestID: UUID) -> Bool {
        self.requestID == requestID && !completed && !userChangedWindow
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
        return PreviewPanelPlacement.centeredFrame(ofSize: requested, within: visibleFrame)
    }
}

struct DecodedPreviewImage: @unchecked Sendable {
    let cgImage: CGImage
    var pixelSize: NSSize { NSSize(width: cgImage.width, height: cgImage.height) }
    var aspectRatio: CGFloat { CGFloat(cgImage.width) / CGFloat(cgImage.height) }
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

    mutating func imageDidLoad(image: NSSize, viewport: NSSize, backingScale: CGFloat,
                               preservingManualMagnification: Bool) {
        if preservingManualMagnification && mode == .manual { return }
        if preservingManualMagnification && mode == .fit {
            fit(image: image, viewport: viewport, backingScale: backingScale)
            return
        }
        naturalFit(image: image, viewport: viewport, backingScale: backingScale)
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
        return NSSize(width: max(imageSize.width, viewport.width / scale),
                      height: max(imageSize.height, viewport.height / scale))
    }

    static func validScale(_ scale: CGFloat) -> CGFloat { scale.isFinite && scale > 0 ? scale : 1 }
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
    private let scrollView = PreviewScrollView()
    private let documentView = PreviewDocumentView()
    private let imageView = PreviewImageView()
    private let spinner = NSProgressIndicator()
    private let messageLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "")
    private let zoomOutButton = NSButton()
    private let zoomInButton = NSButton()
    private let fitButton = NSButton()
    private let oneToOneButton = NSButton()
    private let naturalFitButton = NSButton()
    private var image: DecodedPreviewImage?
    private var inspection = ImageInspectionState()
    private var isApplyingMagnification = false
    var onDismiss: (() -> Void)?
    var viewportSize: NSSize { scrollView.contentView.frame.size }
    var currentMagnification: CGFloat { inspection.magnification }
    var isFitMode: Bool { inspection.mode != .manual }
    var inspectionSnapshot: WindowedInspectionSnapshot { WindowedInspectionSnapshot(mode: inspection.mode, magnification: inspection.magnification) }

    func activateNaturalFit() {
        guard let image else { return }
        inspection.naturalFit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(anchor: nil)
    }

    func restoreInspection(_ snapshot: WindowedInspectionSnapshot) {
        guard let image else { return }
        switch snapshot.mode {
        case .naturalFit: inspection.naturalFit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        case .fit: inspection.fit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        case .manual: inspection.setManual(snapshot.magnification)
        }
        applyMagnification(anchor: nil)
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
        scrollView.magnificationChanged = { [weak self] value, anchor in self?.nativeMagnificationChanged(value, anchor: anchor) }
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

    fileprivate static let canvasColor = NSColor(srgbRed: 16.0 / 255.0, green: 16.0 / 255.0, blue: 16.0 / 255.0, alpha: 1)

    func showLoading(preservingInspection: Bool = false) {
        image = nil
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

    func show(image: DecodedPreviewImage, preservingInspection: Bool = false) {
        self.image = image
        spinner.stopAnimation(nil)
        messageLabel.isHidden = true
        imageView.image = NSImage(cgImage: image.cgImage, size: NSSize(width: image.cgImage.width, height: image.cgImage.height))
        if !preservingInspection { inspection = ImageInspectionState() }
        inspection.imageDidLoad(image: image.pixelSize, viewport: scrollView.contentView.frame.size,
                                backingScale: windowScale,
                                preservingManualMagnification: preservingInspection)
        lastViewportSize = scrollView.contentView.frame.size
        lastBackingScale = windowScale
        updateDocumentSize()
        applyMagnification(anchor: nil)
        setControlsEnabled(true)
        updateControls()
    }

    func show(error: Error) {
        self.image = nil
        imageView.image = nil
        setControlsEnabled(false)
        spinner.stopAnimation(nil)
        messageLabel.stringValue = error.localizedDescription
        messageLabel.isHidden = false
    }

    func clear() {
        spinner.stopAnimation(nil)
        image = nil
        imageView.image = nil
        imageView.frame = .zero
        inspection = ImageInspectionState()
        scrollView.magnification = 1
        setControlsEnabled(false)
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
    }

    private var windowScale: CGFloat { ImageInspectionState.validScale(view.window?.backingScaleFactor ?? 1) }

    func backingScaleDidChange() { viewportChanged() }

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
        guard let image else { return }
        let scale = ImageInspectionState.validScale(windowScale)
        let imageSize = NSSize(width: image.pixelSize.width / scale, height: image.pixelSize.height / scale)
        let documentSize = inspection.documentSize(image: image.pixelSize,
                                                   viewport: scrollView.contentView.frame.size,
                                                   backingScale: windowScale)
        documentView.frame = NSRect(origin: .zero, size: documentSize)
        imageView.frame = NSRect(x: (documentSize.width - imageSize.width) / 2,
                                 y: (documentSize.height - imageSize.height) / 2,
                                 width: imageSize.width, height: imageSize.height)
    }

    private func applyMagnification(anchor: NSPoint?) {
        guard image != nil else { return }
        guard !isApplyingMagnification else { return }
        isApplyingMagnification = true
        defer { isApplyingMagnification = false }
        let pointInDocument = documentView.convert(anchor ?? viewportCenter, from: scrollView.contentView)
        let sourceAnchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: pointInDocument, imageFrame: imageView.frame)
        scrollView.minMagnification = inspection.effectiveMinimum
        updateDocumentSize()
        guard scrollView.window?.isVisible == true else {
            updateControls()
            return
        }
        let stableAnchor = PreviewViewportGeometry.documentPoint(for: sourceAnchor, imageFrame: imageView.frame)
        scrollView.setMagnification(inspection.magnification, centeredAt: stableAnchor)
        updateControls()
    }

    private func updateControls() {
        let percent = Int((inspection.magnification * 100).rounded())
        switch inspection.mode {
        case .naturalFit: zoomLabel.stringValue = "Natural · \(percent)%"
        case .fit: zoomLabel.stringValue = "Fit · \(percent)%"
        case .manual: zoomLabel.stringValue = "\(percent)%"
        }
        zoomOutButton.isEnabled = image != nil && inspection.magnification > inspection.effectiveMinimum
        zoomInButton.isEnabled = image != nil && inspection.magnification < ImageInspectionState.maximumMagnification
        fitButton.isEnabled = image != nil
        naturalFitButton.isEnabled = image != nil
        oneToOneButton.isEnabled = image != nil
    }

    @objc private func zoomIn() { zoom(by: ImageInspectionState.zoomStep, anchor: viewportCenter) }
    @objc private func zoomOut() { zoom(by: 1 / ImageInspectionState.zoomStep, anchor: viewportCenter) }
    @objc private func fitToWindow() {
        guard let image else { return }
        inspection.fit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(anchor: nil)
    }
    @objc private func naturalFit() {
        guard let image else { return }
        inspection.naturalFit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale)
        applyMagnification(anchor: nil)
    }
    @objc private func oneToOne() { inspection.setManual(1); applyMagnification(anchor: viewportCenter) }

    private var viewportCenter: NSPoint {
        NSPoint(x: scrollView.contentView.bounds.midX, y: scrollView.contentView.bounds.midY)
    }

    private func zoom(by factor: CGFloat, anchor: NSPoint?) {
        guard image != nil else { return }
        inspection.zoom(by: factor)
        applyMagnification(anchor: anchor)
    }

    private func nativeMagnificationChanged(_ value: CGFloat, anchor: NSPoint) {
        guard image != nil else { return }
        inspection.setManual(value)
        updateDocumentSize()
        updateControls()
    }

    @objc private func viewportChanged() {
        guard !isApplyingMagnification, !scrollView.isHandlingNativeMagnification else { return }
        guard let image else { return }
        let viewport = scrollView.contentView.frame.size
        let oldScale = lastBackingScale
        let viewportDidResize = lastViewportSize != viewport
        lastViewportSize = viewport
        lastBackingScale = windowScale
        if oldScale != windowScale || viewportDidResize {
            inspection.viewportChanged(image: image.pixelSize, viewport: viewport, backingScale: windowScale)
            applyMagnification(anchor: nil)
        } else {
            updateDocumentSize()
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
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

    fileprivate func toggleDoubleClick(at point: NSPoint) {
        guard let image else { return }
        if inspection.mode != .manual { inspection.setManual(1); applyMagnification(anchor: point) }
        else { inspection.naturalFit(image: image.pixelSize, viewport: scrollView.contentView.frame.size, backingScale: windowScale); applyMagnification(anchor: nil) }
    }

    @discardableResult
    func pan(dx: CGFloat, dy: CGFloat) -> Bool {
        guard image != nil else { return false }
        let clip = scrollView.contentView
        let documentSize = documentView.frame.size
        if (dx == 0 || documentSize.width <= clip.bounds.width) &&
            (dy == 0 || documentSize.height <= clip.bounds.height) { return false }
        let delta = PreviewViewportGeometry.documentPanDelta(
            pointerDelta: NSPoint(x: dx * clip.frame.width, y: dy * clip.frame.height),
            magnification: inspection.magnification,
            flipped: clip.isFlipped
        )
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x + delta.x, y: clip.bounds.origin.y + delta.y))
        scrollView.reflectScrolledClipView(clip)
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
        if !command && !control && option && !modifiers.contains(.shift) {
            if keyCode == 123 { return pan(dx: -0.1, dy: 0) }
            if keyCode == 124 { return pan(dx: 0.1, dy: 0) }
        }
        if !command && !option && !control && !modifiers.contains(.shift) {
            if keyCode == 126 { return pan(dx: 0, dy: -0.1) }
            if keyCode == 125 { return pan(dx: 0, dy: 0.1) }
        }
        return false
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
        let anchor = contentView.convert(event.locationInWindow, from: nil)
        isHandlingNativeMagnification = true
        defer { isHandlingNativeMagnification = false }
        super.magnify(with: event)
        magnificationChanged?(magnification, anchor)
    }
}

@MainActor
private final class PreviewImageView: NSImageView {
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    weak var inspectionController: ImagePreviewContentController?

    override func mouseDown(with event: NSEvent) {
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
            let delta = PreviewViewportGeometry.documentPanDelta(
                pointerDelta: NSPoint(x: current.x - start.x, y: current.y - start.y),
                magnification: (inspectionController?.currentMagnification ?? 1),
                flipped: clip.isFlipped
            )
            clip.scroll(to: NSPoint(x: origin.x + delta.x, y: origin.y + delta.y))
            enclosingScrollView?.reflectScrolledClipView(clip)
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
final class ImagePreviewPanel: NSPanel {
    static let previewCollectionBehavior: NSWindow.CollectionBehavior = [.fullScreenPrimary]

    var dismissAction: (() -> Void)?
    var navigateAction: ((PreviewImageNavigationDirection) -> Void)?
    var toggleFullscreenAction: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    @objc func previousImage(_ sender: Any?) { navigateAction?(.previous) }
    @objc func nextImage(_ sender: Any?) { navigateAction?(.next) }
    @objc func dismissPreview(_ sender: Any?) { dismissAction?() }
    @objc func togglePreviewFullscreen(_ sender: Any?) { toggleFullscreenAction?() }
    @objc func previewFit(_ sender: Any?) { (contentViewController as? ImagePreviewContentController)?.performCommand(.fit) }
    @objc func previewNaturalFit(_ sender: Any?) { (contentViewController as? ImagePreviewContentController)?.performCommand(.naturalFit) }
    @objc func previewOneToOne(_ sender: Any?) { (contentViewController as? ImagePreviewContentController)?.performCommand(.oneToOne) }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == [.control, .command], event.keyCode == 3 {
            toggleFullscreenAction?()
            return
        }
        if modifiers == [.command], event.keyCode == 13 {
            dismissAction?()
            return
        }
        if let contentController = contentViewController as? ImagePreviewContentController,
           contentController.handle(keyCode: event.keyCode, modifiers: modifiers,
                                    characters: event.characters ?? "",
                                    unmodifiedCharacters: event.charactersIgnoringModifiers ?? "") {
            return
        }
        if event.keyCode == 49 {
            dismissAction?()
            return
        }
        if event.keyCode == 53 {
            if styleMask.contains(.fullScreen) { toggleFullscreenAction?() }
            else { dismissAction?() }
            return
        }
        if modifiers.intersection([.command, .option, .control, .shift]).isEmpty {
            if event.keyCode == 123 { navigateAction?(.previous); return }
            if event.keyCode == 124 { navigateAction?(.next); return }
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
    private var currentURL: URL?
    private var loadingTask: Task<Void, Never>?
    private var initialSizing = PreviewInitialSizingState()
    private var isApplyingInitialFrame = false
    private var windowedInspection: WindowedInspectionSnapshot?
    private var pendingNavigationInspection: (requestID: UUID, snapshot: WindowedInspectionSnapshot)?
    private var dismissAfterFullscreenExit = false
    private var fullscreenState = PreviewFullscreenState()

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
        panel.collectionBehavior = ImagePreviewPanel.previewCollectionBehavior
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 320, height: 240)
        panel.delegate = self
        panel.dismissAction = { [weak self] in self?.dismissFromAnyPresentation() }
        panel.navigateAction = { [weak self] direction in self?.navigateImage(direction) }
        panel.toggleFullscreenAction = { [weak self] in self?.toggleFullscreen() }
        panel.contentViewController = contentController
    }

    func present(url: URL, preservingInspection: Bool = false) {
        let isNewPreviewSession = state.presentation == .closed
        let effectivePreservation = preservingInspection ||
            (!isNewPreviewSession && contentController.inspectionSnapshot.mode == .manual)
        let carriedInspection = effectivePreservation && contentController.inspectionSnapshot.mode == .manual
            ? contentController.inspectionSnapshot : nil
        loadingTask?.cancel()
        let requestID = state.begin()
        pendingNavigationInspection = carriedInspection.map { (requestID, $0) }
        currentURL = url
        if isNewPreviewSession {
            initialSizing.begin(requestID: requestID)
        } else if preservingInspection {
            initialSizing.invalidate()
        }
        panel.title = url.lastPathComponent
        contentController.showLoading(preservingInspection: effectivePreservation)
        if isNewPreviewSession { sizeAndCenterPanelForNewSession() }
        panel.makeKeyAndOrderFront(nil)

        loadingTask = Task { [weak self] in
            let metadataWork = Task.detached(priority: .userInitiated) { try ImageLoader.geometry(url) }
            let work = Task.detached(priority: .userInitiated) {
                try ImageLoader.load(url)
            }
            let metadata = await withTaskCancellationHandler {
                await metadataWork.result
            } onCancel: {
                metadataWork.cancel()
                work.cancel()
            }
            guard let self, self.state.activeRequestID == requestID else { return }
            if case .success(let geometry) = metadata {
                self.applyAdaptiveSizing(geometry, requestID: requestID)
            }
            let result = await withTaskCancellationHandler {
                await work.result
            } onCancel: {
                work.cancel()
            }
            guard self.state.activeRequestID == requestID else { return }
            switch result {
            case .success(let image):
                if self.state.showImage(for: requestID) {
                    if self.currentURL == url { self.owner?.previewDidNavigate(to: url) }
                    self.contentController.show(image: image, preservingInspection: effectivePreservation)
                    if let pending = self.pendingNavigationInspection, pending.requestID == requestID {
                        self.contentController.restoreInspection(pending.snapshot)
                        self.pendingNavigationInspection = nil
                    }
                }
            case .failure(let error):
                guard !(error is CancellationError), self.state.showError(for: requestID) else { return }
                if self.pendingNavigationInspection?.requestID == requestID { self.pendingNavigationInspection = nil }
                self.contentController.show(error: error)
            }
            self.loadingTask = nil
        }
    }

    func dismiss() {
        guard state.presentation != .closed else { return }
        state.dismiss()
        initialSizing.invalidate()
        loadingTask?.cancel()
        loadingTask = nil
        currentURL = nil
        pendingNavigationInspection = nil
        contentController.clear()
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        state.dismiss()
        initialSizing.invalidate()
        loadingTask?.cancel()
        loadingTask = nil
        currentURL = nil
        pendingNavigationInspection = nil
        contentController.clear()
        owner?.previewDidDismiss(self)
    }

    private func navigateImage(_ direction: PreviewImageNavigationDirection) {
        guard let currentURL, let nextURL = owner?.adjacentPreviewImage(to: currentURL, direction: direction) else { return }
        owner?.previewDidNavigate(to: nextURL)
        present(url: nextURL, preservingInspection: true)
    }

    private func applyAdaptiveSizing(_ geometry: PreviewImageGeometry, requestID: UUID) {
        guard initialSizing.canApply(requestID: requestID), state.activeRequestID == requestID,
              !panel.styleMask.contains(.fullScreen), let visibleFrame = targetVisibleFrame() else { return }
        initialSizing.complete(requestID: requestID)
        let screen = targetScreen()
        let frame = PreviewAdaptiveSizing.frame(imagePixelSize: geometry.pixelSize,
                                                backingScale: screen?.backingScaleFactor ?? 1,
                                                visibleFrame: visibleFrame)
        isApplyingInitialFrame = true
        panel.setFrame(frame, display: true, animate: false)
        isApplyingInitialFrame = false
    }

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        guard let browserWindow = owner?.view.window else { return NSScreen.main }
        let geometries = screens.map { PreviewPanelPlacement.ScreenGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let chosenVisible = PreviewPanelPlacement.visibleFrame(for: browserWindow.frame, screens: geometries,
                                                                preferredScreenFrame: browserWindow.screen?.frame)
        return screens.first { $0.visibleFrame == chosenVisible } ?? browserWindow.screen ?? NSScreen.main
    }

    private func targetVisibleFrame() -> NSRect? { targetScreen()?.visibleFrame }

    private func toggleFullscreen() {
        guard state.presentation != .closed else { return }
        panel.toggleFullScreen(nil)
    }

    func windowWillMove(_ notification: Notification) {
        if !isApplyingInitialFrame { initialSizing.userDidChangeWindow() }
    }

    func windowDidResize(_ notification: Notification) {
        if !isApplyingInitialFrame && !panel.styleMask.contains(.fullScreen) {
            initialSizing.userDidChangeWindow()
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        fullscreenState.willEnter()
        initialSizing.invalidate()
        windowedInspection = contentController.inspectionSnapshot
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullscreenState.didEnter()
        contentController.activateNaturalFit()
        if fullscreenState.dismissalPending { panel.toggleFullScreen(nil) }
    }

    func windowWillExitFullScreen(_ notification: Notification) { fullscreenState.willExit() }

    func windowDidExitFullScreen(_ notification: Notification) {
        if let snapshot = windowedInspection { contentController.restoreInspection(snapshot) }
        windowedInspection = nil
        if fullscreenState.didExit() { dismiss() }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        windowedInspection = nil
        if fullscreenState.didExit() { dismiss() }
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        if fullscreenState.exitFailed() { dismiss() }
    }

    private func dismissFromAnyPresentation() {
        if panel.styleMask.contains(.fullScreen) || fullscreenState.phase != .windowed {
            guard fullscreenState.requestDismissal() else { return }
            if fullscreenState.phase == .fullscreen { panel.toggleFullScreen(nil) }
        } else { dismiss() }
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        contentController.backingScaleDidChange()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        contentController.previewWindowDidBecomeKey()
    }

    private func sizeAndCenterPanelForNewSession() {
        let visibleFrame = targetVisibleFrame()
        guard let visibleFrame else { panel.center(); return }
        let frame = PreviewPanelPlacement.initialOuterFrame(within: visibleFrame)
        panel.minSize = NSSize(width: min(PreviewAdaptiveSizing.minimumOuterSize.width, frame.width),
                               height: min(PreviewAdaptiveSizing.minimumOuterSize.height, frame.height))
        isApplyingInitialFrame = true
        panel.setFrame(frame, display: false)
        isApplyingInitialFrame = false
    }
}
