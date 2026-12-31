import AppKit
import CoreImage
import ImageIO
import OSLog
import UniformTypeIdentifiers

enum RawImageFormat: String, CaseIterable, Sendable {
    case dng, cr2, cr3, raf, `3fr`, fff, nef, nrw, arw, orf, rw2, pef, iiq

    static func forURL(_ url: URL) -> Self? {
        Self(rawValue: url.pathExtension.lowercased())
    }
}

enum ImageRepresentationType: String, Equatable, Sendable {
    case raster
    case embeddedRAW
    case developedRAW
}

enum RAWDevelopmentTrigger: String, Equatable, Sendable {
    case missingEmbeddedPreview
    case explicitCommand
    case magnificationThreshold
    case peek
}

enum RAWDevelopmentRequestPolicy {
    static func allows(trigger: RAWDevelopmentTrigger, afterFailure: Bool) -> Bool {
        !afterFailure || trigger == .explicitCommand
    }
}

enum PreviewRAWDevelopmentShortcut {
    static func matches(characters: String, unmodifiedCharacters: String) -> Bool {
        [characters, unmodifiedCharacters].contains { $0.caseInsensitiveCompare("d") == .orderedSame }
    }
}

struct PreviewResourceIdentity: Equatable, Sendable {
    let fileSize: UInt64
    let modificationTime: TimeInterval
    let resourceIdentifier: String?

    static func read(_ url: URL) -> Self? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey]),
              let size = values.fileSize, let modified = values.contentModificationDate else { return nil }
        return Self(fileSize: UInt64(max(0, size)), modificationTime: modified.timeIntervalSince1970,
                    resourceIdentifier: values.fileResourceIdentifier.map { String(describing: $0) })
    }
}

struct RAWImageMetadata: Equatable, Sendable {
    let format: RawImageFormat
    let developedPixelSize: NSSize?
    let identity: PreviewResourceIdentity?
}

enum RAWDevelopmentPolicy {
    static func orientedSize(width: CGFloat, height: CGFloat, orientation: Int) -> NSSize {
        (5...8).contains(orientation) ? NSSize(width: height, height: width) : NSSize(width: width, height: height)
    }

    static func geometriesAreCompatible(_ developed: NSSize, _ embedded: NSSize) -> Bool {
        guard developed.width.isFinite, developed.height.isFinite,
              embedded.width.isFinite, embedded.height.isFinite,
              developed.width > 0, developed.height > 0,
              embedded.width > 0, embedded.height > 0 else { return false }
        let developedRatio = developed.width / developed.height
        let embeddedRatio = embedded.width / embedded.height
        return abs(developedRatio - embeddedRatio) / max(developedRatio, embeddedRatio) <= 0.005
    }

    static func threshold(source: NSSize, embedded: NSSize, geometricallyCompatible: Bool) -> CGFloat? {
        guard geometricallyCompatible,
              source.width.isFinite, source.height.isFinite,
              embedded.width.isFinite, embedded.height.isFinite,
              source.width > 0, source.height > 0,
              embedded.width > 0, embedded.height > 0 else { return nil }
        return min(embedded.width / source.width, embedded.height / source.height)
    }

    static func shouldDevelop(magnification: CGFloat, threshold: CGFloat?) -> Bool {
        guard let threshold, magnification.isFinite else { return false }
        return magnification > threshold
    }

    static func availableResolution(sourceSize: NSSize?, representationSize: NSSize) -> ImageRepresentationQuality {
        guard let sourceSize, sourceSize.width.isFinite, sourceSize.height.isFinite,
              sourceSize.width > 0, sourceSize.height > 0,
              representationSize.width.isFinite, representationSize.height.isFinite,
              representationSize.width > 0, representationSize.height > 0 else { return .unknown }
        return representationSize.width >= sourceSize.width && representationSize.height >= sourceSize.height
            ? .full : .reduced
    }
}

enum NativeRAWImageDecoder {
    private static let logger = Logger(subsystem: "com.mafo02.leid", category: "ImageLoading")
    private static let outputColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let renderingContext = CIContext(options: [.workingColorSpace: outputColorSpace,
                                                              .outputColorSpace: outputColorSpace])

    static func permitsOutputRender(extent: CGRect, retainedBytes: UInt64) -> Bool {
        guard extent.minX.isFinite, extent.minY.isFinite,
              extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return false }
        return ImageLoadingPolicy.permitsFullResolution(
            sourceSize: NSSize(width: extent.width, height: extent.height),
            retainedBytes: retainedBytes)
    }

    static func metadata(_ url: URL, format: RawImageFormat) -> RAWImageMetadata {
        guard let filter = CIRAWFilter(imageURL: url) else {
            return RAWImageMetadata(format: format, developedPixelSize: nil,
                                    identity: PreviewResourceIdentity.read(url))
        }
        let rawOrientation = ((filter.properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1)
        let nativeSize = filter.nativeSize
        let size = RAWDevelopmentPolicy.orientedSize(width: nativeSize.width, height: nativeSize.height,
                                                     orientation: rawOrientation)
        let validSize = size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0 ? size : nil
        return RAWImageMetadata(format: format, developedPixelSize: validSize,
                                identity: PreviewResourceIdentity.read(url))
    }

    static func embeddedPreview(_ url: URL) throws -> DecodedPreviewImage? {
        try Task.checkCancellation()
        guard let source = try rawSource(for: url) else { return nil }
        let options: CFDictionary = [
            kCGImageSourceCreateThumbnailFromImageAlways: false,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: ImageLoadingPolicy.maximumInitialDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        try Task.checkCancellation()
        let decoded = DecodedPreviewImage(cgImage: image)
        guard ImageLoadingPolicy.permitsRepresentation(decoded) else { throw PreviewLoadingError.resourceLimit }
        return decoded
    }

    static func develop(_ url: URL, expectedSize: NSSize?, retainedBytes: UInt64 = 0) throws -> DecodedPreviewImage {
        try Task.checkCancellation()
        if let expectedSize, !ImageLoadingPolicy.permitsFullResolution(sourceSize: expectedSize,
                                                                        retainedBytes: retainedBytes) {
            throw PreviewLoadingError.resourceLimit
        }
        guard let filter = CIRAWFilter(imageURL: url) else { throw PreviewLoadingError.decodingFailed }
        if let orientation = (filter.properties[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue,
           let imageOrientation = CGImagePropertyOrientation(rawValue: UInt32(orientation)) {
            filter.orientation = imageOrientation
        }
        guard let output = filter.outputImage else {
            throw PreviewLoadingError.decodingFailed
        }
        let bounds = output.extent.integral
        guard bounds.width.isFinite, bounds.height.isFinite,
              permitsOutputRender(extent: bounds, retainedBytes: retainedBytes) else {
            throw PreviewLoadingError.resourceLimit
        }
        try Task.checkCancellation()
        let renderStart = ContinuousClock.now
        guard let image = renderingContext.createCGImage(output, from: bounds, format: .RGBA8,
                                                         colorSpace: outputColorSpace) else {
            throw PreviewLoadingError.decodingFailed
        }
        let renderDuration = renderStart.duration(to: .now)
        let durationComponents = renderDuration.components
        let elapsedMilliseconds = Int(durationComponents.seconds * 1_000 + durationComponents.attoseconds / 1_000_000_000_000_000)
        logger.info("raw_render_complete dimensions=\(image.width)x\(image.height, privacy: .public) elapsed_ms=\(elapsedMilliseconds, privacy: .public)")
        try Task.checkCancellation()
        let decoded = DecodedPreviewImage(cgImage: image)
        guard ImageLoadingPolicy.permitsRepresentation(decoded) else { throw PreviewLoadingError.resourceLimit }
        return decoded
    }

    private static func rawSource(for url: URL) throws -> CGImageSource? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw PreviewLoadingError.unreadable }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw PreviewLoadingError.decodingFailed }
        return source
    }

}
