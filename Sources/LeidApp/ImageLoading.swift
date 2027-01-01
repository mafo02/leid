import AppKit
import ImageIO
import OSLog
import UniformTypeIdentifiers

enum PreviewLoadingError: LocalizedError, Equatable {
    case missing
    case unreadable
    case unsupported
    case decodingFailed
    case resourceLimit

    var errorDescription: String? {
        switch self {
        case .missing: "The image is no longer available."
        case .unreadable: "The image could not be read."
        case .unsupported: "This file does not contain a supported image."
        case .decodingFailed: "The image could not be decoded."
        case .resourceLimit: "This image representation exceeds Leið's decoded-image resource budget."
        }
    }
}

enum ImageDiagnosticFormatting {
    static func dimensions(_ size: NSSize) -> String {
        "\(dimension(size.width))x\(dimension(size.height))"
    }

    private static func dimension(_ value: CGFloat) -> String {
        guard value.isFinite, value > 0, value < CGFloat(Int.max) else { return "unavailable" }
        return String(Int(value.rounded(.towardZero)))
    }
}

private struct RawEmbeddedPreviewMissing: Error {}

enum ImageRepresentationQuality: String, Comparable, Sendable {
    case reduced
    case unknown
    case full

    private var rank: Int {
        switch self {
        case .reduced: 0
        case .unknown: 1
        case .full: 2
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

struct DecodedPreviewImage: @unchecked Sendable {
    let cgImage: CGImage
    var pixelSize: NSSize { NSSize(width: cgImage.width, height: cgImage.height) }
    var aspectRatio: CGFloat { CGFloat(cgImage.width) / CGFloat(cgImage.height) }
    var estimatedDecodedBytes: UInt64? {
        guard cgImage.bytesPerRow > 0 else { return nil }
        let (bytes, overflow) = UInt64(cgImage.bytesPerRow).multipliedReportingOverflow(by: UInt64(cgImage.height))
        return overflow ? nil : bytes
    }
}

struct ImageRepresentation: @unchecked Sendable {
    let requestID: UUID
    let sourcePixelSize: NSSize
    let image: DecodedPreviewImage
    let quality: ImageRepresentationQuality
    var type: ImageRepresentationType = .raster
    var sourceIdentity: PreviewResourceIdentity? = nil
    var geometryIsCompatible: Bool = true
}

enum ImageLoadingPolicy {
    static let maximumInitialDimension = 2048
    static let maximumDecodedBytes: UInt64 = 512 * 1024 * 1024
    static let aggregateRepresentationBudget: UInt64 = 512 * 1024 * 1024

    static func estimatedBytes(width: UInt64, height: UInt64, bytesPerPixel: UInt64 = 4) -> UInt64? {
        guard width > 0, height > 0 else { return nil }
        let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: bytesPerPixel)
        return pixelOverflow || byteOverflow ? nil : bytes
    }

    static func permitsFullResolution(sourceSize: NSSize, retainedBytes: UInt64 = 0) -> Bool {
        guard sourceSize.width.isFinite, sourceSize.height.isFinite,
              sourceSize.width > 0, sourceSize.height > 0,
              sourceSize.width < CGFloat(UInt64.max), sourceSize.height < CGFloat(UInt64.max) else { return false }
        guard let full = estimatedBytes(width: UInt64(sourceSize.width), height: UInt64(sourceSize.height)),
              full <= maximumDecodedBytes else { return false }
        let (total, overflow) = full.addingReportingOverflow(retainedBytes)
        return !overflow && total <= aggregateRepresentationBudget
    }

    static func permitsRepresentation(_ image: DecodedPreviewImage, retainedBytes: UInt64 = 0) -> Bool {
        guard let bytes = image.estimatedDecodedBytes else { return false }
        let (total, overflow) = bytes.addingReportingOverflow(retainedBytes)
        return !overflow && bytes <= maximumDecodedBytes && total <= aggregateRepresentationBudget
    }
}

struct PreviewImageGeometry: Equatable, Sendable {
    let pixelSize: NSSize
    var rawMetadata: RAWImageMetadata? = nil
}

enum ImageLoader {
    static func isSafeDimensions(width: UInt64, height: UInt64) -> Bool {
        guard let bytes = ImageLoadingPolicy.estimatedBytes(width: width, height: height) else { return false }
        return bytes <= ImageLoadingPolicy.maximumDecodedBytes
    }

    static func geometry(_ url: URL) throws -> PreviewImageGeometry {
        try Task.checkCancellation()
        if let format = RawImageFormat.forURL(url) {
            let metadata = NativeRAWImageDecoder.metadata(url, format: format)
            if let developedSize = metadata.developedPixelSize {
                return PreviewImageGeometry(pixelSize: developedSize, rawMetadata: metadata)
            }
            guard let source = try source(for: url, validateRasterType: false),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let height = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
                return PreviewImageGeometry(pixelSize: .zero, rawMetadata: metadata)
            }
            return PreviewImageGeometry(pixelSize: orientedSize(width: width.doubleValue, height: height.doubleValue,
                                                                orientation: (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1),
                                        rawMetadata: metadata)
        }
        guard let source = try source(for: url),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.doubleValue > 0, height.doubleValue > 0 else { throw PreviewLoadingError.unsupported }
        try Task.checkCancellation()
        return PreviewImageGeometry(pixelSize: orientedSize(width: width.doubleValue, height: height.doubleValue,
                                                            orientation: (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1))
    }

    static func decode(_ url: URL, quality: ImageRepresentationQuality) throws -> DecodedPreviewImage {
        guard quality != .unknown else { throw PreviewLoadingError.unsupported }
        try Task.checkCancellation()
        guard let source = try source(for: url),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.uint64Value > 0, height.uint64Value > 0 else { throw PreviewLoadingError.decodingFailed }
        guard width.uint64Value <= UInt64(Int.max), height.uint64Value <= UInt64(Int.max) else {
            throw PreviewLoadingError.resourceLimit
        }
        let size = orientedSize(width: width.doubleValue, height: height.doubleValue,
                                orientation: (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1)
        if quality == .full && !ImageLoadingPolicy.permitsFullResolution(sourceSize: size) {
            throw PreviewLoadingError.resourceLimit
        }
        let maxDimension = quality == .reduced ? ImageLoadingPolicy.maximumInitialDimension : max(width.intValue, height.intValue)
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw PreviewLoadingError.decodingFailed
        }
        try Task.checkCancellation()
        guard image.width <= maxDimension || quality == .full,
              image.height <= maxDimension || quality == .full else { throw PreviewLoadingError.decodingFailed }
        if quality == .full,
           (DecodedPreviewImage(cgImage: image).estimatedDecodedBytes ?? UInt64.max) > ImageLoadingPolicy.maximumDecodedBytes {
            throw PreviewLoadingError.resourceLimit
        }
        return DecodedPreviewImage(cgImage: image)
    }

    static func load(_ url: URL) throws -> DecodedPreviewImage { try decode(url, quality: .full) }

    private static func source(for url: URL, validateRasterType: Bool = true) throws -> CGImageSource? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw PreviewLoadingError.missing }
        guard !isDirectory.boolValue else { throw PreviewLoadingError.unsupported }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw PreviewLoadingError.unreadable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw PreviewLoadingError.unreadable
        }
        guard let typeIdentifier = CGImageSourceGetType(source), let imageType = UTType(typeIdentifier as String),
              (imageType.conforms(to: .jpeg) || imageType.conforms(to: .png) || !validateRasterType), CGImageSourceGetCount(source) > 0 else {
            throw PreviewLoadingError.unsupported
        }
        return source
    }

    private static func orientedSize(width: Double, height: Double, orientation: Int) -> NSSize {
        let swapsAxes = (5...8).contains(orientation)
        return swapsAxes ? NSSize(width: height, height: width) : NSSize(width: width, height: height)
    }
}

enum PreviewRepresentationStatus: Equatable, Sendable {
    case upgrading
    case full
    case limited(String)
    case embedded
    case developing
    case developed
    case developmentUnavailable(String)
}

enum ImageLoadingEvent: @unchecked Sendable {
    case metadata(PreviewImageGeometry)
    case representation(ImageRepresentation, status: PreviewRepresentationStatus)
    case developmentState(PreviewRepresentationStatus)
    case failure(String)
}

struct ImageLoadingBackend: Sendable {
    var geometry: @Sendable (URL) throws -> PreviewImageGeometry
    var decode: @Sendable (URL, ImageRepresentationQuality) throws -> DecodedPreviewImage
    var embeddedRAW: @Sendable (URL) throws -> DecodedPreviewImage?
    var developRAW: @Sendable (URL, NSSize?, UInt64) throws -> DecodedPreviewImage
    var resourceIdentity: @Sendable (URL) -> PreviewResourceIdentity?

    init(geometry: @escaping @Sendable (URL) throws -> PreviewImageGeometry,
         decode: @escaping @Sendable (URL, ImageRepresentationQuality) throws -> DecodedPreviewImage,
         embeddedRAW: @escaping @Sendable (URL) throws -> DecodedPreviewImage? = NativeRAWImageDecoder.embeddedPreview,
         developRAW: @escaping @Sendable (URL, NSSize?, UInt64) throws -> DecodedPreviewImage = NativeRAWImageDecoder.develop,
         resourceIdentity: @escaping @Sendable (URL) -> PreviewResourceIdentity? = PreviewResourceIdentity.read) {
        self.geometry = geometry
        self.decode = decode
        self.embeddedRAW = embeddedRAW
        self.developRAW = developRAW
        self.resourceIdentity = resourceIdentity
    }

    static let live = ImageLoadingBackend(geometry: ImageLoader.geometry, decode: ImageLoader.decode)
}

struct ImageLoadingCoordinatorSnapshot: Equatable, Sendable {
    let activeDecodeCount: Int
    let peakDecodeCount: Int
    let hasPendingRequest: Bool
}

actor ImageLoadingCoordinator {
    typealias EventSink = @MainActor @Sendable (UUID, ImageLoadingEvent) -> Void

    static let shared = ImageLoadingCoordinator()

    private let backend: ImageLoadingBackend
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "ImageLoading")
    private var latestRequestID: UUID?
    private var latestSubmissionSequence: UInt64 = 0
    private var pendingRequest: Request?
    private var isDraining = false
    private var activeDecode: Task<DecodedPreviewImage, Error>?
    private var activeDecodeCount = 0
    private var peakDecodeCount = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    private struct Request: Sendable {
        let id: UUID
        let sequence: UInt64
        let url: URL
        let sink: EventSink
        let startedAt: ContinuousClock.Instant
        let developmentTrigger: RAWDevelopmentTrigger?
        let expectedIdentity: PreviewResourceIdentity?
        let retainedBytes: UInt64
    }

    init(backend: ImageLoadingBackend = .live) { self.backend = backend }

    @discardableResult
    func submit(id: UUID, sequence: UInt64, url: URL, sink: @escaping EventSink) -> Bool {
        enqueue(Request(id: id, sequence: sequence, url: url, sink: sink, startedAt: .now,
                        developmentTrigger: nil, expectedIdentity: nil, retainedBytes: 0))
    }

    @discardableResult
    func submitDevelopment(id: UUID, sequence: UInt64, url: URL, trigger: RAWDevelopmentTrigger,
                           expectedIdentity: PreviewResourceIdentity?, retainedBytes: UInt64 = 0,
                           sink: @escaping EventSink) -> Bool {
        enqueue(Request(id: id, sequence: sequence, url: url, sink: sink, startedAt: .now,
                        developmentTrigger: trigger, expectedIdentity: expectedIdentity,
                        retainedBytes: retainedBytes))
    }

    private func enqueue(_ request: Request) -> Bool {
        let id = request.id
        let sequence = request.sequence
        guard sequence > latestSubmissionSequence else {
            logger.debug("obsolete_submission_rejected id=\(id.uuidString, privacy: .public) sequence=\(sequence, privacy: .public)")
            return false
        }
        latestSubmissionSequence = sequence
        latestRequestID = id
        pendingRequest = request
        activeDecode?.cancel()
        logger.debug("request_started id=\(id.uuidString, privacy: .public)")
        guard !isDraining else { return true }
        isDraining = true
        Task { await drain() }
        return true
    }

    func cancel(id: UUID, sequence: UInt64) {
        guard sequence >= latestSubmissionSequence else { return }
        if sequence == latestSubmissionSequence, latestRequestID != id { return }
        latestSubmissionSequence = sequence
        latestRequestID = nil
        pendingRequest = nil
        activeDecode?.cancel()
        logger.debug("request_cancelled id=\(id.uuidString, privacy: .public)")
    }

    func snapshot() -> ImageLoadingCoordinatorSnapshot {
        ImageLoadingCoordinatorSnapshot(activeDecodeCount: activeDecodeCount,
                                        peakDecodeCount: peakDecodeCount,
                                        hasPendingRequest: pendingRequest != nil)
    }

    func waitUntilIdle() async {
        guard isDraining || pendingRequest != nil || activeDecodeCount != 0 else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func drain() async {
        while let request = pendingRequest {
            pendingRequest = nil
            await process(request)
        }
        isDraining = false
        let waiters = idleWaiters
        idleWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func process(_ request: Request) async {
        do {
            let backend = self.backend
            let metadataStart = ContinuousClock.now
            let metadataTask = Task.detached(priority: .userInitiated) { try backend.geometry(request.url) }
            let geometry = try await metadataTask.value
            guard isCurrent(request) else { return }
            logger.info("metadata_ready id=\(request.id.uuidString, privacy: .public) dimensions=\(ImageDiagnosticFormatting.dimensions(geometry.pixelSize), privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: metadataStart), privacy: .public)")
            if let raw = geometry.rawMetadata {
                logger.info("raw_metadata_ready id=\(request.id.uuidString, privacy: .public) format=\(raw.format.rawValue, privacy: .public) developed_dimensions=\(raw.developedPixelSize.map(ImageDiagnosticFormatting.dimensions) ?? "unknown", privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: metadataStart), privacy: .public)")
            }
            await request.sink(request.id, .metadata(geometry))

            if let rawMetadata = geometry.rawMetadata {
                guard request.expectedIdentity == nil || request.expectedIdentity == rawMetadata.identity,
                      sourceIsCurrent(rawMetadata.identity, url: request.url, backend: backend), isCurrent(request) else {
                    await request.sink(request.id, .failure("The source file changed while it was being inspected."))
                    return
                }
                if let trigger = request.developmentTrigger {
                    await developRAW(request, trigger: trigger, geometry: geometry, backend: backend)
                    return
                }
                do {
                    let embeddedStart = ContinuousClock.now
                    let embedded = try await decode(request) {
                        guard let image = try backend.embeddedRAW(request.url) else { throw RawEmbeddedPreviewMissing() }
                        return image
                    }
                    guard isCurrent(request) else { return }
                    guard sourceIsCurrent(rawMetadata.identity, url: request.url, backend: backend) else {
                        await request.sink(request.id, .failure("The source file changed while it was being inspected."))
                        return
                    }
                    let developedSize = rawMetadata.developedPixelSize
                    let compatible = developedSize.map { RAWDevelopmentPolicy.geometriesAreCompatible($0, embedded.pixelSize) } ?? false
                    let inspectionSize = compatible ? developedSize! : embedded.pixelSize
                    let quality = RAWDevelopmentPolicy.availableResolution(sourceSize: developedSize ?? geometry.pixelSize,
                                                                            representationSize: embedded.pixelSize)
                    let representation = ImageRepresentation(requestID: request.id, sourcePixelSize: inspectionSize,
                                                             image: embedded, quality: quality,
                                                             type: .embeddedRAW, sourceIdentity: rawMetadata.identity,
                                                             geometryIsCompatible: compatible)
                    logger.info("raw_embedded_ready id=\(request.id.uuidString, privacy: .public) format=\(rawMetadata.format.rawValue, privacy: .public) dimensions=\(embedded.cgImage.width)x\(embedded.cgImage.height, privacy: .public)")
                    logger.info("raw_embedded_acquisition id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: embeddedStart), privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .embedded))
                    return
                } catch is CancellationError { return }
                catch {
                    guard isCurrent(request) else { return }
                    logger.error("raw_embedded_unavailable id=\(request.id.uuidString, privacy: .public) format=\(rawMetadata.format.rawValue, privacy: .public)")
                    await developRAW(request, trigger: .missingEmbeddedPreview, geometry: geometry, backend: backend)
                }
                return
            }
            guard request.developmentTrigger == nil else {
                await request.sink(request.id, .failure(PreviewLoadingError.unsupported.localizedDescription))
                return
            }

            let large = max(geometry.pixelSize.width, geometry.pixelSize.height) > CGFloat(ImageLoadingPolicy.maximumInitialDimension)
            let firstQuality: ImageRepresentationQuality = large ? .reduced : .full
            do {
                let first = try await decode(request, quality: firstQuality)
                guard isCurrent(request) else { return }
                let representation = ImageRepresentation(requestID: request.id, sourcePixelSize: geometry.pixelSize,
                                                         image: first, quality: firstQuality)
                if firstQuality == .full {
                    logger.info("full_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .full))
                    return
                }
                logger.info("initial_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                await request.sink(request.id, .representation(representation, status: .upgrading))
                guard isCurrent(request) else { return }
                let retained = first.estimatedDecodedBytes ?? 0
                guard ImageLoadingPolicy.permitsFullResolution(sourceSize: geometry.pixelSize, retainedBytes: retained) else {
                    let reason = PreviewLoadingError.resourceLimit.localizedDescription
                    logger.info("upgrade_limited id=\(request.id.uuidString, privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .limited(reason)))
                    return
                }
                do {
                    let full = try await decode(request, quality: .full)
                    guard isCurrent(request) else { return }
                    let actualFullBytes = full.estimatedDecodedBytes ?? UInt64.max
                    let (actualTotal, overflow) = retained.addingReportingOverflow(actualFullBytes)
                    guard !overflow, actualTotal <= ImageLoadingPolicy.aggregateRepresentationBudget,
                          actualFullBytes <= ImageLoadingPolicy.maximumDecodedBytes else {
                        let reason = PreviewLoadingError.resourceLimit.localizedDescription
                        await request.sink(request.id, .representation(representation, status: .limited(reason)))
                        return
                    }
                    let fullRepresentation = ImageRepresentation(requestID: request.id, sourcePixelSize: geometry.pixelSize,
                                                                 image: full, quality: .full)
                    logger.info("full_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                    await request.sink(request.id, .representation(fullRepresentation, status: .full))
                } catch is CancellationError { return }
                catch {
                    guard isCurrent(request) else { return }
                    logger.error("upgrade_failed id=\(request.id.uuidString, privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .limited(error.localizedDescription)))
                }
            } catch is CancellationError { return }
            catch {
                guard isCurrent(request) else { return }
                if firstQuality == .reduced,
                   ImageLoadingPolicy.permitsFullResolution(sourceSize: geometry.pixelSize) {
                    do {
                        let full = try await decode(request, quality: .full)
                        guard isCurrent(request) else { return }
                        let representation = ImageRepresentation(requestID: request.id, sourcePixelSize: geometry.pixelSize,
                                                                 image: full, quality: .full)
                        logger.info("full_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                        await request.sink(request.id, .representation(representation, status: .full))
                        return
                    } catch is CancellationError { return }
                    catch { }
                }
                await request.sink(request.id, .failure(error.localizedDescription))
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(request) else { return }
            await request.sink(request.id, .failure(error.localizedDescription))
        }
    }

    private func decode(_ request: Request, quality: ImageRepresentationQuality) async throws -> DecodedPreviewImage {
        let backend = self.backend
        return try await decode(request) { try backend.decode(request.url, quality) }
    }

    private func decode(_ request: Request, operation: @escaping @Sendable () throws -> DecodedPreviewImage) async throws -> DecodedPreviewImage {
        guard isCurrent(request) else { throw CancellationError() }
        let decodeStart = ContinuousClock.now
        activeDecodeCount += 1
        peakDecodeCount = max(peakDecodeCount, activeDecodeCount)
        logger.debug("decode_concurrency active=\(self.activeDecodeCount, privacy: .public) peak=\(self.peakDecodeCount, privacy: .public)")
        let task = Task.detached(priority: .userInitiated, operation: operation)
        activeDecode = task
        defer {
            activeDecode = nil
            activeDecodeCount -= 1
        }
        let result = try await task.value
        try Task.checkCancellation()
        guard isCurrent(request) else { throw CancellationError() }
        logger.info("decode_ready id=\(request.id.uuidString, privacy: .public) width=\(result.cgImage.width) height=\(result.cgImage.height) allocation_bytes=\(result.estimatedDecodedBytes ?? 0, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: decodeStart), privacy: .public)")
        return result
    }

    private func developRAW(_ request: Request, trigger: RAWDevelopmentTrigger,
                            geometry: PreviewImageGeometry, backend: ImageLoadingBackend) async {
        guard let metadata = geometry.rawMetadata, isCurrent(request) else { return }
        guard sourceIsCurrent(metadata.identity, url: request.url, backend: backend) else {
            await reportDevelopmentFailure("The source file changed while it was being inspected.",
                                           trigger: trigger, request: request)
            return
        }
        guard request.retainedBytes < ImageLoadingPolicy.aggregateRepresentationBudget else {
            let reason = PreviewLoadingError.resourceLimit.localizedDescription
            if trigger == .missingEmbeddedPreview {
                await request.sink(request.id, .failure(reason))
            } else {
                await request.sink(request.id, .developmentState(.developmentUnavailable(reason)))
            }
            return
        }
        guard metadata.developedPixelSize.map({ ImageLoadingPolicy.permitsFullResolution(sourceSize: $0,
                                                                                         retainedBytes: request.retainedBytes) }) ?? true else {
            if trigger == .missingEmbeddedPreview {
                await request.sink(request.id, .failure(PreviewLoadingError.resourceLimit.localizedDescription))
            } else {
                await request.sink(request.id, .developmentState(.developmentUnavailable(PreviewLoadingError.resourceLimit.localizedDescription)))
            }
            return
        }
        await request.sink(request.id, .developmentState(.developing))
        do {
            let decoderStart = ContinuousClock.now
            let image = try await decode(request) {
                try backend.developRAW(request.url, metadata.developedPixelSize, request.retainedBytes)
            }
            let decoderElapsedMilliseconds = elapsedMilliseconds(since: decoderStart)
            guard isCurrent(request) else { return }
            guard sourceIsCurrent(metadata.identity, url: request.url, backend: backend) else {
                if trigger == .missingEmbeddedPreview {
                    await request.sink(request.id, .failure("The source file changed while it was being inspected."))
                } else {
                    await request.sink(request.id, .developmentState(.developmentUnavailable("The source file changed while it was being inspected.")))
                }
                return
            }
            let allocation = image.estimatedDecodedBytes ?? UInt64.max
            guard ImageLoadingPolicy.permitsRepresentation(image, retainedBytes: request.retainedBytes) else {
                throw PreviewLoadingError.resourceLimit
            }
            let compatible = metadata.developedPixelSize.map { RAWDevelopmentPolicy.geometriesAreCompatible($0, image.pixelSize) } ?? false
            let quality = RAWDevelopmentPolicy.availableResolution(sourceSize: metadata.developedPixelSize ?? geometry.pixelSize,
                                                                    representationSize: image.pixelSize)
            let representation = ImageRepresentation(requestID: request.id, sourcePixelSize: image.pixelSize,
                                                     image: image, quality: quality, type: .developedRAW,
                                                     sourceIdentity: metadata.identity,
                                                     geometryIsCompatible: compatible)
            logger.info("raw_development_ready id=\(request.id.uuidString, privacy: .public) format=\(metadata.format.rawValue, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) dimensions=\(image.cgImage.width)x\(image.cgImage.height, privacy: .public) allocation_bytes=\(allocation, privacy: .public) decoder_elapsed_ms=\(decoderElapsedMilliseconds, privacy: .public) geometry_compatible=\(compatible)")
            await request.sink(request.id, .representation(representation, status: .developed))
        } catch is CancellationError {
            logger.info("raw_development_cancelled id=\(request.id.uuidString, privacy: .public) trigger=\(trigger.rawValue, privacy: .public)")
        } catch {
            guard isCurrent(request) else { return }
            guard sourceIsCurrent(metadata.identity, url: request.url, backend: backend) else {
                await reportDevelopmentFailure("The source file changed while it was being inspected.",
                                               trigger: trigger, request: request)
                return
            }
            let outcome = (error as? PreviewLoadingError) == .resourceLimit ? "resource_limit" : "failed"
            logger.error("raw_development_failed id=\(request.id.uuidString, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) outcome=\(outcome, privacy: .public)")
            if trigger == .missingEmbeddedPreview {
                await request.sink(request.id, .failure(error.localizedDescription))
            } else {
                await request.sink(request.id, .developmentState(.developmentUnavailable(error.localizedDescription)))
            }
        }
    }

    private func reportDevelopmentFailure(_ message: String, trigger: RAWDevelopmentTrigger,
                                          request: Request) async {
        if trigger == .missingEmbeddedPreview {
            await request.sink(request.id, .failure(message))
        } else {
            await request.sink(request.id, .developmentState(.developmentUnavailable(message)))
        }
    }

    private func sourceIsCurrent(_ identity: PreviewResourceIdentity?, url: URL, backend: ImageLoadingBackend) -> Bool {
        guard let identity else { return true }
        return backend.resourceIdentity(url) == identity
    }

    private func isCurrent(_ request: Request) -> Bool {
        let current = latestRequestID == request.id && latestSubmissionSequence == request.sequence
        if !current { logger.debug("obsolete_result_rejected id=\(request.id.uuidString, privacy: .public) sequence=\(request.sequence, privacy: .public)") }
        return current
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
