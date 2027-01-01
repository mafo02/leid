import OSLog

@MainActor
final class ImagePreviewRenderer {
    private static var nextSubmissionSequence: UInt64 = 0

    private static func makeSubmissionSequence() -> UInt64 {
        nextSubmissionSequence += 1
        return nextSubmissionSequence
    }

    private let logger = Logger(subsystem: "com.mafo02.leid", category: "ImagePreview")
    private let coordinator: ImageLoadingCoordinator
    let contentController = ImagePreviewContentController()
    private var activeRequestID: UUID?
    private var activeSubmissionSequence: UInt64?
    private var currentURL: URL?
    private var requestStartedAt: ContinuousClock.Instant?
    private var rawDevelopmentRequestedAt: ContinuousClock.Instant?
    private var isRAWDevelopmentPending = false
    private var isRAWDevelopmentUnavailable = false

    var onMetadata: ((UUID, PreviewImageGeometry) -> Void)?
    var onReady: ((UUID) -> Void)?
    var onFailure: ((UUID, String) -> Void)?

    init(coordinator: ImageLoadingCoordinator = .shared) {
        self.coordinator = coordinator
        contentController.deliberateMagnificationAction = { [weak self] magnification in
            self?.requestRAWDevelopmentIfNeeded(magnification: magnification)
        }
        contentController.explicitRAWDevelopmentAction = { [weak self] in
            self?.requestRAWDevelopment(trigger: .explicitCommand)
        }
        contentController.peekRAWDevelopmentAction = { [weak self] trigger in
            self?.requestRAWDevelopment(trigger: trigger)
        }
    }

    func activate(url: URL, requestID: UUID, preservingInspection: Bool) {
        cancelActiveRequest()
        currentURL = url
        activeRequestID = requestID
        requestStartedAt = .now
        rawDevelopmentRequestedAt = nil
        let sequence = Self.makeSubmissionSequence()
        activeSubmissionSequence = sequence
        isRAWDevelopmentPending = false
        isRAWDevelopmentUnavailable = false
        contentController.showLoading(preservingInspection: preservingInspection)
        logger.debug("renderer_activated id=\(requestID.uuidString, privacy: .public) renderer=image")
        Task { [weak self, coordinator] in
            await coordinator.submit(id: requestID, sequence: sequence, url: url) { [weak self] resultID, event in
                self?.receive(event, requestID: resultID)
            }
        }
    }

    func deactivate(preservingInspection: Bool) {
        cancelActiveRequest()
        currentURL = nil
        activeRequestID = nil
        rawDevelopmentRequestedAt = nil
        isRAWDevelopmentPending = false
        isRAWDevelopmentUnavailable = false
        contentController.showLoading(preservingInspection: preservingInspection)
        logger.debug("renderer_deactivated renderer=image")
    }

    func close() {
        deactivate(preservingInspection: false)
        contentController.clear()
    }

    private func cancelActiveRequest() {
        guard let activeRequestID, let activeSubmissionSequence else { return }
        Task { await coordinator.cancel(id: activeRequestID, sequence: activeSubmissionSequence) }
        self.activeSubmissionSequence = nil
    }

    private func receive(_ event: ImageLoadingEvent, requestID: UUID) {
        guard activeRequestID == requestID else { return }
        switch event {
        case .metadata(let geometry):
            onMetadata?(requestID, geometry)
        case .representation(let representation, let status):
            if status == .developed {
                isRAWDevelopmentPending = false
                isRAWDevelopmentUnavailable = false
            }
            contentController.show(representation: representation, status: status,
                                   preservingInspection: true)
            onReady?(requestID)
            logger.info("representation_applied id=\(requestID.uuidString, privacy: .public) type=\(representation.type.rawValue, privacy: .public) quality=\(representation.quality.rawValue, privacy: .public) width=\(representation.image.cgImage.width) height=\(representation.image.cgImage.height) allocation_bytes=\(representation.image.estimatedDecodedBytes ?? 0, privacy: .public) elapsed_ms=\(self.elapsedMillisecondsSinceRequestStart(), privacy: .public)")
            if status == .developed, let rawDevelopmentRequestedAt {
                logger.info("raw_development_applied id=\(requestID.uuidString, privacy: .public) request_to_application_ms=\(self.elapsedMilliseconds(since: rawDevelopmentRequestedAt), privacy: .public)")
                self.rawDevelopmentRequestedAt = nil
            }
        case .developmentState(let status):
            if case .developmentUnavailable = status {
                isRAWDevelopmentPending = false
                isRAWDevelopmentUnavailable = true
                rawDevelopmentRequestedAt = nil
            }
            if case .developing = status {
                isRAWDevelopmentPending = true
                if rawDevelopmentRequestedAt == nil { rawDevelopmentRequestedAt = .now }
            }
            contentController.setDevelopmentStatus(status)
        case .failure(let message):
            isRAWDevelopmentPending = false
            rawDevelopmentRequestedAt = nil
            if contentController.currentRepresentationType == .embeddedRAW {
                isRAWDevelopmentUnavailable = true
                contentController.setDevelopmentStatus(.developmentUnavailable(message))
                return
            }
            contentController.show(error: NSError(domain: "Leid.ImagePreview", code: 1,
                                                  userInfo: [NSLocalizedDescriptionKey: message]))
            logger.error("initial_representation_failed id=\(requestID.uuidString, privacy: .public)")
            onFailure?(requestID, message)
        }
    }

    private func elapsedMillisecondsSinceRequestStart() -> Int {
        guard let requestStartedAt else { return 0 }
        return elapsedMilliseconds(since: requestStartedAt)
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }

    private func requestRAWDevelopmentIfNeeded(magnification: CGFloat) {
        guard contentController.currentRepresentationType == .embeddedRAW,
              let sourceSize = contentController.currentSourcePixelSize,
              let embeddedSize = contentController.currentRepresentationPixelSize else { return }
        let threshold = RAWDevelopmentPolicy.threshold(source: sourceSize, embedded: embeddedSize,
                                                       geometricallyCompatible: contentController.currentRepresentationGeometryIsCompatible)
        guard RAWDevelopmentPolicy.shouldDevelop(magnification: magnification, threshold: threshold) else { return }
        requestRAWDevelopment(trigger: .magnificationThreshold)
    }

    private func requestRAWDevelopment(trigger: RAWDevelopmentTrigger) {
        guard !isRAWDevelopmentPending,
              RAWDevelopmentRequestPolicy.allows(trigger: trigger, afterFailure: isRAWDevelopmentUnavailable),
              contentController.currentRepresentationType == .embeddedRAW,
              let requestID = activeRequestID, let currentURL else { return }
        if trigger == .explicitCommand { isRAWDevelopmentUnavailable = false }
        rawDevelopmentRequestedAt = .now
        let sequence = Self.makeSubmissionSequence()
        activeSubmissionSequence = sequence
        isRAWDevelopmentPending = true
        contentController.setDevelopmentStatus(.developing)
        Task { [weak self, coordinator] in
            guard let self else { return }
            _ = await coordinator.submitDevelopment(id: requestID, sequence: sequence, url: currentURL,
                                                     trigger: trigger,
                                                     expectedIdentity: self.contentController.currentRepresentationIdentity,
                                                     retainedBytes: self.contentController.currentRepresentationDecodedBytes) { [weak self] resultID, event in
                self?.receive(event, requestID: resultID)
            }
        }
    }
}
