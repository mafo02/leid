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
        case .unsupported: "This file does not contain a supported JPEG or PNG image."
        case .decodingFailed: "The image could not be decoded."
        case .resourceLimit: "The image is too large to decode at full resolution. A reduced preview is available."
        }
    }
}

enum ImageRepresentationQuality: Int, Comparable, Sendable {
    case reduced
    case full

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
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
}

struct PreviewImageGeometry: Equatable, Sendable {
    let pixelSize: NSSize
}

enum ImageLoader {
    static func isSafeDimensions(width: UInt64, height: UInt64) -> Bool {
        guard let bytes = ImageLoadingPolicy.estimatedBytes(width: width, height: height) else { return false }
        return bytes <= ImageLoadingPolicy.maximumDecodedBytes
    }

    static func geometry(_ url: URL) throws -> PreviewImageGeometry {
        try Task.checkCancellation()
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

    private static func source(for url: URL) throws -> CGImageSource? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw PreviewLoadingError.missing }
        guard !isDirectory.boolValue else { throw PreviewLoadingError.unsupported }
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw PreviewLoadingError.unreadable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw PreviewLoadingError.unreadable
        }
        guard let typeIdentifier = CGImageSourceGetType(source), let imageType = UTType(typeIdentifier as String),
              imageType.conforms(to: .jpeg) || imageType.conforms(to: .png), CGImageSourceGetCount(source) > 0 else {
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
}

enum ImageLoadingEvent: @unchecked Sendable {
    case metadata(PreviewImageGeometry)
    case representation(ImageRepresentation, status: PreviewRepresentationStatus)
    case failure(String)
}

struct ImageLoadingBackend: Sendable {
    var geometry: @Sendable (URL) throws -> PreviewImageGeometry
    var decode: @Sendable (URL, ImageRepresentationQuality) throws -> DecodedPreviewImage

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
        let url: URL
        let sink: EventSink
        let startedAt: ContinuousClock.Instant
    }

    init(backend: ImageLoadingBackend = .live) { self.backend = backend }

    @discardableResult
    func submit(id: UUID, sequence: UInt64, url: URL, sink: @escaping EventSink) -> Bool {
        guard sequence > latestSubmissionSequence else {
            logger.debug("obsolete_submission_rejected id=\(id.uuidString, privacy: .public) sequence=\(sequence, privacy: .public)")
            return false
        }
        latestSubmissionSequence = sequence
        latestRequestID = id
        pendingRequest = Request(id: id, url: url, sink: sink, startedAt: .now)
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
            let metadataTask = Task.detached(priority: .userInitiated) { try backend.geometry(request.url) }
            let geometry = try await metadataTask.value
            guard isCurrent(request.id) else { return }
            logger.debug("metadata_ready id=\(request.id.uuidString, privacy: .public)")
            await request.sink(request.id, .metadata(geometry))

            let large = max(geometry.pixelSize.width, geometry.pixelSize.height) > CGFloat(ImageLoadingPolicy.maximumInitialDimension)
            let firstQuality: ImageRepresentationQuality = large ? .reduced : .full
            do {
                let first = try await decode(request, quality: firstQuality)
                guard isCurrent(request.id) else { return }
                let representation = ImageRepresentation(requestID: request.id, sourcePixelSize: geometry.pixelSize,
                                                         image: first, quality: firstQuality)
                if firstQuality == .full {
                    logger.info("full_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .full))
                    return
                }
                logger.info("initial_representation_ready id=\(request.id.uuidString, privacy: .public) elapsed_ms=\(self.elapsedMilliseconds(since: request.startedAt), privacy: .public)")
                await request.sink(request.id, .representation(representation, status: .upgrading))
                guard isCurrent(request.id) else { return }
                let retained = first.estimatedDecodedBytes ?? 0
                guard ImageLoadingPolicy.permitsFullResolution(sourceSize: geometry.pixelSize, retainedBytes: retained) else {
                    let reason = PreviewLoadingError.resourceLimit.localizedDescription
                    logger.info("upgrade_limited id=\(request.id.uuidString, privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .limited(reason)))
                    return
                }
                do {
                    let full = try await decode(request, quality: .full)
                    guard isCurrent(request.id) else { return }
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
                    guard isCurrent(request.id) else { return }
                    logger.error("upgrade_failed id=\(request.id.uuidString, privacy: .public)")
                    await request.sink(request.id, .representation(representation, status: .limited(error.localizedDescription)))
                }
            } catch is CancellationError { return }
            catch {
                guard isCurrent(request.id) else { return }
                if firstQuality == .reduced,
                   ImageLoadingPolicy.permitsFullResolution(sourceSize: geometry.pixelSize) {
                    do {
                        let full = try await decode(request, quality: .full)
                        guard isCurrent(request.id) else { return }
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
            guard isCurrent(request.id) else { return }
            await request.sink(request.id, .failure(error.localizedDescription))
        }
    }

    private func decode(_ request: Request, quality: ImageRepresentationQuality) async throws -> DecodedPreviewImage {
        guard isCurrent(request.id) else { throw CancellationError() }
        activeDecodeCount += 1
        peakDecodeCount = max(peakDecodeCount, activeDecodeCount)
        logger.debug("decode_concurrency active=\(self.activeDecodeCount, privacy: .public) peak=\(self.peakDecodeCount, privacy: .public)")
        let backend = self.backend
        let task = Task.detached(priority: .userInitiated) { try backend.decode(request.url, quality) }
        activeDecode = task
        defer {
            activeDecode = nil
            activeDecodeCount -= 1
        }
        let result = try await task.value
        try Task.checkCancellation()
        guard isCurrent(request.id) else { throw CancellationError() }
        logger.debug("decode_ready id=\(request.id.uuidString, privacy: .public) quality=\(quality == .full ? "full" : "reduced", privacy: .public)")
        return result
    }

    private func isCurrent(_ id: UUID) -> Bool {
        let current = latestRequestID == id
        if !current { logger.debug("obsolete_result_rejected id=\(id.uuidString, privacy: .public)") }
        return current
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}
