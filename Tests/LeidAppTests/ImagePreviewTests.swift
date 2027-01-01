import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Dispatch
import Testing
import UniformTypeIdentifiers
@testable import LeidApp

@Test func imageDiagnosticGeometryFormattingHandlesInvalidDimensions() {
    #expect(ImageDiagnosticFormatting.dimensions(NSSize(width: 800, height: 600)) == "800x600")
    #expect(ImageDiagnosticFormatting.dimensions(NSSize(width: CGFloat.nan, height: CGFloat.infinity)) == "unavailablexunavailable")
    #expect(ImageDiagnosticFormatting.dimensions(NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                        height: CGFloat(Int.max))) == "unavailablexunavailable")
}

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

@Test func rawFormatEligibilityAndMagnificationThresholdPolicy() {
    for format in RawImageFormat.allCases {
        #expect(RawImageFormat.forURL(URL(fileURLWithPath: "/tmp/PHOTO.\(format.rawValue)")) == format)
        #expect(RawImageFormat.forURL(URL(fileURLWithPath: "/tmp/PHOTO.\(format.rawValue.uppercased())")) == format)
        #expect(ImagePreviewEligibility.supportsImageExtension(URL(fileURLWithPath: "/tmp/PHOTO.\(format.rawValue.uppercased())")))
    }
    #expect(RawImageFormat.forURL(URL(fileURLWithPath: "/tmp/other.txt")) == nil)
    #expect(RAWDevelopmentPolicy.geometriesAreCompatible(NSSize(width: 6000, height: 4000), NSSize(width: 1500, height: 1000)))
    let threshold = RAWDevelopmentPolicy.threshold(source: NSSize(width: 6000, height: 4000),
                                                   embedded: NSSize(width: 1800, height: 800),
                                                   geometricallyCompatible: true)
    #expect(threshold == 0.2)
    #expect(!RAWDevelopmentPolicy.shouldDevelop(magnification: 0.199, threshold: threshold))
    #expect(!RAWDevelopmentPolicy.shouldDevelop(magnification: 0.2, threshold: threshold))
    #expect(RAWDevelopmentPolicy.shouldDevelop(magnification: 0.2001, threshold: threshold))
    #expect(RAWDevelopmentPolicy.availableResolution(sourceSize: NSSize(width: 1200, height: 800),
                                                     representationSize: NSSize(width: 600, height: 400)) == .reduced)
    #expect(RAWDevelopmentPolicy.availableResolution(sourceSize: NSSize(width: 800, height: 600),
                                                     representationSize: NSSize(width: 1000, height: 800)) == .full)
    #expect(RAWDevelopmentPolicy.availableResolution(sourceSize: nil,
                                                     representationSize: NSSize(width: 1000, height: 800)) == .unknown)
    #expect(RAWDevelopmentRequestPolicy.allows(trigger: .magnificationThreshold, afterFailure: false))
    #expect(!RAWDevelopmentRequestPolicy.allows(trigger: .peek, afterFailure: true))
    #expect(!RAWDevelopmentRequestPolicy.allows(trigger: .magnificationThreshold, afterFailure: true))
    #expect(RAWDevelopmentRequestPolicy.allows(trigger: .explicitCommand, afterFailure: true))
    #expect(ImageLoadingPolicy.permitsFullResolution(sourceSize: NSSize(width: 1000, height: 1000),
                                                     retainedBytes: 450 * 1024 * 1024))
    #expect(!NativeRAWImageDecoder.permitsOutputRender(extent: CGRect(x: 0, y: 0, width: 6000, height: 4000),
                                                       retainedBytes: 450 * 1024 * 1024))
    #expect(RAWDevelopmentPolicy.threshold(source: NSSize(width: 6000, height: 4000),
                                           embedded: NSSize(width: 1800, height: 800),
                                           geometricallyCompatible: false) == nil)
    #expect(ImagePreviewEligibility.supportsImageExtension(URL(fileURLWithPath: "/tmp/image.CR3")))
    #expect(ImagePreviewEligibility.supportsImageExtension(URL(fileURLWithPath: "/tmp/image.JPG")))
    #expect(!ImagePreviewEligibility.supportsImageExtension(URL(fileURLWithPath: "/tmp/notes.txt")))
    #expect(PreviewRAWDevelopmentShortcut.matches(characters: "D", unmodifiedCharacters: "d"))
    #expect(!PreviewRAWDevelopmentShortcut.matches(characters: "x", unmodifiedCharacters: "x"))
    #expect(RAWDevelopmentPolicy.orientedSize(width: 6000, height: 4000, orientation: 6) == NSSize(width: 4000, height: 6000))
}

@Test func rawDevelopmentRejectsSourceChangesAndRetainsEmbeddedPreviewOnFailure() async throws {
    let image = try makeSyntheticPreviewImage(width: 320, height: 240)
    let expectedIdentity = PreviewResourceIdentity(fileSize: 10, modificationTime: 1, resourceIdentifier: "old")
    let currentIdentity = PreviewResourceIdentity(fileSize: 10, modificationTime: 2, resourceIdentifier: "new")
    let mismatchCalls = DecodeCallProbe()
    let mismatchEvents = LoadingEventProbe()
    let mismatchBackend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: image.pixelSize,
                                               rawMetadata: RAWImageMetadata(format: .raf,
                                                                             developedPixelSize: image.pixelSize,
                                                                             identity: expectedIdentity)) },
        decode: { _, _ in image }, embeddedRAW: { _ in mismatchCalls.record("embedded"); return image },
        developRAW: { _, _, _ in mismatchCalls.record("developed"); return image },
        resourceIdentity: { _ in currentIdentity })
    let mismatchCoordinator = ImageLoadingCoordinator(backend: mismatchBackend)
    let mismatchID = UUID()
    await mismatchCoordinator.submit(id: mismatchID, sequence: 30, url: URL(fileURLWithPath: "/tmp/changed.raf")) {
        mismatchEvents.record(resultID: $0, event: $1)
    }
    await mismatchCoordinator.waitUntilIdle()
    #expect(mismatchEvents.snapshot().contains { if case .failure = $0.1 { true } else { false } })
    #expect(!mismatchCalls.contains("embedded"))
    #expect(!mismatchCalls.contains("developed"))

    let events = LoadingEventProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: image.pixelSize,
                                               rawMetadata: RAWImageMetadata(format: .dng, developedPixelSize: image.pixelSize, identity: nil)) },
        decode: { _, _ in image }, embeddedRAW: { _ in image },
        developRAW: { _, _, _ in throw PreviewLoadingError.decodingFailed })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    let url = URL(fileURLWithPath: "/tmp/failing.dng")
    await coordinator.submit(id: id, sequence: 31, url: url) { events.record(resultID: $0, event: $1) }
    await events.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    await coordinator.submitDevelopment(id: id, sequence: 32, url: url, trigger: .explicitCommand,
                                        expectedIdentity: nil) { events.record(resultID: $0, event: $1) }
    await coordinator.waitUntilIdle()
    let observed = events.snapshot()
    #expect(observed.contains { if case .developmentState(.developmentUnavailable) = $0.1 { true } else { false } })
    #expect(observed.contains { if case .representation(let value, .embedded) = $0.1 { value.type == .embeddedRAW } else { false } })
    #expect(!observed.contains { if case .representation(_, .developed) = $0.1 { true } else { false } })
}

@Test func sourceChangeBetweenCoordinatorCheckAndDevelopmentHasTerminalOutcome() async throws {
    let image = try makeSyntheticPreviewImage(width: 64, height: 48)
    let original = PreviewResourceIdentity(fileSize: 10, modificationTime: 1, resourceIdentifier: "raw-original")
    let changed = PreviewResourceIdentity(fileSize: 11, modificationTime: 2, resourceIdentifier: "raw-changed")
    let identitySequence = ResourceIdentitySequence([original, changed])
    let decodeCalls = DecodeCallProbe()
    let events = LoadingEventProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in
            PreviewImageGeometry(pixelSize: NSSize(width: 600, height: 400),
                                 rawMetadata: RAWImageMetadata(format: .dng,
                                                               developedPixelSize: NSSize(width: 600, height: 400),
                                                               identity: original))
        }, decode: { _, _ in image }, embeddedRAW: { _ in image },
        developRAW: { _, _, _ in decodeCalls.record("develop"); return image },
        resourceIdentity: { _ in identitySequence.next() })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submitDevelopment(id: id, sequence: 70, url: URL(fileURLWithPath: "/tmp/change-between-checks.dng"),
                                        trigger: .peek, expectedIdentity: original) {
        events.record(resultID: $0, event: $1)
    }
    await coordinator.waitUntilIdle()
    let observed = events.snapshot()
    #expect(observed.contains { if case .developmentState(.developmentUnavailable) = $0.1 { true } else { false } })
    #expect(!decodeCalls.contains("develop"))
}

@Test func rawDevelopmentPreflightIncludesRetainedEmbeddedAllocation() async throws {
    let events = LoadingEventProbe()
    let image = try makeSyntheticPreviewImage(width: 64, height: 32)
    let calls = DecodeCallProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 1000, height: 1000),
                                               rawMetadata: RAWImageMetadata(format: .cr2,
                                                                             developedPixelSize: NSSize(width: 1000, height: 1000),
                                                                             identity: nil)) },
        decode: { _, _ in image }, embeddedRAW: { _ in image },
        developRAW: { _, _, _ in calls.record("develop"); return image })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    await coordinator.submitDevelopment(id: UUID(), sequence: 40, url: URL(fileURLWithPath: "/tmp/large.cr2"),
                                        trigger: .explicitCommand, expectedIdentity: nil,
                                        retainedBytes: ImageLoadingPolicy.maximumDecodedBytes) { events.record(resultID: $0, event: $1) }
    await coordinator.waitUntilIdle()
    #expect(!calls.contains("develop"))
    #expect(events.snapshot().contains { if case .developmentState(.developmentUnavailable) = $0.1 { true } else { false } })
}

@Test func rawDevelopmentCancellationKeepsSingleSlotAndLatestPendingRequestWins() async throws {
    let gate = DecodeTestGate()
    let calls = DecodeCallProbe()
    let obsoleteEvents = LoadingEventProbe()
    let latestEvents = LoadingEventProbe()
    let image = try makeSyntheticPreviewImage(width: 128, height: 96)
    let geometry = PreviewImageGeometry(pixelSize: image.pixelSize,
                                        rawMetadata: RAWImageMetadata(format: .raf,
                                                                      developedPixelSize: image.pixelSize,
                                                                      identity: nil))
    let backend = ImageLoadingBackend(geometry: { _ in geometry }, decode: { _, _ in image },
                                      embeddedRAW: { _ in image }, developRAW: { url, _, _ in
        calls.record(url.lastPathComponent)
        if url.lastPathComponent == "first.raf" { gate.blockUntilReleased() }
        return image
    })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submitDevelopment(id: id, sequence: 50, url: URL(fileURLWithPath: "/tmp/first.raf"),
                                        trigger: .explicitCommand, expectedIdentity: nil) {
        obsoleteEvents.record(resultID: $0, event: $1)
    }
    await gate.waitUntilStarted()
    await coordinator.submitDevelopment(id: id, sequence: 51, url: URL(fileURLWithPath: "/tmp/latest.raf"),
                                        trigger: .explicitCommand, expectedIdentity: nil) {
        latestEvents.record(resultID: $0, event: $1)
    }
    let waiting = await coordinator.snapshot()
    #expect(waiting.activeDecodeCount == 1)
    #expect(waiting.hasPendingRequest)
    gate.release()
    await latestEvents.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    let finished = await coordinator.snapshot()
    #expect(finished.peakDecodeCount == 1)
    #expect(calls.contains("first.raf"))
    #expect(calls.contains("latest.raf"))
    #expect(!obsoleteEvents.snapshot().contains { $0.0 == id && isAnyRepresentation($0.1) })
    #expect(latestEvents.snapshot().contains { $0.0 == id && isAnyRepresentation($0.1) })
}

@Test func rawCoordinatorUsesEmbeddedPreviewUntilExplicitDevelopment() async throws {
    let events = LoadingEventProbe()
    let calls = DecodeCallProbe()
    let embedded = try makeSyntheticPreviewImage(width: 1500, height: 1000)
    let developed = try makeSyntheticPreviewImage(width: 6000, height: 4000)
    let geometry = PreviewImageGeometry(pixelSize: NSSize(width: 6000, height: 4000),
                                        rawMetadata: RAWImageMetadata(format: .dng,
                                                                      developedPixelSize: NSSize(width: 6000, height: 4000),
                                                                      identity: nil))
    let backend = ImageLoadingBackend(geometry: { _ in geometry },
                                      decode: { _, _ in Issue.record("Raster decode must not be used for RAW"); return embedded },
                                      embeddedRAW: { _ in calls.record("embedded"); return embedded },
                                      developRAW: { _, _, _ in calls.record("developed"); return developed })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let url = URL(fileURLWithPath: "/tmp/photo.dng")
    let id = UUID()
    await coordinator.submit(id: id, sequence: 10, url: url) { events.record(resultID: $0, event: $1) }
    await events.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    let initial = events.snapshot().compactMap { _, event -> ImageRepresentation? in
        if case .representation(let value, .embedded) = event { return value }
        return nil
    }.first
    #expect(initial?.type == .embeddedRAW)
    #expect(initial?.quality == .reduced)
    #expect(!calls.contains("developed"))

    let developmentEvents = LoadingEventProbe()
    await coordinator.submitDevelopment(id: id, sequence: 11, url: url, trigger: .explicitCommand,
                                        expectedIdentity: nil) { developmentEvents.record(resultID: $0, event: $1) }
    await developmentEvents.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    let replacement = developmentEvents.snapshot().compactMap { _, event -> ImageRepresentation? in
        if case .representation(let value, .developed) = event { return value }
        return nil
    }.first
    #expect(replacement?.type == .developedRAW)
    #expect(replacement?.quality == .full)
    #expect(calls.contains("developed"))
    let snapshot = await coordinator.snapshot()
    #expect(snapshot.peakDecodeCount == 1)
}

@Test func developedRAWUsesActualDimensionsAndSeparatesCompatibilityFromResolution() async throws {
    let embedded = try makeSyntheticPreviewImage(width: 300, height: 200)
    let developed = try makeSyntheticPreviewImage(width: 600, height: 400)
    let sourceSize = NSSize(width: 1200, height: 800)
    let geometry = PreviewImageGeometry(pixelSize: sourceSize,
                                        rawMetadata: RAWImageMetadata(format: .dng,
                                                                      developedPixelSize: sourceSize,
                                                                      identity: nil))
    let embeddedEvents = LoadingEventProbe()
    let developedEvents = LoadingEventProbe()
    let retainedAllocations = DecodeCallProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in geometry }, decode: { _, _ in Issue.record("RAW must not use raster decoding"); return embedded },
        embeddedRAW: { _ in embedded },
        developRAW: { _, _, retainedBytes in retainedAllocations.record(String(retainedBytes)); return developed })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    let url = URL(fileURLWithPath: "/tmp/reduced-output.dng")
    await coordinator.submit(id: id, sequence: 80, url: url) {
        embeddedEvents.record(resultID: $0, event: $1)
    }
    await embeddedEvents.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    let retained = try #require(embeddedEvents.snapshot().compactMap { _, event -> UInt64? in
        if case .representation(let value, .embedded) = event { return value.image.estimatedDecodedBytes }
        return nil
    }.first)
    await coordinator.submitDevelopment(id: id, sequence: 81, url: url, trigger: .peek,
                                        expectedIdentity: nil, retainedBytes: retained) {
        developedEvents.record(resultID: $0, event: $1)
    }
    await developedEvents.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    let representation = try #require(developedEvents.snapshot().compactMap { _, event -> ImageRepresentation? in
        if case .representation(let value, .developed) = event { return value }
        return nil
    }.first)
    #expect(retainedAllocations.contains(String(retained)))
    #expect(representation.sourcePixelSize == developed.pixelSize)
    #expect(representation.quality == .reduced)
    #expect(representation.geometryIsCompatible)
    let incompatibleButSufficient = RAWDevelopmentPolicy.availableResolution(
        sourceSize: NSSize(width: 800, height: 600), representationSize: NSSize(width: 1000, height: 800))
    #expect(incompatibleButSufficient == .full)
    #expect(!RAWDevelopmentPolicy.geometriesAreCompatible(NSSize(width: 800, height: 600),
                                                          NSSize(width: 1000, height: 800)))
}

@Test func rawMissingEmbeddedPreviewAutomaticallyFallsBackToDevelopment() async throws {
    let events = LoadingEventProbe()
    let image = try makeSyntheticPreviewImage(width: 600, height: 400)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: .zero,
                                               rawMetadata: RAWImageMetadata(format: .cr3, developedPixelSize: nil, identity: nil)) },
        decode: { _, _ in image }, embeddedRAW: { _ in nil }, developRAW: { _, _, _ in image })
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submit(id: id, sequence: 20, url: URL(fileURLWithPath: "/tmp/no-preview.cr3")) {
        events.record(resultID: $0, event: $1)
    }
    await events.waitForRepresentation(for: id)
    await coordinator.waitUntilIdle()
    #expect(events.snapshot().contains { if case .developmentState(.developing) = $0.1 { true } else { false } })
    let representation = try #require(events.snapshot().compactMap { _, event -> ImageRepresentation? in
        if case .representation(let value, .developed) = event { return value }
        return nil
    }.first)
    #expect(representation.type == .developedRAW)
    #expect(representation.sourcePixelSize == image.pixelSize)
    #expect(representation.quality == .unknown)
    #expect(!representation.geometryIsCompatible)
}

@Test @MainActor func rawKeyboardCommandAndDeliberateMagnificationRouting() throws {
    _ = NSApplication.shared
    let controller = ImagePreviewContentController()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 320),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    window.contentViewController = controller
    let image = try makeSyntheticPreviewImage(width: 100, height: 80)
    let id = UUID()
    controller.show(representation: ImageRepresentation(requestID: id, sourcePixelSize: NSSize(width: 400, height: 320),
                                                        image: image, quality: .reduced, type: .embeddedRAW,
                                                        geometryIsCompatible: true),
                    status: .embedded)
    var explicitRequests = 0
    var magnifications: [CGFloat] = []
    controller.explicitRAWDevelopmentAction = { explicitRequests += 1 }
    controller.deliberateMagnificationAction = { magnifications.append($0) }
    controller.performCommand(.fit)
    controller.performCommand(.naturalFit)
    controller.userInitiatedWindowResize(preservingSourceAnchor: nil)
    #expect(magnifications.isEmpty)
    #expect(controller.handle(keyCode: 12, modifiers: [.command], characters: "d", unmodifiedCharacters: "d"))
    #expect(explicitRequests == 1)
    #expect(controller.handle(keyCode: 126, modifiers: [.command], characters: "", unmodifiedCharacters: ""))
    #expect(magnifications.count == 1 && magnifications[0] > 1)
    #expect(controller.handle(keyCode: 18, modifiers: [.command], characters: "1", unmodifiedCharacters: "1"))
    #expect(magnifications.count == 2 && magnifications[1] == 1)

    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: image.pixelSize,
                                                        image: image, quality: .full), status: .full)
    #expect(!controller.handle(keyCode: 12, modifiers: [.command], characters: "d", unmodifiedCharacters: "d"))
    #expect(explicitRequests == 1)
}

@Test @MainActor func rawRepresentationReplacementPreservesInspectionAndWindowFrame() throws {
    _ = NSApplication.shared
    let embedded = try makeSyntheticPreviewImage(width: 400, height: 300)
    let developed = try makeSyntheticPreviewImage(width: 800, height: 600)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 80, y: 90, width: 600, height: 500),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let id = UUID()
    let sourceSize = NSSize(width: 1600, height: 1200)
    let developItem = NSMenuItem(title: "Develop RAW", action: #selector(ImagePreviewWindow.developRAW(_:)), keyEquivalent: "d")
    #expect(!window.validateMenuItem(developItem))
    controller.show(representation: ImageRepresentation(requestID: id, sourcePixelSize: sourceSize,
                                                        image: embedded, quality: .reduced, type: .embeddedRAW,
                                                        geometryIsCompatible: true), status: .embedded)
    #expect(window.validateMenuItem(developItem))
    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.handle(keyCode: 126, command: true))
    let magnification = controller.currentMagnification
    let anchor = try #require(controller.currentSourceAnchorAtViewportCenter)
    let frame = window.frame
    controller.show(representation: ImageRepresentation(requestID: id, sourcePixelSize: sourceSize,
                                                        image: developed, quality: .full, type: .developedRAW,
                                                        geometryIsCompatible: true), status: .developed,
                    preservingInspection: true)
    #expect(controller.currentMagnification == magnification)
    #expect(controller.currentRepresentationType == .developedRAW)
    #expect(!window.validateMenuItem(developItem))
    #expect(window.frame == frame)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - anchor.x) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - anchor.y) < 0.001)
}

@Test @MainActor func deliberateDoubleClickMagnificationUsesRAWDevelopmentThreshold() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 80, y: 90, width: 600, height: 500),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let embedded = try makeSyntheticPreviewImage(width: 400, height: 300)
    let sourceSize = NSSize(width: 1600, height: 1200)
    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: sourceSize,
                                                        image: embedded, quality: .reduced, type: .embeddedRAW,
                                                        geometryIsCompatible: true), status: .embedded)
    let threshold = RAWDevelopmentPolicy.threshold(source: sourceSize, embedded: embedded.pixelSize,
                                                   geometricallyCompatible: true)
    var increases: [CGFloat] = []
    controller.deliberateMagnificationAction = { increases.append($0) }
    #expect(controller.handle(keyCode: 125, modifiers: [.command], characters: "", unmodifiedCharacters: ""))
    let beforeDoubleClick = controller.currentMagnification
    controller.toggleDoubleClick(at: NSPoint(x: 120, y: 120))
    #expect(beforeDoubleClick < 1)
    #expect(increases.count == 1)
    if let increased = increases.first {
        #expect(RAWDevelopmentPolicy.shouldDevelop(magnification: increased, threshold: threshold))
    }
    controller.toggleDoubleClick(at: NSPoint(x: 120, y: 120))
    #expect(increases.count == 1)
}

@Test func previewKeyboardMagnificationShortcutsRecognizeSwedishCharacters() {
    #expect(PreviewMagnificationShortcut.action(characters: "ö", unmodifiedCharacters: "ö") == .zoomIn)
    #expect(PreviewMagnificationShortcut.action(characters: "Ö", unmodifiedCharacters: "ö") == .zoomIn)
    #expect(PreviewMagnificationShortcut.action(characters: "ä", unmodifiedCharacters: "ä") == .zoomOut)
    #expect(PreviewMagnificationShortcut.action(characters: "", unmodifiedCharacters: "ä") == .zoomOut)
    #expect(PreviewMagnificationShortcut.action(characters: "´", unmodifiedCharacters: "´") == nil)
    #expect(PreviewMagnificationShortcut.action(characters: "+", unmodifiedCharacters: "=") == nil)
}

@Test func peekPressReleaseAndDismissalStateIsMomentary() {
    #expect(PreviewPeekKeyCommand.isUnmodifiedP(characters: "p", unmodifiedCharacters: "p", modifiers: []))
    #expect(PreviewPeekKeyCommand.isUnmodifiedP(characters: "P", unmodifiedCharacters: "p", modifiers: []))
    #expect(!PreviewPeekKeyCommand.isUnmodifiedP(characters: "p", unmodifiedCharacters: "p", modifiers: [.command]))
    #expect(!PreviewPeekKeyCommand.isUnmodifiedP(characters: "P", unmodifiedCharacters: "p", modifiers: [.shift]))

    var state = PreviewPeekState()
    let firstPress = state.press(isRepeat: false)
    #expect(firstPress)
    #expect(state.isVisible)
    let repeatedPress = state.press(isRepeat: true)
    #expect(!repeatedPress)
    state.dismiss() // Focus loss, navigation, close and fullscreen all use the same involuntary dismissal.
    #expect(!state.isVisible)
    let staleRepeat = state.press(isRepeat: true)
    #expect(!staleRepeat)
    let newPress = state.press(isRepeat: false)
    #expect(newPress)
    state.release()
    #expect(!state.isKeyDown && !state.isVisible)
}

@Test func peekCropUsesBackingPixelsAndKeepsPointerAnchorCentred() {
    let source = NSSize(width: 6000, height: 4000)
    let representation = NSSize(width: 1500, height: 1000)
    let oneX = PreviewPeekGeometry.representationCrop(sourceSize: source, representationSize: representation,
                                                      anchor: NSPoint(x: 0.5, y: 0.5), backingScale: 1)
    let twoX = PreviewPeekGeometry.representationCrop(sourceSize: source, representationSize: representation,
                                                      anchor: NSPoint(x: 0.5, y: 0.5), backingScale: 2)
    #expect(oneX.width == 80 && oneX.height == 80)
    #expect(oneX.midX == 750 && oneX.midY == 500)
    #expect(twoX.width == 160 && twoX.height == 160)
    #expect(twoX.midX == 750 && twoX.midY == 500)
    let edge = PreviewPeekGeometry.representationCrop(sourceSize: source, representationSize: representation,
                                                      anchor: NSPoint(x: 0, y: 1), backingScale: 1)
    #expect(edge.midX == 0 && edge.midY == 1000)
    #expect(edge.minX < 0 && edge.maxY > representation.height)
    #expect(!PreviewPeekGeometry.hasFullSourceDetail(sourceSize: source, representationSize: representation,
                                                     geometryIsCompatible: true))
    #expect(PreviewPeekGeometry.hasFullSourceDetail(sourceSize: source, representationSize: source,
                                                    geometryIsCompatible: true))
    #expect(!PreviewPeekGeometry.hasFullSourceDetail(sourceSize: source, representationSize: source,
                                                     geometryIsCompatible: false))
}

@Test func peekInitialPlacementUsesWindowPointerOrImageCenterFallback() {
    let displayedImageFrame = NSRect(x: 200, y: 150, width: 400, height: 300)
    let imageCenter = NSPoint(x: 460, y: 370)
    let pointer = NSPoint(x: 220, y: 190)
    #expect(PreviewPeekPlacement.initialCenter(mouseInWindow: pointer,
                                               displayedImageFrameInWindow: displayedImageFrame,
                                               imageCenterInWindow: imageCenter) == pointer)
    #expect(PreviewPeekPlacement.initialCenter(mouseInWindow: NSPoint(x: 120, y: 100),
                                               displayedImageFrameInWindow: displayedImageFrame,
                                               imageCenterInWindow: imageCenter) == imageCenter)
    #expect(PreviewPeekPlacement.initialCenter(mouseInWindow: NSPoint(x: 40, y: 900),
                                               displayedImageFrameInWindow: displayedImageFrame,
                                               imageCenterInWindow: imageCenter) == imageCenter)
    #expect(PreviewPeekPlacement.initialCenter(mouseInWindow: nil,
                                               displayedImageFrameInWindow: displayedImageFrame,
                                               imageCenterInWindow: imageCenter) == imageCenter)
}

@Test @MainActor func peekPreservesInspectionAndUpdatesAcrossRepresentationReplacement() throws {
    _ = NSApplication.shared
    let window = NSWindow(contentRect: NSRect(x: 80, y: 90, width: 600, height: 500),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let sourceSize = NSSize(width: 1600, height: 1200)
    let embedded = try makeSyntheticPreviewImage(width: 400, height: 300)
    let developed = try makeSyntheticPreviewImage(width: 1600, height: 1200)
    let requestID = UUID()
    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                        image: embedded, quality: .reduced, type: .embeddedRAW,
                                                        geometryIsCompatible: true), status: .embedded)
    controller.performCommand(.oneToOne)
    _ = controller.pan(dx: 1, dy: 1)
    let inspection = controller.inspectionSnapshot
    let centerAnchor = try #require(controller.currentSourceAnchorAtViewportCenter)
    var developmentTriggers: [RAWDevelopmentTrigger] = []
    controller.peekRAWDevelopmentAction = { developmentTriggers.append($0) }
    #expect(controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 240, y: 210)))
    #expect(controller.isPeekVisible)
    #expect(controller.isPeekRepresentationRetained)
    #expect(controller.currentPeekDetail == .reduced)
    #expect(developmentTriggers == [.peek])
    _ = controller.pressPeek(isRepeat: true, pointerInWindow: NSPoint(x: 240, y: 210))
    #expect(developmentTriggers == [.peek])
    let pointerAnchor = try #require(controller.currentPeekAnchor)
    controller.updatePeekPointer(NSPoint(x: 270, y: 230))
    #expect(controller.currentPeekAnchor != pointerAnchor)
    #expect(developmentTriggers == [.peek])
    #expect(controller.inspectionSnapshot == inspection)
    #expect(controller.currentSourceAnchorAtViewportCenter == centerAnchor)

    let upgradedAnchor = try #require(controller.currentPeekAnchor)
    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                        image: developed, quality: .full, type: .developedRAW,
                                                        geometryIsCompatible: true), status: .developed,
                    preservingInspection: true)
    #expect(controller.isPeekVisible)
    #expect(controller.currentPeekAnchor == upgradedAnchor)
    #expect(controller.currentPeekDetail == .fullSource)
    #expect(controller.inspectionSnapshot == inspection)
    #expect(controller.releasePeek())
    #expect(!controller.isPeekVisible)
    #expect(!controller.isPeekRepresentationRetained)
    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                        image: developed, quality: .full, type: .developedRAW,
                                                        geometryIsCompatible: true), status: .developed,
                    preservingInspection: true)
    #expect(!controller.isPeekVisible)
    controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 270, y: 230))
    controller.fullscreenPresentationWillBegin()
    #expect(!controller.isPeekVisible)
    #expect(!controller.isPeekRepresentationRetained)
    controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 270, y: 230))
    controller.fullscreenPresentationDidCancel()
    #expect(!controller.isPeekVisible)
    #expect(!controller.isPeekRepresentationRetained)
    controller.dismissPeek() // Key-window or application focus loss.
    #expect(!controller.isPeekVisible)
    controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 270, y: 230))
    controller.showLoading()
    #expect(!controller.isPeekVisible)
    #expect(!controller.isPeekRepresentationRetained)
    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: sourceSize,
                                                        image: embedded, quality: .reduced, type: .embeddedRAW,
                                                        geometryIsCompatible: false), status: .embedded)
    controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 270, y: 230))
    #expect(developmentTriggers == [.peek, .peek])
    controller.clear()
    #expect(!controller.isPeekVisible)
    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: sourceSize,
                                                        image: embedded, quality: .unknown, type: .embeddedRAW,
                                                        geometryIsCompatible: false), status: .embedded)
    controller.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 270, y: 230))
    #expect(controller.currentPeekDetail == .geometryUnverified)
    controller.clear()
}

@Test @MainActor func peekWindowRoutesPKeyUpAndDoesNotReactivateOnRepeat() throws {
    _ = NSApplication.shared
    let window = ImagePreviewWindow(contentRect: NSRect(x: 80, y: 90, width: 600, height: 500),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let fullImage = try makeSyntheticPreviewImage(width: 640, height: 480)
    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: fullImage.pixelSize,
                                                        image: fullImage, quality: .reduced,
                                                        type: .embeddedRAW, geometryIsCompatible: true), status: .embedded)
    var developmentTriggers: [RAWDevelopmentTrigger] = []
    controller.peekRAWDevelopmentAction = { developmentTriggers.append($0) }
    let firstDown = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: 1, windowNumber: window.windowNumber, context: nil,
                                                  characters: "p", charactersIgnoringModifiers: "p",
                                                  isARepeat: false, keyCode: 35))
    window.keyDown(with: firstDown)
    #expect(controller.isPeekVisible)
    let repeatedDown = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                     timestamp: 2, windowNumber: window.windowNumber, context: nil,
                                                     characters: "p", charactersIgnoringModifiers: "p",
                                                     isARepeat: true, keyCode: 35))
    window.keyDown(with: repeatedDown)
    #expect(controller.isPeekVisible)
    let up = try #require(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [],
                                           timestamp: 3, windowNumber: window.windowNumber, context: nil,
                                           characters: "p", charactersIgnoringModifiers: "p",
                                           isARepeat: false, keyCode: 35))
    window.keyUp(with: up)
    #expect(!controller.isPeekVisible)
    #expect(developmentTriggers.isEmpty)
    controller.dismissPeek() // Simulated preview focus loss.
    #expect(!controller.isPeekVisible)
    window.keyDown(with: repeatedDown)
    #expect(!controller.isPeekVisible)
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

@Test func resizePolicyOnlyAcceptsChangedWindowSizeDuringWindowedLiveResize() {
    let start = NSSize(width: 800, height: 600)
    #expect(!PreviewResizePolicy.isActualUserResize(liveResizeStarted: false, isFullscreen: false,
                                                     startSize: start, currentSize: NSSize(width: 810, height: 610)))
    #expect(!PreviewResizePolicy.isActualUserResize(liveResizeStarted: true, isFullscreen: false,
                                                     startSize: start, currentSize: start))
    #expect(!PreviewResizePolicy.isActualUserResize(liveResizeStarted: true, isFullscreen: true,
                                                     startSize: start, currentSize: NSSize(width: 810, height: 610)))
    #expect(PreviewResizePolicy.isActualUserResize(liveResizeStarted: true, isFullscreen: false,
                                                    startSize: start, currentSize: NSSize(width: 810, height: 610)))
}

@Test func userResizeTransitionsNaturalFitToFitAndPreservesManualMagnification() {
    let image = NSSize(width: 400, height: 300)
    var state = ImageInspectionState()
    state.naturalFit(image: image, viewport: NSSize(width: 800, height: 600), backingScale: 1)
    #expect(state.mode == .naturalFit && state.magnification == 1)

    state.userInitiatedResize(image: image, viewport: NSSize(width: 1200, height: 900), backingScale: 1)
    #expect(state.mode == .fit)
    #expect(state.magnification == 3)

    state.userInitiatedResize(image: image, viewport: NSSize(width: 600, height: 450), backingScale: 1)
    #expect(state.mode == .fit)
    #expect(state.magnification == 1.5)

    state.setManual(1)
    state.userInitiatedResize(image: image, viewport: NSSize(width: 400, height: 300), backingScale: 1)
    #expect(state.mode == .manual)
    #expect(state.magnification == 1)

    state.setManual(2.25)
    state.userInitiatedResize(image: image, viewport: NSSize(width: 1600, height: 1200), backingScale: 1)
    #expect(state.mode == .manual)
    #expect(state.magnification == 2.25)
}

@Test @MainActor func resizeIntentBeforeImageDeliverySelectsFitAndUsesSourceGeometry() throws {
    _ = NSApplication.shared
    let reducedImage = try makeSyntheticPreviewImage(width: 100, height: 75)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 900, height: 700))
    controller.loadViewIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.userInitiatedWindowResize()
    #expect(controller.inspectionSnapshot.mode == .fit)

    controller.show(representation: ImageRepresentation(requestID: UUID(),
                                                         sourcePixelSize: NSSize(width: 400, height: 300),
                                                         image: reducedImage, quality: .reduced),
                    status: .upgrading, preservingInspection: true)
    let expected = expectedFitMagnification(source: NSSize(width: 400, height: 300),
                                            viewport: controller.viewportSize,
                                            backingScale: window.backingScaleFactor, allowUpscale: true)
    #expect(controller.inspectionSnapshot.mode == .fit)
    #expect(abs(controller.currentMagnification - expected) < 0.0001)
}

@Test func previewArrowCommandsSeparateNavigationAndFourWayPanning() {
    let none: NSEvent.ModifierFlags = []
    let option: NSEvent.ModifierFlags = [.option]
    #expect(PreviewArrowCommand.operation(keyCode: 123, modifiers: none) == .previousImage)
    #expect(PreviewArrowCommand.operation(keyCode: 126, modifiers: none) == .previousImage)
    #expect(PreviewArrowCommand.operation(keyCode: 124, modifiers: none) == .nextImage)
    #expect(PreviewArrowCommand.operation(keyCode: 125, modifiers: none) == .nextImage)
    #expect(PreviewArrowCommand.operation(keyCode: 123, modifiers: option) == .pan(dx: -1, dy: 0))
    #expect(PreviewArrowCommand.operation(keyCode: 124, modifiers: option) == .pan(dx: 1, dy: 0))
    #expect(PreviewArrowCommand.operation(keyCode: 126, modifiers: option) == .pan(dx: 0, dy: 1))
    #expect(PreviewArrowCommand.operation(keyCode: 125, modifiers: option) == .pan(dx: 0, dy: -1))
    for nativeFlag: NSEvent.ModifierFlags in [.numericPad, .function, [.numericPad, .function]] {
        #expect(PreviewArrowCommand.operation(keyCode: 123, modifiers: nativeFlag) == .previousImage)
        #expect(PreviewArrowCommand.operation(keyCode: 124, modifiers: nativeFlag) == .nextImage)
        #expect(PreviewArrowCommand.operation(keyCode: 123, modifiers: [.option, nativeFlag]) == .pan(dx: -1, dy: 0))
        #expect(PreviewArrowCommand.operation(keyCode: 124, modifiers: [.option, nativeFlag]) == .pan(dx: 1, dy: 0))
    }
    for modifiers: NSEvent.ModifierFlags in [[.command], [.shift], [.control], [.option, .shift], [.command, .option]] {
        for keyCode: UInt16 in [123, 124, 125, 126] {
            #expect(PreviewArrowCommand.operation(keyCode: keyCode, modifiers: modifiers) == nil)
        }
    }
}

@Test func keyboardPanRevealsRequestedDirectionAcrossViewOrientations() {
    let viewport = NSSize(width: 500, height: 300)
    for flipped in [false, true] {
        let left = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: -1, y: 0),
                                                            viewportSize: viewport, magnification: 2, flipped: flipped)
        let right = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: 1, y: 0),
                                                             viewportSize: viewport, magnification: 2, flipped: flipped)
        let up = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: 0, y: 1),
                                                          viewportSize: viewport, magnification: 2, flipped: flipped)
        let down = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: 0, y: -1),
                                                            viewportSize: viewport, magnification: 2, flipped: flipped)
        #expect(left.x < 0 && left.y == 0)
        #expect(right.x > 0 && right.y == 0)
        #expect(up.x == 0 && (flipped ? up.y < 0 : up.y > 0))
        #expect(down.x == 0 && (flipped ? down.y > 0 : down.y < 0))
    }
}

@Test func freePanningSupportsSmallerEqualAndLargerImagesWithReversibleFractionalSteps() {
    let viewport = NSSize(width: 100, height: 80)
    for magnification: CGFloat in [0.5, 1.25] {
        for imageSize in [NSSize(width: 60, height: 40),
                          NSSize(width: 100, height: 80),
                          NSSize(width: 260, height: 180)] {
            var inspection = ImageInspectionState()
            inspection.select(.manual, magnification: magnification)
            let documentSize = inspection.documentSize(image: imageSize, viewport: viewport, backingScale: 1)
            let documentViewport = NSSize(width: viewport.width / magnification,
                                          height: viewport.height / magnification)
            let imageDocumentSize = imageSize
            let centeredOrigin = NSPoint(x: imageDocumentSize.width / 2,
                                         y: imageDocumentSize.height / 2)
            let right = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: 0.1, y: 0),
                                                                 viewportSize: viewport,
                                                                 magnification: magnification, flipped: false)
            let left = PreviewViewportGeometry.keyboardPanDelta(contentDirection: NSPoint(x: -0.1, y: 0),
                                                                viewportSize: viewport,
                                                                magnification: magnification, flipped: false)
            let movedRight = PreviewViewportGeometry.clampedScrollOrigin(
                NSPoint(x: centeredOrigin.x + right.x, y: centeredOrigin.y),
                documentSize: documentSize, viewportSize: documentViewport)
            let reversed = PreviewViewportGeometry.clampedScrollOrigin(
                NSPoint(x: movedRight.x + left.x, y: movedRight.y),
                documentSize: documentSize, viewportSize: documentViewport)

            #expect(documentSize == NSSize(width: imageSize.width + documentViewport.width,
                                           height: imageSize.height + documentViewport.height))
            #expect(movedRight.x > centeredOrigin.x)
            #expect(abs(reversed.x - centeredOrigin.x) < 0.001)

            let maximumOrigin = PreviewViewportGeometry.clampedScrollOrigin(
                NSPoint(x: CGFloat.greatestFiniteMagnitude, y: CGFloat.greatestFiniteMagnitude),
                documentSize: documentSize, viewportSize: documentViewport)
            #expect(maximumOrigin == NSPoint(x: imageDocumentSize.width, y: imageDocumentSize.height))
            let blockedStep = PreviewViewportGeometry.clampedScrollOrigin(
                NSPoint(x: maximumOrigin.x + right.x, y: maximumOrigin.y),
                documentSize: documentSize, viewportSize: documentViewport)
            let reversedFromBoundary = PreviewViewportGeometry.clampedScrollOrigin(
                NSPoint(x: blockedStep.x + left.x, y: blockedStep.y),
                documentSize: documentSize, viewportSize: documentViewport)
            #expect(blockedStep == maximumOrigin)
            #expect(reversedFromBoundary.x < maximumOrigin.x)
            let imageFrame = NSRect(x: documentViewport.width / 2, y: documentViewport.height / 2,
                                    width: imageSize.width, height: imageSize.height)
            #expect(min(imageFrame.maxX, maximumOrigin.x + documentViewport.width) > max(imageFrame.minX, maximumOrigin.x))
            #expect(min(imageFrame.maxY, maximumOrigin.y + documentViewport.height) > max(imageFrame.minY, maximumOrigin.y))
        }
    }
}

@Test func magnificationCanvasChangesPreservePannedSourceAnchor() {
    let imagePixels = NSSize(width: 1600, height: 1200)
    let backingScale: CGFloat = 2
    let viewport = NSSize(width: 500, height: 400)
    let imageSize = NSSize(width: imagePixels.width / backingScale,
                           height: imagePixels.height / backingScale)
    let pointerInViewport = NSPoint(x: 95, y: 70)

    for (oldMagnification, newMagnification) in [(CGFloat(1.25), CGFloat(0.8)),
                                                  (CGFloat(0.8), CGFloat(1.7)),
                                                  (CGFloat(1.7), CGFloat(1.25))] {
        var oldInspection = ImageInspectionState()
        oldInspection.setManual(oldMagnification)
        let oldDocument = oldInspection.documentSize(image: imagePixels, viewport: viewport,
                                                     backingScale: backingScale)
        let oldImageFrame = NSRect(x: (oldDocument.width - imageSize.width) / 2,
                                   y: (oldDocument.height - imageSize.height) / 2,
                                   width: imageSize.width, height: imageSize.height)
        let pannedOrigin = NSPoint(x: imageSize.width * 0.65, y: imageSize.height * 0.6)
        let currentDocumentPoint = NSPoint(x: pannedOrigin.x + pointerInViewport.x / oldMagnification,
                                           y: pannedOrigin.y + pointerInViewport.y / oldMagnification)
        let sourceAnchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: currentDocumentPoint,
                                                                imageFrame: oldImageFrame)

        var newInspection = ImageInspectionState()
        newInspection.setManual(newMagnification)
        let newDocument = newInspection.documentSize(image: imagePixels, viewport: viewport,
                                                     backingScale: backingScale)
        let newImageFrame = NSRect(x: (newDocument.width - imageSize.width) / 2,
                                   y: (newDocument.height - imageSize.height) / 2,
                                   width: imageSize.width, height: imageSize.height)
        let newViewportInDocument = NSSize(width: viewport.width / newMagnification,
                                           height: viewport.height / newMagnification)
        let nativeOrigin = NSPoint(x: currentDocumentPoint.x - pointerInViewport.x / newMagnification,
                                   y: currentDocumentPoint.y - pointerInViewport.y / newMagnification)
        let newOrigin = PreviewViewportGeometry.scrollOriginPreserving(
            sourceAnchor: sourceAnchor, imageFrame: newImageFrame,
            currentDocumentPoint: currentDocumentPoint, currentOrigin: nativeOrigin,
            documentSize: newDocument, viewportSize: newViewportInDocument)
        let pointAfterResize = NSPoint(x: newOrigin.x + pointerInViewport.x / newMagnification,
                                       y: newOrigin.y + pointerInViewport.y / newMagnification)
        let anchorAfterResize = PreviewViewportGeometry.sourceAnchor(pointInDocument: pointAfterResize,
                                                                     imageFrame: newImageFrame)

        #expect(abs(anchorAfterResize.x - sourceAnchor.x) < 0.0001)
        #expect(abs(anchorAfterResize.y - sourceAnchor.y) < 0.0001)
        #expect(newOrigin.x >= 0 && newOrigin.x <= newDocument.width - newViewportInDocument.width)
        #expect(newOrigin.y >= 0 && newOrigin.y <= newDocument.height - newViewportInDocument.height)
    }
}

@Test @MainActor func keyboardZoomKeepsTheInspectedSourceAnchorAfterFreePanning() throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 1600, height: 1200)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 500, height: 400))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(image: image)

    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.pan(dx: 1, dy: 1))
    let inspectedAnchor = try #require(controller.currentSourceAnchorAtViewportCenter)
    #expect(controller.handle(keyCode: 126, command: true))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - inspectedAnchor.x) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - inspectedAnchor.y) < 0.001)
    #expect(controller.handle(keyCode: 125, command: true))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - inspectedAnchor.x) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - inspectedAnchor.y) < 0.001)
}

@Test @MainActor func nativeMagnificationCallbackPreservesGestureSourceAnchorAfterCanvasResizing() throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 1600, height: 1200)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 500, height: 400))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(image: image)
    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.pan(dx: 1, dy: 1))

    let scrollView = try #require(controller.view.subviews.compactMap { $0 as? NSScrollView }.first)
    let clip = scrollView.contentView
    let gesturePoint = NSPoint(x: clip.bounds.midX + 30, y: clip.bounds.midY + 20)
    let gesturePointInWindow = clip.convert(gesturePoint, to: nil)
    scrollView.magnification = controller.currentMagnification * 1.25
    let documentPoint = try #require(scrollView.documentView).convert(gesturePointInWindow, from: nil)
    let inspectedAnchor = PreviewViewportGeometry.sourceAnchor(pointInDocument: documentPoint,
                                                               imageFrame: controller.currentDisplayedImageFrame)

    controller.nativeMagnificationChanged(scrollView.magnification, anchorInWindow: gesturePointInWindow)
    let pointAfterResize = try #require(scrollView.documentView).convert(gesturePointInWindow, from: nil)
    let anchorAfterResize = PreviewViewportGeometry.sourceAnchor(pointInDocument: pointAfterResize,
                                                                 imageFrame: controller.currentDisplayedImageFrame)
    #expect(abs(anchorAfterResize.x - inspectedAnchor.x) < 0.001)
    #expect(abs(anchorAfterResize.y - inspectedAnchor.y) < 0.001)
}

@Test @MainActor func freePanningWorksForViewportSizedImageAndFitCommandsRecenter() throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 400, height: 300)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 400, height: 300))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(image: image)

    let originalMode = controller.inspectionSnapshot.mode
    let originalMagnification = controller.currentMagnification
    let originalAnchor = controller.currentSourceAnchorAtViewportCenter!
    #expect(controller.pan(dx: 1, dy: 1))
    #expect(controller.currentSourceAnchorAtViewportCenter!.x > originalAnchor.x)
    #expect(controller.currentSourceAnchorAtViewportCenter!.y > originalAnchor.y)
    #expect(controller.inspectionSnapshot.mode == originalMode)
    #expect(controller.currentMagnification == originalMagnification)
    #expect(controller.pan(dx: -1, dy: -1))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - originalAnchor.x) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - originalAnchor.y) < 0.001)

    #expect(controller.pan(dx: 1, dy: 0))
    #expect(controller.handle(keyCode: 18, command: true))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) < 0.001)
    #expect(controller.pan(dx: 1, dy: 0))
    #expect(controller.handle(keyCode: 29, command: true))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) < 0.001)
    #expect(controller.pan(dx: 1, dy: 0))
    #expect(controller.handle(keyCode: 19, command: true))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) < 0.001)
}

@Test @MainActor func manualResizePreservesInspectedAnchorWhileNaturalFitResizeCentresImage() throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 3000, height: 2000)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 700, height: 500))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(image: image)

    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.pan(dx: 1, dy: 1))
    let manualAnchor = controller.currentSourceAnchorAtViewportCenter!
    #expect(manualAnchor.x > 0.5)
    #expect(manualAnchor.y > 0.5)
    window.setContentSize(NSSize(width: 900, height: 650))
    window.contentView?.layoutSubtreeIfNeeded()
    controller.userInitiatedWindowResize(preservingSourceAnchor: manualAnchor)
    #expect(controller.inspectionSnapshot.mode == .manual)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - manualAnchor.x) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - manualAnchor.y) < 0.001)

    controller.activateNaturalFit()
    #expect(controller.pan(dx: 1, dy: 1))
    window.setContentSize(NSSize(width: 800, height: 600))
    window.contentView?.layoutSubtreeIfNeeded()
    controller.userInitiatedWindowResize()
    #expect(controller.inspectionSnapshot.mode == .fit)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) < 0.001)
}

@Test @MainActor func previewWindowRoutesArrowKeysWithoutModifiedNavigationFallback() {
    _ = NSApplication.shared
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    var navigations: [PreviewImageNavigationDirection] = []
    window.navigateAction = { navigations.append($0) }
    func send(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                     timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                     characters: "", charactersIgnoringModifiers: "",
                                     isARepeat: false, keyCode: keyCode)!
        window.keyDown(with: event)
    }

    send(123)
    send(126)
    send(124)
    send(125)
    #expect(navigations == [.previous, .previous, .next, .next])

    navigations.removeAll()
    for keyCode: UInt16 in [123, 124, 125, 126] { send(keyCode, modifiers: [.option]) }
    for keyCode: UInt16 in [123, 124, 125, 126] { send(keyCode, modifiers: [.shift]) }
    #expect(navigations.isEmpty)
}

@Test @MainActor func regularPreviewWindowHandlesCommandWAndPreviewMenuRouting() {
    _ = NSApplication.shared
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    #expect(window.canBecomeKey)
    #expect(window.canBecomeMain)
    #expect(window.level == .normal)
    #expect(ImagePreviewWindow.previewCollectionBehavior.contains(.fullScreenPrimary))

    var dismissalCount = 0
    window.dismissAction = { dismissalCount += 1 }
    let commandW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                    characters: "w", charactersIgnoringModifiers: "w",
                                    isARepeat: false, keyCode: 13)!
    window.keyDown(with: commandW)
    #expect(dismissalCount == 1)

    let previousMainMenu = NSApp.mainMenu
    let previousWindowsMenu = NSApp.windowsMenu
    defer {
        NSApp.mainMenu = previousMainMenu
        NSApp.windowsMenu = previousWindowsMenu
    }
    AppDelegate().installMenus()
    let previewMenu = NSApp.mainMenu?.item(withTitle: "Preview")?.submenu
    #expect(previewMenu?.item(withTitle: "Toggle Fullscreen")?.action == #selector(ImagePreviewWindow.togglePreviewFullscreen(_:)))
    #expect(previewMenu?.item(withTitle: "Fit to Viewport")?.action == #selector(ImagePreviewWindow.previewFit(_:)))
    let closeItem = NSApp.windowsMenu?.item(withTitle: "Close")
    #expect(closeItem?.action == #selector(NSWindow.performClose(_:)))
    #expect(closeItem?.keyEquivalent == "w")
    #expect(closeItem?.keyEquivalentModifierMask == .command)
}

@Test func previewImageNavigationSkipsUnsupportedItemsAndStopsAtFolderEdges() throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("01.jpg")
    let text = root.appendingPathComponent("02.txt")
    let second = root.appendingPathComponent("03.png")
    let third = root.appendingPathComponent("04.jpeg")
    let raw = root.appendingPathComponent("05.RaF")
    try makePreviewImage(at: first, type: .jpeg, width: 10, height: 10)
    try Data("text".utf8).write(to: text)
    try makePreviewImage(at: second, type: .png, width: 10, height: 10)
    try makePreviewImage(at: third, type: .jpeg, width: 10, height: 10)
    try Data("synthetic RAW candidate".utf8).write(to: raw)
    let items = [first, text, second, third, raw].map { url in
        FileItem(url: url, displayName: url.lastPathComponent, kind: .regularFile,
                 fileSize: nil, modificationDate: nil, isHidden: false,
                 isSymbolicLink: false, isBrowsableDirectory: false)
    }

    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: first, direction: .next) == second)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: second, direction: .previous) == first)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: second, direction: .next) == third)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: third, direction: .next) == raw)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: raw, direction: .previous) == third)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: first, direction: .previous) == nil)
    #expect(PreviewImageNavigation.adjacentImage(in: items, currentURL: raw, direction: .next) == nil)
}

@Test func generalPreviewSelectionUsesImageRendererOnlyForRecognisedImages() {
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/photo.JPG")) == .image)
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/negative.NEF")) == .image)
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/notes.pdf")) == .quickLook)
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/source.swift")) == .quickLook)
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/recording.mov")) == .quickLook)
}

@Test func generalPreviewNavigationKeepsSortedMixedFilesAndExcludesDirectoriesAndPackages() {
    let root = URL(fileURLWithPath: "/tmp/leid-mixed-preview")
    let urls = ["01.raf", "02.jpg", "03.pdf", "04.mov", "05.txt", "06-folder", "07.package"]
        .map(root.appendingPathComponent)
    let items = [
        FileItem(url: urls[0], displayName: urls[0].lastPathComponent, kind: .regularFile, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false),
        FileItem(url: urls[1], displayName: urls[1].lastPathComponent, kind: .regularFile, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false),
        FileItem(url: urls[2], displayName: urls[2].lastPathComponent, kind: .regularFile, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false),
        FileItem(url: urls[3], displayName: urls[3].lastPathComponent, kind: .regularFile, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false),
        FileItem(url: urls[4], displayName: urls[4].lastPathComponent, kind: .regularFile, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false),
        FileItem(url: urls[5], displayName: urls[5].lastPathComponent, kind: .directory, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: true),
        FileItem(url: urls[6], displayName: urls[6].lastPathComponent, kind: .package, fileSize: nil,
                 modificationDate: nil, isHidden: false, isSymbolicLink: false, isBrowsableDirectory: false)
    ]

    #expect(PreviewResourcePolicy.eligibleItems(in: items).map(\.url) == Array(urls.prefix(5)))
    #expect(PreviewResourcePolicy.adjacentResource(in: items, currentURL: urls[1], direction: .next) == urls[2])
    #expect(PreviewResourcePolicy.adjacentResource(in: items, currentURL: urls[0], direction: .previous) == nil)
    #expect(PreviewResourcePolicy.adjacentResource(in: items, currentURL: urls[4], direction: .next) == nil)
}

@Test @MainActor func quickLookRendererReplacesAndReleasesNativePreviewItems() throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("first.txt")
    let second = root.appendingPathComponent("second.md")
    try Data("first Quick Look candidate".utf8).write(to: first)
    try Data("second Quick Look candidate".utf8).write(to: second)

    let renderer = QuickLookPreviewRenderer()
    #expect(renderer.isAvailable)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 70, y: 80, width: 720, height: 520),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let imageController = ImagePreviewContentController()
    window.contentViewController = imageController
    imageController.show(image: try makeSyntheticPreviewImage(width: 80, height: 60))
    imageController.performCommand(.oneToOne)
    let retainedInspection = imageController.inspectionSnapshot
    #expect(retainedInspection.mode == .manual)

    window.contentViewController = renderer
    imageController.showLoading(preservingInspection: true)
    window.contentView?.layoutSubtreeIfNeeded()
    let initialFrame = window.frame
    #expect(renderer.activate(url: first))
    #expect(renderer.currentURL == first)
    #expect(renderer.activate(url: second))
    #expect(renderer.currentURL == second)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == initialFrame)
    renderer.deactivate()
    #expect(renderer.currentURL == nil)
    window.contentViewController = imageController
    #expect(imageController.inspectionSnapshot == retainedInspection)
    #expect(imageController.currentRepresentationType == nil)
    renderer.dispose()
    #expect(renderer.isDisposed)
    #expect(!renderer.activate(url: first))
    renderer.dispose()
    window.close()
}

@Test @MainActor func commonPreviewCommandsPrecedeNativeQuickLookKeyHandling() throws {
    _ = NSApplication.shared
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let document = root.appendingPathComponent("document.txt")
    try Data("native keyboard routing".utf8).write(to: document)

    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                                    styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let renderer = QuickLookPreviewRenderer()
    defer { renderer.dispose() }
    window.contentViewController = renderer
    #expect(renderer.activate(url: document))
    var commonCommandCount = 0
    window.commonKeyDown = { event in
        guard event.keyCode == 13 else { return false }
        commonCommandCount += 1
        return true
    }
    let commandW = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command],
                                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                    characters: "w", charactersIgnoringModifiers: "w",
                                    isARepeat: false, keyCode: 13)!
    window.sendEvent(commandW)
    #expect(commonCommandCount == 1)
}

@Test @MainActor func productionFullscreenQuickLookRoundTripKeepsFullscreenInspectionAndWindowedRestorationIndependent() async throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 120, height: 80)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 120, height: 80)) },
        decode: { _, _ in image }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let session = ImagePreviewController(owner: BrowserViewController(), coordinator: coordinator)
    defer { session.dismiss() }

    let documentRoot = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: documentRoot) }
    let document = documentRoot.appendingPathComponent("fullscreen-transition.pdf")
    try Data("Quick Look fullscreen transition".utf8).write(to: document)

    session.present(url: URL(fileURLWithPath: "/tmp/fullscreen-transition.png"))
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    await waitForInitialPresentation(of: session)
    #expect(session.inspectionSnapshot.mode == .naturalFit)
    let windowedNaturalFit = session.inspectionSnapshot

    session.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification,
                                                    object: session.previewWindow))
    session.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification,
                                                   object: session.previewWindow))
    try await Task.sleep(for: .milliseconds(5))
    #expect(session.inspectionSnapshot.mode == .fit)

    session.present(url: document, preservingInspection: true)
    #expect(session.rendererKind == .quickLook)
    session.present(url: URL(fileURLWithPath: "/tmp/fullscreen-transition-next.png"), preservingInspection: true)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    #expect(session.rendererKind == .image)
    #expect(session.inspectionSnapshot.mode == .fit)

    session.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification,
                                                   object: session.previewWindow))
    session.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification,
                                                  object: session.previewWindow))
    #expect(session.inspectionSnapshot.mode == .naturalFit)
    #expect(session.inspectionSnapshot == windowedNaturalFit)
}

@Test @MainActor func productionImageSessionCentresItsProvisionalFrameBeforeMetadataAndPresentsAdaptively() async throws {
    _ = NSApplication.shared
    let geometryGate = DecodeTestGate()
    let image = try makeSyntheticPreviewImage(width: 120, height: 80)
    let backend = ImageLoadingBackend(
        geometry: { _ in
            geometryGate.blockUntilReleased()
            return PreviewImageGeometry(pixelSize: NSSize(width: 120, height: 80))
        },
        decode: { _, _ in image }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let session = ImagePreviewController(owner: BrowserViewController(), coordinator: coordinator)
    defer { session.dismiss() }

    session.present(url: URL(fileURLWithPath: "/tmp/provisional-session.png"))
    await geometryGate.waitUntilStarted()
    let provisionalFrame = session.previewWindow.frame
    if let visibleFrame = NSScreen.main?.visibleFrame {
        let expected = PreviewWindowPlacement.initialOuterFrame(within: visibleFrame)
        #expect(abs(provisionalFrame.minX - expected.minX) <= 1)
        #expect(abs(provisionalFrame.minY - expected.minY) <= 1)
        #expect(abs(provisionalFrame.width - expected.width) <= 1)
        #expect(abs(provisionalFrame.height - expected.height) <= 1)
    }

    geometryGate.release()
    await coordinator.waitUntilIdle()
    #expect(session.previewWindow.isVisible)
    #expect(session.rendererKind == .image)
    if let screen = NSScreen.main {
        let expected = PreviewAdaptiveSizing.frame(imagePixelSize: NSSize(width: 120, height: 80),
                                                   backingScale: screen.backingScaleFactor,
                                                   visibleFrame: screen.visibleFrame)
        let finalFrame = session.previewWindow.frame
        let isAdaptiveFrame = abs(finalFrame.width - expected.width) <= 1 &&
            abs(finalFrame.height - expected.height) <= 1
        let isFrozenProvisionalFrame = abs(finalFrame.width - provisionalFrame.width) <= 1 &&
            abs(finalFrame.height - provisionalFrame.height) <= 1
        #expect(isAdaptiveFrame || isFrozenProvisionalFrame)
    }
}

@Test @MainActor func productionSessionPreservesNaturalFitAndManualMagnificationAcrossQuickLookFullscreenTransitions() async throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 120, height: 80)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 120, height: 80)) },
        decode: { _, _ in image }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let owner = BrowserViewController()
    let session = ImagePreviewController(owner: owner, coordinator: coordinator)
    defer { session.dismiss() }
    let firstImage = URL(fileURLWithPath: "/tmp/session-first.png")
    let secondImage = URL(fileURLWithPath: "/tmp/session-second.png")
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let document = root.appendingPathComponent("session.pdf")
    try Data("Quick Look session resource".utf8).write(to: document)

    session.present(url: firstImage)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    await waitForInitialPresentation(of: session)
    #expect(session.inspectionSnapshot.mode == .naturalFit)
    session.present(url: document, preservingInspection: true)
    #expect(session.rendererKind == .quickLook)

    session.windowWillStartLiveResize(Notification(name: NSWindow.willStartLiveResizeNotification,
                                                    object: session.previewWindow))
    session.previewWindow.setContentSize(NSSize(width: 780, height: 610))
    session.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: session.previewWindow))
    #expect(session.inspectionSnapshot.mode == .naturalFit)

    session.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification,
                                                    object: session.previewWindow))
    session.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification,
                                                   object: session.previewWindow))
    session.present(url: secondImage, preservingInspection: true)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    #expect(session.rendererKind == .image)
    #expect(session.inspectionSnapshot.mode == .naturalFit)

    let imageController = try #require(session.previewWindow.contentViewController as? ImagePreviewContentController)
    imageController.performCommand(.oneToOne)
    #expect(imageController.handle(keyCode: 126, modifiers: [.command], characters: "", unmodifiedCharacters: ""))
    let manualSnapshot = session.inspectionSnapshot
    #expect(manualSnapshot.mode == .manual)

    session.present(url: document, preservingInspection: true)
    session.present(url: secondImage, preservingInspection: true)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    #expect(session.inspectionSnapshot == manualSnapshot)
}

@MainActor
private func waitForInitialPresentation(of session: ImagePreviewController) async {
    for _ in 0..<100 where session.isInitialPresentationPending {
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@MainActor
private func waitForImageRepresentation(in session: ImagePreviewController) async {
    for _ in 0..<100 where (session.previewWindow.contentViewController as? ImagePreviewContentController)?.currentRepresentationQuality == nil {
        try? await Task.sleep(for: .milliseconds(1))
    }
}

@Test @MainActor func productionFullscreenProgressiveUpgradePreservesPeekMagnificationAndInspectedPosition() async throws {
    _ = NSApplication.shared
    let fullDecodeGate = DecodeTestGate()
    let reduced = try makeSyntheticPreviewImage(width: 1000, height: 750)
    let full = try makeSyntheticPreviewImage(width: 1600, height: 1200)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 4000, height: 3000)) },
        decode: { _, quality in
            if quality == .full { fullDecodeGate.blockUntilReleased(); return full }
            return reduced
        }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let session = ImagePreviewController(owner: BrowserViewController(), coordinator: coordinator)
    defer { fullDecodeGate.release(); session.dismiss() }
    session.present(url: URL(fileURLWithPath: "/tmp/progressive-session.png"))
    await fullDecodeGate.waitUntilStarted()
    let imageController = try #require(session.previewWindow.contentViewController as? ImagePreviewContentController)
    #expect(imageController.currentRepresentationQuality == .reduced)

    session.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification,
                                                    object: session.previewWindow))
    session.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification,
                                                   object: session.previewWindow))
    try await Task.sleep(for: .milliseconds(5))
    imageController.performCommand(.oneToOne)
    #expect(imageController.handle(keyCode: 124, modifiers: [.option], characters: "", unmodifiedCharacters: ""))
    #expect(imageController.pressPeek(isRepeat: false, pointerInWindow: NSPoint(x: 200, y: 180)))
    let magnification = imageController.currentMagnification
    let inspectedAnchor = imageController.currentSourceAnchorAtViewportCenter
    let frame = session.previewWindow.frame

    fullDecodeGate.release()
    await coordinator.waitUntilIdle()
    #expect(imageController.currentRepresentationQuality == .full)
    #expect(imageController.isPeekVisible)
    #expect(imageController.currentMagnification == magnification)
    #expect(session.inspectionSnapshot.mode == .manual)
    #expect(session.previewWindow.frame == frame)
    #expect(abs(imageController.currentSourceAnchorAtViewportCenter!.x - inspectedAnchor!.x) < 0.001)
    #expect(abs(imageController.currentSourceAnchorAtViewportCenter!.y - inspectedAnchor!.y) < 0.001)
}

@Test @MainActor func productionImageSessionDisposesInactiveQuickLookViewExactlyOnSessionClose() async throws {
    _ = NSApplication.shared
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let document = root.appendingPathComponent("quicklook.txt")
    try Data("Quick Look lifecycle".utf8).write(to: document)
    let image = try makeSyntheticPreviewImage(width: 100, height: 80)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 100, height: 80)) },
        decode: { _, _ in image }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let session = ImagePreviewController(owner: BrowserViewController(), coordinator: coordinator)

    session.present(url: document)
    #expect(session.rendererKind == .quickLook)
    session.present(url: URL(fileURLWithPath: "/tmp/disposal-session.png"), preservingInspection: true)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    #expect(session.rendererKind == .image)
    #expect(!session.isQuickLookRendererDisposed)

    session.present(url: document, preservingInspection: true)
    #expect(session.rendererKind == .quickLook)
    session.present(url: URL(fileURLWithPath: "/tmp/disposal-session-again.png"), preservingInspection: true)
    await coordinator.waitUntilIdle()
    await waitForImageRepresentation(in: session)
    #expect(session.rendererKind == .image)

    session.dismiss()
    #expect(session.isQuickLookRendererDisposed)
    session.dismiss()
    #expect(session.isQuickLookRendererDisposed)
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

@Test func progressiveRepresentationsKeepSourceGeometryAndAvoidUpscaling() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let large = root.appendingPathComponent("large.png")
    let small = root.appendingPathComponent("small.png")
    try makePreviewImage(at: large, type: .png, width: 3000, height: 1500)
    try makePreviewImage(at: small, type: .png, width: 900, height: 450)

    let sourceGeometry = try await Task.detached { try ImageLoader.geometry(large) }.value
    let reduced = try await Task.detached { try ImageLoader.decode(large, quality: .reduced) }.value
    let full = try await Task.detached { try ImageLoader.decode(large, quality: .full) }.value
    let smallReduced = try await Task.detached { try ImageLoader.decode(small, quality: .reduced) }.value

    #expect(sourceGeometry.pixelSize == NSSize(width: 3000, height: 1500))
    #expect(max(reduced.cgImage.width, reduced.cgImage.height) <= ImageLoadingPolicy.maximumInitialDimension)
    #expect(full.pixelSize == sourceGeometry.pixelSize)
    #expect(smallReduced.pixelSize == NSSize(width: 900, height: 450))
    var inspection = ImageInspectionState()
    inspection.fit(image: sourceGeometry.pixelSize, viewport: NSSize(width: 900, height: 600), backingScale: 2)
    let beforeUpgrade = inspection.magnification
    inspection.imageDidLoad(image: sourceGeometry.pixelSize, viewport: NSSize(width: 900, height: 600),
                            backingScale: 2, preservingManualMagnification: true)
    #expect(inspection.magnification == beforeUpgrade)
}

@Test func imageMemoryEstimatesAreOverflowSafeAndRespectAggregateBudget() {
    #expect(ImageLoadingPolicy.estimatedBytes(width: 0, height: 10) == nil)
    #expect(ImageLoadingPolicy.estimatedBytes(width: UInt64.max, height: 2) == nil)
    #expect(ImageLoadingPolicy.estimatedBytes(width: 10_000, height: 10_000) == 400_000_000)
    #expect(ImageLoadingPolicy.permitsFullResolution(sourceSize: NSSize(width: 10_000, height: 10_000), retainedBytes: 16_000_000))
    #expect(!ImageLoadingPolicy.permitsFullResolution(sourceSize: NSSize(width: 11_000, height: 11_000), retainedBytes: 60_000_000))
    #expect(!ImageLoadingPolicy.permitsFullResolution(sourceSize: NSSize(width: 20_000, height: 20_000)))
}

@Test func representativeLargeImageProgressiveDecodeMeasurements() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("representative-6000x4000.jpg")
    try makePreviewImage(at: url, type: .jpeg, width: 6000, height: 4000)
    let clock = ContinuousClock()
    let initialStart = clock.now
    let initial = try await Task.detached { try ImageLoader.decode(url, quality: .reduced) }.value
    let initialMilliseconds = elapsedMilliseconds(from: initialStart, to: clock.now)
    let fullStart = clock.now
    let full = try await Task.detached { try ImageLoader.decode(url, quality: .full) }.value
    let fullMilliseconds = elapsedMilliseconds(from: fullStart, to: clock.now)
    let initialBytes = initial.estimatedDecodedBytes ?? 0
    let fullBytes = full.estimatedDecodedBytes ?? 0
    print("M2.3 PERF JPEG 6000x4000 reduced=\(initialMilliseconds)ms full=\(fullMilliseconds)ms initialBytes=\(initialBytes) fullBytes=\(fullBytes)")
    #expect(max(initial.cgImage.width, initial.cgImage.height) <= ImageLoadingPolicy.maximumInitialDimension)
    #expect(full.pixelSize == NSSize(width: 6000, height: 4000))
    #expect(fullBytes > initialBytes)
}

@Test func rapidPreviewRequestsPrioritizeLatestResourceAndMeasureReadiness() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.jpg")
    try makePreviewImage(at: source, type: .jpeg, width: 6000, height: 4000)
    let urls = (0..<5).map { root.appendingPathComponent("navigation-\($0).jpg") }
    for url in urls { try FileManager.default.copyItem(at: source, to: url) }

    let coordinator = ImageLoadingCoordinator()
    let events = LoadingEventProbe()
    let requestIDs = urls.map { _ in UUID() }
    for (index, pair) in zip(urls.dropLast(), requestIDs.dropLast()).enumerated() {
        let (url, id) = pair
        await coordinator.submit(id: id, sequence: UInt64(index + 1), url: url) { resultID, event in
            events.record(resultID: resultID, event: event)
        }
    }
    let clock = ContinuousClock()
    let latestStart = clock.now
    await coordinator.submit(id: requestIDs.last!, sequence: UInt64(urls.count), url: urls.last!) { resultID, event in
        events.record(resultID: resultID, event: event)
    }
    await events.waitForRepresentation(for: requestIDs.last!)
    let readinessMilliseconds = elapsedMilliseconds(from: latestStart, to: clock.now)
    await coordinator.waitUntilIdle()
    let snapshot = await coordinator.snapshot()
    print("M2.3 PERF rapid_requests=5 latest_initial_ready=\(readinessMilliseconds)ms peak_decode_concurrency=\(snapshot.peakDecodeCount)")
    #expect(snapshot.peakDecodeCount == 1)
    #expect(events.snapshot().contains { $0.0 == requestIDs.last! && isAnyRepresentation($0.1) })
}

private func elapsedMilliseconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> Int {
    let components = start.duration(to: end).components
    return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
}

@Test func imageLoaderAppliesOrientationAndRetainsPNGAlpha() async throws {
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let oriented = root.appendingPathComponent("oriented.jpg")
    let transparent = root.appendingPathComponent("transparent.png")
    try makePreviewImage(at: oriented, type: .jpeg, width: 60, height: 40, orientation: 6)
    try makePreviewImage(at: transparent, type: .png, width: 20, height: 30)
    let orientedImage = try await Task.detached { try ImageLoader.load(oriented) }.value
    let reducedOrientedImage = try await Task.detached { try ImageLoader.decode(oriented, quality: .reduced) }.value
    let transparentImage = try await Task.detached { try ImageLoader.load(transparent) }.value
    #expect(orientedImage.pixelSize == NSSize(width: 40, height: 60))
    #expect(reducedOrientedImage.pixelSize == NSSize(width: 40, height: 60))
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

@Test @MainActor func initialPresentationBudgetCompletesOnceForMetadataFallbackDismissalAndSupersession() {
    #expect(PreviewInitialSizingState.presentationBudget == .milliseconds(75))
    let start = ContinuousClock.now
    var state = PreviewInitialSizingState()
    let fast = UUID()
    state.begin(requestID: fast, at: start)
    #expect(state.isPresentationPending)
    #expect(state.canApplyAdaptiveFrame(requestID: fast, at: start.advanced(by: .milliseconds(74))))
    #expect(!state.canApplyAdaptiveFrame(requestID: fast, at: start.advanced(by: .milliseconds(75))))
    let fastCompletion = state.complete(requestID: fast)
    #expect(fastCompletion)
    #expect(!state.isPresentationPending)
    #expect(!state.canApply(requestID: fast))
    let duplicateFastCompletion = state.complete(requestID: fast)
    #expect(!duplicateFastCompletion)

    let timeout = UUID()
    state.begin(requestID: timeout)
    let timeoutFallback = state.complete(requestID: timeout)
    #expect(timeoutFallback)
    #expect(!state.canApply(requestID: timeout))

    let failed = UUID()
    state.begin(requestID: failed)
    let failedFallback = state.complete(requestID: failed)
    let duplicateFailureFallback = state.complete(requestID: failed)
    #expect(failedFallback)
    #expect(!duplicateFailureFallback)

    let dismissed = UUID()
    state.begin(requestID: dismissed)
    state.invalidate()
    #expect(!state.isPresentationPending)
    let dismissedCompletion = state.complete(requestID: dismissed)
    #expect(!dismissedCompletion)

    let obsolete = UUID()
    let current = UUID()
    state.begin(requestID: obsolete)
    state.begin(requestID: current)
    let obsoleteCompletion = state.complete(requestID: obsolete)
    let currentCompletion = state.complete(requestID: current)
    #expect(!obsoleteCompletion)
    #expect(currentCompletion)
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

@Test func progressiveViewportAndBackingScaleChangesUseSourceDimensions() {
    let sourceSize = NSSize(width: 6000, height: 4000)
    let reducedRepresentationSize = NSSize(width: 2048, height: 1365)
    var state = ImageInspectionState()
    state.fit(image: sourceSize, viewport: NSSize(width: 900, height: 600), backingScale: 1)
    #expect(abs(state.magnification - 0.15) < 0.0001)
    let incorrectRepresentationFit = min(900 / reducedRepresentationSize.width,
                                        600 / reducedRepresentationSize.height)
    #expect(abs(state.magnification - incorrectRepresentationFit) > 0.1)
    state.viewportChanged(image: sourceSize, viewport: NSSize(width: 900, height: 600), backingScale: 2)
    #expect(abs(state.magnification - 0.3) < 0.0001)
    #expect(state.presentationSize(image: sourceSize, backingScale: 2) == NSSize(width: 900, height: 600))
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
    let cleanSuiteName = "LeidCleanSortTests-\(UUID().uuidString)"
    let cleanDefaults = UserDefaults(suiteName: cleanSuiteName)!
    defer { cleanDefaults.removePersistentDomain(forName: cleanSuiteName) }
    #expect(SortPreferenceStore(defaults: cleanDefaults).load() == BrowserSortPreference(column: .name, ascending: true))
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
    #expect(state.documentSize(image: NSSize(width: 6000, height: 4000), viewport: NSSize(width: 900, height: 600), backingScale: 2) == NSSize(width: 3900, height: 2600))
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
    #expect(state.documentSize(image: NSSize(width: 100, height: 100), viewport: NSSize(width: 500, height: 400), backingScale: 2) == NSSize(width: 175, height: 150))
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

@Test func quickLookSessionStateRejectsLateImageResultsAndCanReturnToImageRendering() {
    var state = PreviewStateMachine()
    let firstImage = state.begin()
    let firstImageAccepted = state.showImage(for: firstImage)
    #expect(firstImageAccepted)

    let document = state.begin()
    let documentAccepted = state.showQuickLook(for: document)
    #expect(documentAccepted)
    #expect(state.presentation == .quickLook(document))
    let lateImageAccepted = state.showImage(for: firstImage)
    #expect(!lateImageAccepted)

    let nextImage = state.begin()
    let nextImageAccepted = state.showImage(for: nextImage)
    #expect(nextImageAccepted)
    #expect(state.presentation == .image(nextImage))
}

@Test func progressiveRepresentationUpdatesDoNotChangeActiveRequestOrRegressQuality() {
    var state = PreviewStateMachine()
    let requestID = state.begin()
    let firstRepresentation = state.showImage(for: requestID)
    let secondRepresentation = state.showImage(for: requestID)
    let obsoleteRepresentation = state.showImage(for: UUID())
    #expect(firstRepresentation)
    #expect(secondRepresentation)
    #expect(!obsoleteRepresentation)
    state.dismiss()
    let lateRepresentation = state.showImage(for: requestID)
    #expect(!lateRepresentation)
}

@Test func fullscreenInspectionIntentSurvivesLoadingAndUsesLatestTransitionDecision() {
    var inspection = ImageInspectionState()
    inspection.setManual(2.5)
    let windowed = WindowedInspectionSnapshot(mode: inspection.mode, magnification: inspection.magnification)
    inspection.select(.naturalFit)
    #expect(inspection.mode == .naturalFit)
    inspection.imageDidLoad(image: NSSize(width: 6000, height: 4000), viewport: NSSize(width: 900, height: 600),
                            backingScale: 2, preservingManualMagnification: false)
    #expect(inspection.mode == .naturalFit)
    inspection.select(.manual, magnification: 3)
    inspection.select(windowed.mode, magnification: windowed.magnification)
    #expect(inspection.mode == .manual)
    #expect(inspection.magnification == 2.5)
}

@Test @MainActor func inFlightFullscreenRestorationWinsOverInitialNavigationSnapshot() throws {
    let image = try makeSyntheticPreviewImage(width: 128, height: 64)
    let controller = ImagePreviewContentController()
    controller.loadViewIfNeeded()
    controller.show(image: image)
    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.handle(keyCode: 126, command: true))
    let windowed = controller.inspectionSnapshot
    controller.showLoading(preservingInspection: true)
    controller.activateNaturalFit()
    #expect(controller.inspectionSnapshot.mode == .naturalFit)
    controller.restoreInspection(windowed)
    #expect(controller.inspectionSnapshot.mode == .manual)
    let id = UUID()
    controller.show(representation: ImageRepresentation(requestID: id, sourcePixelSize: NSSize(width: 128, height: 64),
                                                       image: image, quality: .full),
                    status: .full, preservingInspection: true)
    #expect(controller.inspectionSnapshot == windowed)
}

@Test @MainActor func fullscreenCompletionFitsSmallImagesToFinalViewportWithoutOverridingManualMode() throws {
    _ = NSApplication.shared
    let image = try makeSyntheticPreviewImage(width: 240, height: 160)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    #expect(window.canBecomeKey)
    #expect(window.canBecomeMain)
    #expect(window.level == .normal)
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 500, height: 400))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(image: image)
    controller.fullscreenPresentationWillBegin()
    #expect(!controller.isPreviewImageVisible)
    controller.activateFullscreenFit()
    let smallViewportMagnification = controller.currentMagnification

    window.setContentSize(NSSize(width: 1200, height: 900))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(controller.pan(dx: 1, dy: 1))
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) > 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) > 0.001)
    controller.fullscreenPresentationDidChange()
    let fullscreenFit = expectedFitMagnification(source: image.pixelSize,
                                                 viewport: controller.viewportSize,
                                                 backingScale: window.backingScaleFactor,
                                                 allowUpscale: true)
    #expect(controller.inspectionSnapshot.mode == .fit)
    #expect(controller.currentMagnification >= smallViewportMagnification)
    #expect(abs(controller.currentMagnification - fullscreenFit) < 0.0001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.x - 0.5) < 0.001)
    #expect(abs(controller.currentSourceAnchorAtViewportCenter!.y - 0.5) < 0.001)
    #expect(controller.isPreviewImageVisible)

    #expect(controller.handle(keyCode: 18, command: true))
    let manualMagnification = controller.currentMagnification
    window.setContentSize(NSSize(width: 800, height: 600))
    controller.fullscreenPresentationDidChange()
    #expect(controller.inspectionSnapshot.mode == .manual)
    #expect(controller.currentMagnification == manualMagnification)
    controller.fullscreenPresentationWillBegin()
    #expect(!controller.isPreviewImageVisible)
    controller.fullscreenPresentationDidCancel()
    #expect(controller.isPreviewImageVisible)
}

@Test @MainActor func fitNaturalFitDoubleClickAndResizeUseSourceGeometryDuringProgressiveLoading() throws {
    _ = NSApplication.shared
    let reducedImage = try makeSyntheticPreviewImage(width: 2048, height: 1365)
    let requestID = UUID()
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 900, height: 700))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    controller.show(representation: ImageRepresentation(requestID: requestID,
                                                         sourcePixelSize: NSSize(width: 6000, height: 4000),
                                                         image: reducedImage, quality: .reduced),
                    status: .upgrading)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(controller.currentRepresentationPixelSize == NSSize(width: 2048, height: 1365))
    #expect(controller.currentSourcePixelSize == NSSize(width: 6000, height: 4000))

    #expect(controller.handle(keyCode: 19, command: true))
    let naturalFitExpected = expectedFitMagnification(source: NSSize(width: 6000, height: 4000),
                                                      viewport: controller.viewportSize,
                                                      backingScale: window.backingScaleFactor,
                                                      allowUpscale: false)
    #expect(abs(controller.currentMagnification - naturalFitExpected) < 0.0001)

    #expect(controller.handle(keyCode: 29, command: true))
    let fitExpected = expectedFitMagnification(source: NSSize(width: 6000, height: 4000),
                                               viewport: controller.viewportSize,
                                               backingScale: window.backingScaleFactor,
                                               allowUpscale: true)
    #expect(abs(controller.currentMagnification - fitExpected) < 0.0001)

    window.setContentSize(NSSize(width: 640, height: 440))
    window.contentView?.layoutSubtreeIfNeeded()
    let resizedExpected = expectedFitMagnification(source: NSSize(width: 6000, height: 4000),
                                                   viewport: controller.viewportSize,
                                                   backingScale: window.backingScaleFactor,
                                                   allowUpscale: true)
    #expect(abs(controller.currentMagnification - resizedExpected) < 0.0001)
    #expect(controller.currentSourcePixelSize == NSSize(width: 6000, height: 4000))

    controller.toggleDoubleClick(at: NSPoint(x: controller.viewportSize.width / 2,
                                             y: controller.viewportSize.height / 2))
    #expect(controller.inspectionSnapshot.mode == .manual)
    #expect(controller.currentMagnification == 1)
    controller.toggleDoubleClick(at: NSPoint(x: controller.viewportSize.width / 2,
                                             y: controller.viewportSize.height / 2))
    let doubleClickNaturalExpected = expectedFitMagnification(source: NSSize(width: 6000, height: 4000),
                                                              viewport: controller.viewportSize,
                                                              backingScale: window.backingScaleFactor,
                                                              allowUpscale: false)
    #expect(controller.inspectionSnapshot.mode == .naturalFit)
    #expect(abs(controller.currentMagnification - doubleClickNaturalExpected) < 0.0001)
}

@Test @MainActor func sameResourceUpgradePreservesPanZoomAndGeometryWhileNewResourceCentres() throws {
    _ = NSApplication.shared
    let reducedImage = try makeSyntheticPreviewImage(width: 2048, height: 1365)
    let fullImage = try makeSyntheticPreviewImage(width: 6000, height: 4000)
    let window = ImagePreviewWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 500),
                                  styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let controller = ImagePreviewContentController()
    window.contentViewController = controller
    window.setContentSize(NSSize(width: 700, height: 500))
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let sourceSize = NSSize(width: 6000, height: 4000)
    let requestID = UUID()
    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                         image: reducedImage, quality: .reduced),
                    status: .upgrading)
    #expect(controller.handle(keyCode: 18, command: true))
    #expect(controller.pan(dx: 0.12, dy: 0.08))
    let anchorBeforeUpgrade = controller.currentSourceAnchorAtViewportCenter!
    let zoomBeforeUpgrade = controller.currentMagnification
    let documentFrameBeforeUpgrade = controller.currentDocumentFrame
    let imageFrameBeforeUpgrade = controller.currentDisplayedImageFrame
    let windowFrameBeforeUpgrade = window.frame

    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                         image: fullImage, quality: .full),
                    status: .full, preservingInspection: true)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(controller.currentMagnification == zoomBeforeUpgrade)
    #expect(controller.currentSourceAnchorAtViewportCenter == anchorBeforeUpgrade)
    #expect(controller.currentDocumentFrame == documentFrameBeforeUpgrade)
    #expect(controller.currentDisplayedImageFrame == imageFrameBeforeUpgrade)
    #expect(window.frame == windowFrameBeforeUpgrade)
    controller.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                         image: reducedImage, quality: .reduced),
                    status: .upgrading, preservingInspection: true)
    #expect(controller.currentRepresentationQuality == .full)
    #expect(controller.currentQualityStatus == .full)
    #expect(controller.currentRepresentationPixelSize == fullImage.pixelSize)

    controller.showLoading(preservingInspection: true)
    let destinationSize = NSSize(width: 3000, height: 1800)
    controller.show(representation: ImageRepresentation(requestID: UUID(), sourcePixelSize: destinationSize,
                                                         image: reducedImage, quality: .reduced),
                    status: .upgrading, preservingInspection: true)
    let destinationAnchor = controller.currentSourceAnchorAtViewportCenter!
    #expect(abs(destinationAnchor.x - 0.5) < 0.001)
    #expect(abs(destinationAnchor.y - 0.5) < 0.001)
    #expect(controller.currentMagnification == zoomBeforeUpgrade)
}

private func expectedFitMagnification(source: NSSize, viewport: NSSize, backingScale: CGFloat,
                                      allowUpscale: Bool) -> CGFloat {
    let candidate = min(viewport.width * backingScale / source.width,
                        viewport.height * backingScale / source.height)
    return allowUpscale ? candidate : min(1, candidate)
}

@Test func previewDetachmentDoesNotChangeResourceSessionAndExplicitPreviewReattaches() {
    var attachment = PreviewAttachmentState()
    #expect(attachment.isAttached)
    attachment.detach()
    #expect(!attachment.isAttached)
    attachment.establishBrowserContext()
    #expect(attachment.isAttached)
}

@Test func previewWindowPlacementCentersInsideOffsetVisibleFrame() {
    let visibleFrame = NSRect(x: -2560, y: 120, width: 1920, height: 1000)
    let frame = PreviewWindowPlacement.initialOuterFrame(within: visibleFrame)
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

@Test func previewWindowPlacementUsesScreenRelativeSizeOnSmallUsableArea() {
    let visibleFrame = NSRect(x: 1920, y: 0, width: 640, height: 480)
    let frame = PreviewWindowPlacement.initialOuterFrame(within: visibleFrame)
    #expect(frame.size == NSSize(width: 512, height: 384))
    #expect(frame.midX == visibleFrame.midX)
    #expect(frame.midY == visibleFrame.midY)
    #expect(frame.minX >= visibleFrame.minX)
    #expect(frame.maxX <= visibleFrame.maxX)
    #expect(frame.minY >= visibleFrame.minY)
    #expect(frame.maxY <= visibleFrame.maxY)
}

@Test func previewPlacementChoosesScreenContainingMostOfBrowserWindow() {
    let leftScreen = PreviewWindowPlacement.ScreenGeometry(
        frame: NSRect(x: 0, y: 0, width: 1360, height: 1080),
        visibleFrame: NSRect(x: 0, y: 40, width: 1360, height: 1040)
    )
    let rightScreen = PreviewWindowPlacement.ScreenGeometry(
        frame: NSRect(x: 1360, y: 0, width: 1912, height: 1080),
        visibleFrame: NSRect(x: 1360, y: 40, width: 1912, height: 1040)
    )
    let browserWindow = NSRect(x: 200, y: 120, width: 960, height: 700)

    #expect(PreviewWindowPlacement.visibleFrame(for: browserWindow, screens: [leftScreen, rightScreen]) == leftScreen.visibleFrame)
}

@Test func previewPlacementUsesWindowScreenOnlyToBreakEqualOverlap() {
    let leftScreen = PreviewWindowPlacement.ScreenGeometry(
        frame: NSRect(x: 0, y: 0, width: 1360, height: 1080),
        visibleFrame: NSRect(x: 0, y: 40, width: 1360, height: 1040)
    )
    let rightScreen = PreviewWindowPlacement.ScreenGeometry(
        frame: NSRect(x: 1360, y: 0, width: 1912, height: 1080),
        visibleFrame: NSRect(x: 1360, y: 40, width: 1912, height: 1040)
    )
    let browserWindow = NSRect(x: 1000, y: 120, width: 500, height: 700)

    #expect(PreviewWindowPlacement.visibleFrame(for: browserWindow, screens: [leftScreen, rightScreen],
                                                preferredScreenFrame: rightScreen.frame) == leftScreen.visibleFrame)
    let equalOverlapWindow = NSRect(x: 1260, y: 120, width: 200, height: 700)
    #expect(PreviewWindowPlacement.visibleFrame(for: equalOverlapWindow, screens: [leftScreen, rightScreen],
                                                preferredScreenFrame: rightScreen.frame) == rightScreen.visibleFrame)
}

@Test @MainActor func imageAssignmentAndLayoutDoNotResizePreviewWindow() async throws {
    #expect(ImagePreviewWindow.previewCollectionBehavior.contains(.fullScreenPrimary))
    let root = try makePreviewTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let largeImageURL = root.appendingPathComponent("large.png")
    try makePreviewImage(at: largeImageURL, type: .png, width: 2400, height: 1600)
    let image = try await Task.detached { try ImageLoader.load(largeImageURL) }.value

    _ = NSApplication.shared
    let window = ImagePreviewWindow(
        contentRect: NSRect(origin: .zero, size: NSSize(width: 320, height: 240)),
        styleMask: [.titled, .closable, .resizable],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    defer { window.close() }
    let contentController = ImagePreviewContentController()
    window.contentViewController = contentController
    let visibleFrame = NSRect(x: 200, y: 100, width: 1200, height: 900)
    let initialWindowFrame = PreviewAdaptiveSizing.frame(imagePixelSize: image.pixelSize, backingScale: 1,
                                                        visibleFrame: visibleFrame)
    window.setFrame(initialWindowFrame, display: false)
    window.contentView?.layoutSubtreeIfNeeded()
    window.makeKeyAndOrderFront(nil)

    #expect(window.frame == initialWindowFrame)
    #expect(window.frame.size == visibleFrame.size)
    contentController.show(image: image)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == initialWindowFrame)

    #expect(contentController.handle(keyCode: 19, modifiers: [.command], characters: "2", unmodifiedCharacters: "2"))
    #expect(contentController.handle(keyCode: 126, modifiers: [.command], characters: "", unmodifiedCharacters: ""))
    #expect(!contentController.handle(keyCode: 126, modifiers: [.command, .shift], characters: "", unmodifiedCharacters: ""))
    #expect(contentController.handle(keyCode: 123, modifiers: [.option], characters: "", unmodifiedCharacters: ""))
    #expect(!contentController.handle(keyCode: 126, modifiers: [], characters: "", unmodifiedCharacters: ""))

    #expect(contentController.handle(keyCode: 18, command: true))
    #expect(contentController.handle(keyCode: 126, command: true))
    #expect(contentController.handle(keyCode: 125, command: true))
    #expect(contentController.handle(keyCode: 29, command: true))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == initialWindowFrame)

    #expect(contentController.handle(keyCode: 18, command: true))
    #expect(contentController.currentMagnification == 1)
    #expect(contentController.handle(keyCode: 126, command: true))
    let manuallyZoomedMagnification = contentController.currentMagnification
    contentController.showLoading(preservingInspection: true)
    contentController.show(image: image, preservingInspection: true)
    #expect(contentController.currentMagnification == manuallyZoomedMagnification)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == initialWindowFrame)

    let sourceSize = NSSize(width: 2400, height: 1600)
    let requestID = UUID()
    let reducedImage = try await Task.detached { try ImageLoader.decode(largeImageURL, quality: .reduced) }.value
    let fullImage = try await Task.detached { try ImageLoader.decode(largeImageURL, quality: .full) }.value
    contentController.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                               image: reducedImage, quality: .reduced),
                           status: .upgrading, preservingInspection: true)
    let magnificationBeforeUpgrade = contentController.currentMagnification
    let frameBeforeUpgrade = window.frame
    contentController.show(representation: ImageRepresentation(requestID: requestID, sourcePixelSize: sourceSize,
                                                               image: fullImage, quality: .full),
                           status: .full, preservingInspection: true)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(contentController.currentMagnification == magnificationBeforeUpgrade)
    #expect(contentController.currentSourcePixelSize == sourceSize)
    #expect(window.frame == frameBeforeUpgrade)

    #expect(contentController.handle(keyCode: 29, command: true))
    let initialViewportSize = contentController.viewportSize
    let initialFitMagnification = contentController.currentMagnification
    window.setContentSize(NSSize(width: 650, height: 480))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(contentController.viewportSize != initialViewportSize)
    #expect(contentController.isFitMode)
    #expect(contentController.currentMagnification < initialFitMagnification)

    #expect(contentController.handle(keyCode: 18, command: true))
    window.setContentSize(NSSize(width: 1000, height: 780))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(contentController.viewportSize != initialViewportSize)
    #expect(!contentController.isFitMode)
    #expect(contentController.currentMagnification == 1)

    window.setContentSize(NSSize(width: 940, height: 700))
    window.contentView?.layoutSubtreeIfNeeded()
    let manuallyResizedFrame = window.frame
    contentController.show(image: image)
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == manuallyResizedFrame)
    #expect(contentController.handle(keyCode: 18, command: true))
    window.contentView?.layoutSubtreeIfNeeded()
    #expect(window.frame == manuallyResizedFrame)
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

@Test func imageLoadingCoordinatorHoldsDecodeSlotUntilCancelledWorkReturnsAndKeepsOnlyLatestPendingRequest() async throws {
    let gate = DecodeTestGate()
    let calls = DecodeCallProbe()
    let firstEvents = LoadingEventProbe()
    let image = try makeSyntheticPreviewImage(width: 64, height: 32)
    let backend = ImageLoadingBackend(
        geometry: { url in
            url.lastPathComponent == "first.png"
                ? PreviewImageGeometry(pixelSize: NSSize(width: 3000, height: 2000))
                : PreviewImageGeometry(pixelSize: NSSize(width: 100, height: 80))
        },
        decode: { url, quality in
            calls.record("\(url.lastPathComponent):\(quality == .full ? "full" : "reduced")")
            if url.lastPathComponent == "first.png" && quality == .reduced { gate.blockUntilReleased() }
            return image
        }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let root = URL(fileURLWithPath: "/tmp/progressive-coordinator")
    let firstID = UUID()
    await coordinator.submit(id: firstID, sequence: 1, url: root.appendingPathComponent("first.png")) { resultID, event in
        firstEvents.record(resultID: resultID, event: event)
    }
    await gate.waitUntilStarted()
    let eventsBeforeDecodeCompletes = firstEvents.snapshot()
    #expect(eventsBeforeDecodeCompletes.contains { $0.0 == firstID && isMetadata($0.1) })
    #expect(!eventsBeforeDecodeCompletes.contains { $0.0 == firstID && isAnyRepresentation($0.1) })

    let obsoleteID = UUID()
    await coordinator.submit(id: obsoleteID, sequence: 2, url: root.appendingPathComponent("obsolete.png")) { _, _ in }
    let latestID = UUID()
    await coordinator.submit(id: latestID, sequence: 3, url: root.appendingPathComponent("latest.png")) { _, _ in }
    let waitingSnapshot = await coordinator.snapshot()
    #expect(waitingSnapshot.activeDecodeCount == 1)
    #expect(waitingSnapshot.peakDecodeCount == 1)
    #expect(waitingSnapshot.hasPendingRequest)

    gate.release()
    await calls.waitFor("latest.png:full")
    let finishedSnapshot = await coordinator.snapshot()
    #expect(finishedSnapshot.peakDecodeCount == 1)
    #expect(!calls.contains("obsolete.png:full"))
    #expect(calls.contains("first.png:reduced"))
}

@Test func imageLoadingCoordinatorRejectsReorderedSubmissionsAndStaleCancellations() async throws {
    let gate = DecodeTestGate()
    let calls = DecodeCallProbe()
    let events = LoadingEventProbe()
    let image = try makeSyntheticPreviewImage(width: 64, height: 32)
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 100, height: 80)) },
        decode: { url, _ in
            calls.record(url.lastPathComponent)
            gate.blockUntilReleased()
            return image
        }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let newerID = UUID()
    let newerAccepted = await coordinator.submit(id: newerID, sequence: 2,
                                                 url: URL(fileURLWithPath: "/tmp/newer.png")) { id, event in
        events.record(resultID: id, event: event)
    }
    #expect(newerAccepted)
    await gate.waitUntilStarted()

    let olderID = UUID()
    let olderAccepted = await coordinator.submit(id: olderID, sequence: 1,
                                                 url: URL(fileURLWithPath: "/tmp/older.png")) { id, event in
        events.record(resultID: id, event: event)
    }
    #expect(!olderAccepted)
    await coordinator.cancel(id: olderID, sequence: 1)
    let stillActive = await coordinator.snapshot()
    #expect(stillActive.activeDecodeCount == 1)
    gate.release()
    await events.waitForRepresentation(for: newerID)
    await coordinator.waitUntilIdle()

    #expect(calls.contains("newer.png"))
    #expect(!calls.contains("older.png"))
    #expect(events.snapshot().contains { $0.0 == newerID && isAnyRepresentation($0.1) })
    #expect(!events.snapshot().contains { $0.0 == olderID })

    let cancelledBeforeSubmissionID = UUID()
    await coordinator.cancel(id: cancelledBeforeSubmissionID, sequence: 3)
    let lateSubmissionAccepted = await coordinator.submit(id: cancelledBeforeSubmissionID, sequence: 3,
                                                          url: URL(fileURLWithPath: "/tmp/cancelled-before-submit.png")) { id, event in
        events.record(resultID: id, event: event)
    }
    #expect(!lateSubmissionAccepted)
    #expect(!calls.contains("cancelled-before-submit.png"))
}

@Test func imageLoadingCoordinatorRetainsReducedRepresentationWhenUpgradeFails() async throws {
    let image = try makeSyntheticPreviewImage(width: 128, height: 64)
    let events = LoadingEventProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 3000, height: 2000)) },
        decode: { _, quality in
            if quality == .full { throw PreviewLoadingError.decodingFailed }
            return image
        }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submit(id: id, sequence: 1, url: URL(fileURLWithPath: "/tmp/partial-success.png")) { resultID, event in
        events.record(resultID: resultID, event: event)
    }
    await events.waitForLimitedRepresentation()
    let observed = events.snapshot()
    #expect(observed.contains { $0.0 == id && isReducedRepresentation($0.1) })
    #expect(observed.contains { $0.0 == id && isLimitedRepresentation($0.1) })
    #expect(!observed.contains { $0.0 == id && isFailure($0.1) })
}

@Test func imageLoadingCoordinatorKeepsReducedImageWhenFullUpgradeExceedsBudget() async throws {
    let image = try makeSyntheticPreviewImage(width: 128, height: 64)
    let calls = DecodeCallProbe()
    let events = LoadingEventProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 20_000, height: 20_000)) },
        decode: { url, quality in
            calls.record("\(url.lastPathComponent):\(quality == .full ? "full" : "reduced")")
            return image
        }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submit(id: id, sequence: 1, url: URL(fileURLWithPath: "/tmp/resource-limited.png")) { resultID, event in
        events.record(resultID: resultID, event: event)
    }
    await events.waitForLimitedRepresentation()
    await coordinator.waitUntilIdle()
    #expect(calls.contains("resource-limited.png:reduced"))
    #expect(!calls.contains("resource-limited.png:full"))
    #expect(events.snapshot().contains { $0.0 == id && isReducedRepresentation($0.1) })
    #expect(events.snapshot().contains { $0.0 == id && isLimitedRepresentation($0.1) })
}

@Test func imageLoadingCoordinatorDismissalDuringDecodeRejectsLateRepresentations() async throws {
    let gate = DecodeTestGate()
    let image = try makeSyntheticPreviewImage(width: 64, height: 32)
    let events = LoadingEventProbe()
    let backend = ImageLoadingBackend(
        geometry: { _ in PreviewImageGeometry(pixelSize: NSSize(width: 3000, height: 2000)) },
        decode: { _, _ in gate.blockUntilReleased(); return image }
    )
    let coordinator = ImageLoadingCoordinator(backend: backend)
    let id = UUID()
    await coordinator.submit(id: id, sequence: 1, url: URL(fileURLWithPath: "/tmp/dismiss-during-decode.png")) { resultID, event in
        events.record(resultID: resultID, event: event)
    }
    await gate.waitUntilStarted()
    await coordinator.cancel(id: id, sequence: 1)
    let activeSnapshot = await coordinator.snapshot()
    #expect(activeSnapshot.activeDecodeCount == 1)
    gate.release()
    await coordinator.waitUntilIdle()
    let idleSnapshot = await coordinator.snapshot()
    #expect(idleSnapshot.activeDecodeCount == 0)
    #expect(!events.snapshot().contains { isAnyRepresentation($0.1) })
}

private func isAnyRepresentation(_ event: ImageLoadingEvent) -> Bool {
    if case .representation = event { return true }
    return false
}

private func isMetadata(_ event: ImageLoadingEvent) -> Bool {
    if case .metadata = event { return true }
    return false
}

private func isReducedRepresentation(_ event: ImageLoadingEvent) -> Bool {
    if case .representation(let representation, _) = event { return representation.quality == .reduced }
    return false
}

private func isLimitedRepresentation(_ event: ImageLoadingEvent) -> Bool {
    if case .representation(_, status: .limited) = event { return true }
    return false
}

private func isFailure(_ event: ImageLoadingEvent) -> Bool {
    if case .failure = event { return true }
    return false
}

private func makeSyntheticPreviewImage(width: Int, height: Int) throws -> DecodedPreviewImage {
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let image = context.makeImage() else { throw PreviewLoadingError.decodingFailed }
    return DecodedPreviewImage(cgImage: image)
}

private final class DecodeTestGate: @unchecked Sendable {
    private let started = DispatchSemaphore(value: 0)
    private let released = DispatchSemaphore(value: 0)

    func blockUntilReleased() {
        started.signal()
        released.wait()
    }

    func waitUntilStarted() async {
        await Task.detached { self.waitForStartSignal() }.value
    }

    private func waitForStartSignal() { started.wait() }

    func release() { released.signal() }
}

private final class DecodeCallProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func record(_ call: String) {
        lock.lock()
        calls.append(call)
        let currentWaiters = waiters.removeValue(forKey: call) ?? []
        lock.unlock()
        currentWaiters.forEach { $0.resume() }
    }

    func contains(_ call: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return calls.contains(call)
    }

    func waitFor(_ call: String) async {
        await withCheckedContinuation { continuation in register(continuation, for: call) }
    }

    private func register(_ continuation: CheckedContinuation<Void, Never>, for call: String) {
        lock.lock()
        if calls.contains(call) {
            lock.unlock()
            continuation.resume()
        } else {
            waiters[call, default: []].append(continuation)
            lock.unlock()
        }
    }
}

private final class ResourceIdentitySequence: @unchecked Sendable {
    private let lock = NSLock()
    private var identities: [PreviewResourceIdentity]

    init(_ identities: [PreviewResourceIdentity]) { self.identities = identities }

    func next() -> PreviewResourceIdentity? {
        lock.lock()
        defer { lock.unlock() }
        guard !identities.isEmpty else { return nil }
        return identities.removeFirst()
    }
}

private final class LoadingEventProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [(UUID, ImageLoadingEvent)] = []
    private var limitedWaiters: [CheckedContinuation<Void, Never>] = []
    private var representationWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]

    func record(resultID: UUID, event: ImageLoadingEvent) {
        lock.lock()
        events.append((resultID, event))
        let isLimited = isLimitedRepresentation(event)
        let waiters = isLimited ? limitedWaiters : []
        if isLimited { limitedWaiters.removeAll() }
        let isRepresentation = isAnyRepresentation(event)
        let representationWaiters = isRepresentation ? self.representationWaiters.removeValue(forKey: resultID) ?? [] : []
        lock.unlock()
        waiters.forEach { $0.resume() }
        representationWaiters.forEach { $0.resume() }
    }

    func snapshot() -> [(UUID, ImageLoadingEvent)] {
        lock.lock()
        defer { lock.unlock() }
        return events
    }

    func waitForLimitedRepresentation() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if events.contains(where: { isLimitedRepresentation($0.1) }) {
                lock.unlock()
                continuation.resume()
            } else {
                limitedWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func waitForRepresentation(for id: UUID) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if events.contains(where: { $0.0 == id && isAnyRepresentation($0.1) }) {
                lock.unlock()
                continuation.resume()
            } else {
                representationWaiters[id, default: []].append(continuation)
                lock.unlock()
            }
        }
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
