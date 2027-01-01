import AppKit
import OSLog
import QuickLookUI

enum PreviewRendererKind: Equatable {
    case image
    case quickLook
    case tracker
}

enum PreviewResourcePolicy {
    static func renderer(for url: URL) -> PreviewRendererKind {
        if ImagePreviewEligibility.supportsImageExtension(url) { return .image }
        if TrackerModuleEligibility.supports(url) { return .tracker }
        return .quickLook
    }

    static func eligibleItems(in items: [FileItem]) -> [FileItem] {
        items.filter { !$0.isBrowsableDirectory && $0.kind != .package }
    }

    static func adjacentResource(in items: [FileItem], currentURL: URL,
                                 direction: PreviewImageNavigationDirection) -> URL? {
        let resources = eligibleItems(in: items).map(\.url)
        guard let index = resources.firstIndex(where: { sameFileLocation($0, currentURL) }) else { return nil }
        let destination = index + (direction == .next ? 1 : -1)
        guard resources.indices.contains(destination) else { return nil }
        return resources[destination]
    }
}

enum TrackerModuleEligibility {
    private static let extensions: Set<String> = ["mod", "xm", "s3m", "it"]

    static func supports(_ url: URL) -> Bool {
        let filename = url.lastPathComponent.lowercased()
        return filename.hasPrefix("mod.") || extensions.contains(url.pathExtension.lowercased())
    }
}

@MainActor
final class QuickLookPreviewRenderer: NSViewController {
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "ImagePreview")
    private let previewView: QLPreviewView?
    private let messageLabel = NSTextField(labelWithString: "")
    private(set) var currentURL: URL?
    private(set) var isDisposed = false

    var isAvailable: Bool { previewView != nil }

    init() {
        previewView = QLPreviewView(frame: .zero, style: .normal)
        super.init(nibName: nil, bundle: nil)
        previewView?.shouldCloseWithWindow = false
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = ImagePreviewContentController.canvasColor.cgColor

        if let previewView {
            previewView.translatesAutoresizingMaskIntoConstraints = false
            previewView.shouldCloseWithWindow = false
            root.addSubview(previewView)
            NSLayoutConstraint.activate([
                previewView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                previewView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                previewView.topAnchor.constraint(equalTo: root.topAnchor),
                previewView.bottomAnchor.constraint(equalTo: root.bottomAnchor)
            ])
        } else {
            messageLabel.translatesAutoresizingMaskIntoConstraints = false
            messageLabel.alignment = .center
            messageLabel.textColor = .secondaryLabelColor
            messageLabel.stringValue = "This resource cannot be previewed."
            root.addSubview(messageLabel)
            NSLayoutConstraint.activate([
                messageLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
                messageLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
                messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 24),
                messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -24)
            ])
        }
        view = root
    }

    @discardableResult
    func activate(url: URL, requestID: UUID? = nil,
                  requestStartedAt: ContinuousClock.Instant? = nil) -> Bool {
        guard !isDisposed else { return false }
        guard let previewView else {
            currentURL = nil
            return false
        }
        deactivate()
        currentURL = url
        previewView.previewItem = url as NSURL
        if let requestID, let requestStartedAt {
            logger.info("quicklook_item_assigned id=\(requestID.uuidString, privacy: .public) renderer=quicklook request_to_assignment_ms=\(self.elapsedMilliseconds(since: requestStartedAt), privacy: .public)")
        } else {
            logger.debug("quicklook_item_assigned renderer=quicklook")
        }
        return true
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }

    func deactivate() {
        guard !isDisposed else { return }
        let hadItem = currentURL != nil
        currentURL = nil
        guard let previewView else { return }
        previewView.previewItem = nil
        previewView.refreshPreviewItem()
        if hadItem { logger.debug("renderer_deactivated renderer=quicklook") }
    }

    func dispose() {
        guard !isDisposed else { return }
        deactivate()
        if let previewView {
            previewView.close()
        }
        isDisposed = true
        logger.debug("renderer_disposed renderer=quicklook")
    }
}
