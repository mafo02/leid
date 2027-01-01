import AppKit
import AVFoundation
import Foundation
import OSLog
import CLibXMP

enum TrackerPlaybackState: String, Equatable, Sendable {
    case loading
    case ready
    case playing
    case paused
    case stopped
    case completed
    case unavailable
}

struct TrackerModuleMetadata: Equatable, Sendable {
    let resourceName: String
    let title: String
    let format: String
    let durationMilliseconds: Int?
    let channelCount: Int
    let patternCount: Int
    let sampleCount: Int
    let instrumentCount: Int
}

struct TrackerPlaybackSnapshot: Equatable, Sendable {
    let state: TrackerPlaybackState
    let metadata: TrackerModuleMetadata?
    let positionMilliseconds: Int
    let unavailableMessage: String?
}

enum TrackerPlaybackLimits {
    static let maximumModuleBytes = 32 * 1024 * 1024
    static let sampleRate = 48_000
    static let pcmFramesPerBuffer = 4_096
    static let maximumScheduledBuffers = 3
    static let maximumQueuedAudioMilliseconds =
        pcmFramesPerBuffer * maximumScheduledBuffers * 1_000 / sampleRate
}

enum TrackerKeyboardCommand: Equatable {
    case togglePlayback
    case stopPlayback
    case seekBackward
    case seekForward

    static func command(keyCode: UInt16, unmodifiedCharacters: String,
                        modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Self? {
        let relevantModifiers = modifiers.intersection([.command, .option, .control, .shift])
        if relevantModifiers.isEmpty {
            if !isRepeat, unmodifiedCharacters.lowercased() == "p" { return .togglePlayback }
            if unmodifiedCharacters.lowercased() == "s" { return .stopPlayback }
        }
        if relevantModifiers == [.option] {
            if keyCode == 123 { return .seekBackward }
            if keyCode == 124 { return .seekForward }
        }
        return nil
    }
}

protocol TrackerAudioOutput: Sendable {
    func start() throws
    func schedule(pcm: Data, frameCount: Int, completion: @escaping @Sendable () -> Void) -> Bool
    func play()
    func pause()
    func stop()
    func dispose()
}

final class AVAudioTrackerOutput: TrackerAudioOutput, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat

    init() {
        format = AVAudioFormat(commonFormat: .pcmFormatInt16,
                               sampleRate: Double(TrackerPlaybackLimits.sampleRate),
                               channels: 2,
                               interleaved: true)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start() throws {
        if !engine.isRunning { try engine.start() }
    }

    func schedule(pcm: Data, frameCount: Int, completion: @escaping @Sendable () -> Void) -> Bool {
        guard frameCount > 0,
              frameCount <= TrackerPlaybackLimits.pcmFramesPerBuffer else {
            return false
        }
        let expectedPCMBytes = frameCount * 2 * MemoryLayout<Int16>.size
        guard pcm.count == expectedPCMBytes else { return false }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(frameCount)),
              buffer.frameCapacity >= AVAudioFrameCount(frameCount),
              buffer.format.commonFormat == .pcmFormatInt16,
              buffer.format.isInterleaved,
              buffer.format.channelCount == 2 else {
            return false
        }

        // A newly allocated PCM buffer starts with frameLength == 0. Set the
        // requested length before inspecting mDataByteSize, which reflects
        // valid audio bytes and can therefore be zero at allocation time.
        buffer.frameLength = AVAudioFrameCount(frameCount)
        let bytesPerFrame = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
        guard bytesPerFrame > 0,
              Int(buffer.frameCapacity) <= Int.max / bytesPerFrame,
              Int(buffer.frameCapacity) * bytesPerFrame >= expectedPCMBytes else {
            return false
        }

        let audioBuffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard audioBuffers.count == 1,
              audioBuffers[0].mNumberChannels == 2,
              let destination = audioBuffers[0].mData,
              Int(audioBuffers[0].mDataByteSize) >= expectedPCMBytes else {
            return false
        }

        let didCopy = pcm.withUnsafeBytes { source -> Bool in
            guard let baseAddress = source.baseAddress else { return false }
            memcpy(destination, baseAddress, expectedPCMBytes)
            return true
        }
        guard didCopy else { return false }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { _ in
            completion()
        }
        return true
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func stop() {
        player.stop()
        engine.stop()
    }

    func dispose() {
        stop()
        engine.detach(player)
    }
}

actor TrackerModulePlaybackSession {
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "TrackerPlayback")
    private let output: any TrackerAudioOutput
    private var context: OpaquePointer?
    private var moduleData: Data?
    private var requestID: UUID?
    private var metadata: TrackerModuleMetadata?
    private var state: TrackerPlaybackState = .loading
    private var unavailableMessage: String?
    private var generation: UInt64 = 0
    private var scheduledBufferCount = 0
    private var positionMilliseconds = 0
    private var nativePlayerStarted = false
    private var hasReachedEnd = false
    private var playbackStartedAt: ContinuousClock.Instant?
    private var hasReportedAudibleStart = false
    private var isDisposed = false

    init(output: any TrackerAudioOutput = AVAudioTrackerOutput()) {
        self.output = output
    }

    func beginRequest(_ requestID: UUID) {
        guard !isDisposed else { return }
        generation &+= 1
        stopOutputAndReleaseContext()
        self.requestID = requestID
        state = .loading
        unavailableMessage = nil
        metadata = nil
        positionMilliseconds = 0
        playbackStartedAt = nil
        hasReportedAudibleStart = false
    }

    func load(moduleData: Data, resourceName: String, requestID: UUID) throws {
        guard !isDisposed, self.requestID == requestID, state == .loading else {
            throw CancellationError()
        }

        guard !moduleData.isEmpty,
              moduleData.count <= TrackerPlaybackLimits.maximumModuleBytes else {
            let message = moduleData.isEmpty
                ? "The module file is empty."
                : "The module exceeds Leið's 32 MiB input limit."
            state = .unavailable
            unavailableMessage = message
            logger.error("tracker_module_unavailable id=\(requestID.uuidString, privacy: .public) reason=resource_limit bytes=\(moduleData.count)")
            throw TrackerPlaybackError.unavailable(message)
        }

        let loadStart = ContinuousClock.now
        guard let newContext = leid_xmp_create() else {
            state = .unavailable
            unavailableMessage = "The tracker replay context could not be created."
            throw TrackerPlaybackError.unavailable(unavailableMessage!)
        }
        context = newContext
        let result = moduleData.withUnsafeBytes { bytes in
            leid_xmp_load_memory(newContext, bytes.baseAddress, moduleData.count)
        }
        guard result == 0 else {
            stopOutputAndReleaseContext()
            state = .unavailable
            unavailableMessage = Self.message(forLibXMPError: result)
            logger.error("tracker_module_load_failed id=\(requestID.uuidString, privacy: .public) code=\(result)")
            throw TrackerPlaybackError.unavailable(unavailableMessage!)
        }

        self.moduleData = moduleData
        self.metadata = Self.readMetadata(from: newContext, resourceName: resourceName)
        state = .ready
        logger.info("tracker_module_ready id=\(requestID.uuidString, privacy: .public) bytes=\(moduleData.count) elapsed_ms=\(Self.elapsedMilliseconds(since: loadStart), privacy: .public) duration_ms=\(self.metadata?.durationMilliseconds ?? 0) channels=\(self.metadata?.channelCount ?? 0)")
    }

    func play(for expectedRequestID: UUID? = nil) throws {
        guard expectedRequestID == nil || expectedRequestID == requestID else { throw CancellationError() }
        switch state {
        case .playing, .loading, .unavailable:
            return
        case .paused:
            try output.start()
            output.play()
            state = .playing
            logger.info("tracker_playback_resumed id=\(self.requestID?.uuidString ?? "none", privacy: .public) position_ms=\(self.positionMilliseconds)")
        case .ready:
            if !nativePlayerStarted { try startNativePlayer(at: positionMilliseconds) }
            try beginAudioOutput()
        case .stopped, .completed:
            try startNativePlayer(at: 0)
            positionMilliseconds = 0
            try beginAudioOutput()
        }
    }

    func pause(for expectedRequestID: UUID? = nil) {
        guard expectedRequestID == nil || expectedRequestID == requestID,
              state == .playing else { return }
        output.pause()
        state = .paused
        logger.info("tracker_playback_paused id=\(self.requestID?.uuidString ?? "none", privacy: .public) position_ms=\(self.positionMilliseconds)")
    }

    func stop(for expectedRequestID: UUID? = nil) {
        guard expectedRequestID == nil || expectedRequestID == requestID else { return }
        guard state != .loading && state != .unavailable else { return }
        generation &+= 1
        stopOutputAndEndPlayer()
        scheduledBufferCount = 0
        hasReachedEnd = false
        positionMilliseconds = 0
        playbackStartedAt = nil
        hasReportedAudibleStart = false
        state = .stopped
        logger.info("tracker_playback_stopped id=\(self.requestID?.uuidString ?? "none", privacy: .public)")
    }

    func endRequest() {
        guard !isDisposed else { return }
        generation &+= 1
        stopOutputAndReleaseContext()
        metadata = nil
        requestID = nil
        unavailableMessage = nil
        positionMilliseconds = 0
        playbackStartedAt = nil
        hasReportedAudibleStart = false
        state = .stopped
    }

    func seek(to requestedMilliseconds: Int, for expectedRequestID: UUID? = nil) throws {
        guard expectedRequestID == nil || expectedRequestID == requestID else { throw CancellationError() }
        guard context != nil, state != .loading, state != .unavailable else { return }
        let intent = state
        generation &+= 1
        let currentGeneration = generation
        output.stop()
        scheduledBufferCount = 0
        hasReachedEnd = false
        if !nativePlayerStarted { try startNativePlayer(at: 0) }
        let upperBound = max(0, (metadata?.durationMilliseconds ?? Int.max) - 1)
        let target = min(max(0, requestedMilliseconds), upperBound)
        let result = leid_xmp_seek(context, Int32(clamping: target))
        guard result >= 0 else {
            logger.error("tracker_seek_failed id=\(self.requestID?.uuidString ?? "none", privacy: .public) code=\(result)")
            state = .unavailable
            unavailableMessage = "The module could not seek to that position."
            stopOutputAndEndPlayer()
            scheduledBufferCount = 0
            throw TrackerPlaybackError.unavailable("The module could not seek to that position.")
        }
        // libxmp's frame-info time can remain on the pre-seek frame until the
        // next render. Keep the requested, clamped seek target authoritative
        // for the UI immediately after the seek.
        positionMilliseconds = target
        logger.info("tracker_seek id=\(self.requestID?.uuidString ?? "none", privacy: .public) requested_ms=\(target) position_ms=\(self.positionMilliseconds) intent=\(intent.rawValue, privacy: .public)")

        switch intent {
        case .playing:
            state = .playing
            try beginAudioOutput()
        case .paused:
            state = .paused
            scheduleAvailableBuffers(generation: currentGeneration)
        case .ready, .stopped, .completed:
            state = intent
        case .loading, .unavailable:
            break
        }
    }

    func snapshot() -> TrackerPlaybackSnapshot {
        TrackerPlaybackSnapshot(state: state, metadata: metadata,
                                positionMilliseconds: positionMilliseconds,
                                unavailableMessage: unavailableMessage)
    }

    func failRequest(_ requestID: UUID, message: String) {
        guard !isDisposed, self.requestID == requestID, state == .loading else { return }
        state = .unavailable
        unavailableMessage = message
        logger.error("tracker_request_unavailable id=\(requestID.uuidString, privacy: .public) reason=resource_read")
    }

    func dispose() {
        guard !isDisposed else { return }
        isDisposed = true
        generation &+= 1
        stopOutputAndReleaseContext()
        moduleData = nil
        metadata = nil
        scheduledBufferCount = 0
        playbackStartedAt = nil
        state = .stopped
        output.dispose()
    }

    private func startNativePlayer(at milliseconds: Int) throws {
        guard let context else { throw TrackerPlaybackError.unavailable("The module is not loaded.") }
        let result = leid_xmp_start(context, Int32(TrackerPlaybackLimits.sampleRate))
        guard result == 0 else {
            state = .unavailable
            unavailableMessage = Self.message(forLibXMPError: result)
            logger.error("tracker_playback_start_failed id=\(self.requestID?.uuidString ?? "none", privacy: .public) code=\(result)")
            throw TrackerPlaybackError.unavailable(unavailableMessage!)
        }
        nativePlayerStarted = true
        if milliseconds > 0 {
            let seekResult = leid_xmp_seek(context, Int32(clamping: milliseconds))
            guard seekResult >= 0 else { throw TrackerPlaybackError.unavailable("The module could not resume from that position.") }
            positionMilliseconds = min(max(0, milliseconds), metadata?.durationMilliseconds ?? Int.max)
        }
    }

    private func beginAudioOutput() throws {
        guard let requestID else { throw TrackerPlaybackError.unavailable("The module request is no longer active.") }
        let currentGeneration = generation
        hasReachedEnd = false
        state = .playing
        playbackStartedAt = .now
        hasReportedAudibleStart = false
        do {
            try output.start()
            scheduleAvailableBuffers(generation: currentGeneration)
            guard state == .playing else {
                throw TrackerPlaybackError.unavailable(unavailableMessage ?? "Audio output could not be started.")
            }
            output.play()
            logger.info("tracker_playback_started id=\(requestID.uuidString, privacy: .public) position_ms=\(self.positionMilliseconds) queued_buffers=\(self.scheduledBufferCount)")
        } catch {
            let failureMessage: String
            if state == .unavailable, let unavailableMessage {
                // Buffer scheduling records a more precise failure before this
                // catch block is reached. Keep that diagnostic intact.
                failureMessage = unavailableMessage
            } else {
                failureMessage = "Audio output could not be started: \(error.localizedDescription)"
            }
            state = .unavailable
            unavailableMessage = failureMessage
            stopOutputAndEndPlayer()
            logger.error("tracker_audio_output_failed id=\(requestID.uuidString, privacy: .public) stage=start reason=\(failureMessage, privacy: .public)")
            throw TrackerPlaybackError.unavailable(unavailableMessage!)
        }
    }

    private func scheduleAvailableBuffers(generation scheduledGeneration: UInt64) {
        guard state == .playing || state == .paused,
              context != nil, !hasReachedEnd,
              let scheduledRequestID = requestID else { return }
        while scheduledBufferCount < TrackerPlaybackLimits.maximumScheduledBuffers {
            var pcm = Data(count: TrackerPlaybackLimits.pcmFramesPerBuffer * 2 * MemoryLayout<Int16>.size)
            let result = pcm.withUnsafeMutableBytes { bytes in
                leid_xmp_render(context, bytes.baseAddress, Int32(bytes.count))
            }
            if result != 0 && result != -1 {
                state = .unavailable
                unavailableMessage = Self.message(forLibXMPError: result)
                logger.error("tracker_pcm_render_failed id=\(self.requestID?.uuidString ?? "none", privacy: .public) code=\(result)")
                stopOutputAndEndPlayer()
                return
            }
            let isFinalBuffer = result == -1
            let frames = TrackerPlaybackLimits.pcmFramesPerBuffer
            scheduledBufferCount += 1
            guard output.schedule(pcm: pcm, frameCount: frames, completion: { [weak self] in
                guard let self else { return }
                Task { await self.bufferDidPlay(requestID: scheduledRequestID,
                                                generation: scheduledGeneration,
                                                frameCount: frames) }
            }) else {
                scheduledBufferCount = max(0, scheduledBufferCount - 1)
                hasReachedEnd = false
                state = .unavailable
                unavailableMessage = "The audio buffer could not be scheduled."
                stopOutputAndEndPlayer()
                return
            }
            if isFinalBuffer {
                hasReachedEnd = true
                break
            }
        }
    }

    private func bufferDidPlay(requestID completedRequestID: UUID,
                               generation completedGeneration: UInt64, frameCount: Int) {
        guard completedRequestID == requestID, completedGeneration == generation else {
            logger.debug("tracker_obsolete_buffer_rejected id=\(completedRequestID.uuidString, privacy: .public) generation=\(completedGeneration)")
            return
        }
        guard state == .playing else { return }
        scheduledBufferCount = max(0, scheduledBufferCount - 1)
        positionMilliseconds += frameCount * 1_000 / TrackerPlaybackLimits.sampleRate
        if !hasReportedAudibleStart, let playbackStartedAt {
            hasReportedAudibleStart = true
            logger.info("tracker_first_audio_buffer_consumed id=\(self.requestID?.uuidString ?? "none", privacy: .public) elapsed_ms=\(Self.elapsedMilliseconds(since: playbackStartedAt), privacy: .public)")
        }
        if hasReachedEnd && scheduledBufferCount == 0 {
            finishPlayback()
            return
        }
        scheduleAvailableBuffers(generation: completedGeneration)
    }

    private func finishPlayback() {
        generation &+= 1
        stopOutputAndEndPlayer()
        scheduledBufferCount = 0
        hasReachedEnd = false
        if let duration = metadata?.durationMilliseconds { positionMilliseconds = duration }
        playbackStartedAt = nil
        state = .completed
        logger.info("tracker_playback_completed id=\(self.requestID?.uuidString ?? "none", privacy: .public) position_ms=\(self.positionMilliseconds)")
    }

    private func stopOutputAndEndPlayer() {
        output.stop()
        if let context, nativePlayerStarted {
            leid_xmp_end(context)
            nativePlayerStarted = false
        }
    }

    private func stopOutputAndReleaseContext() {
        stopOutputAndEndPlayer()
        if let context {
            leid_xmp_destroy(context)
            logger.info("tracker_native_context_released id=\(self.requestID?.uuidString ?? "none", privacy: .public)")
        }
        context = nil
        nativePlayerStarted = false
        moduleData = nil
        scheduledBufferCount = 0
        hasReachedEnd = false
    }

    private static func readMetadata(from context: OpaquePointer,
                                     resourceName: String) -> TrackerModuleMetadata {
        var title = [CChar](repeating: 0, count: 65)
        var format = [CChar](repeating: 0, count: 65)
        var duration: Int32 = 0
        var channels: Int32 = 0
        var patterns: Int32 = 0
        var samples: Int32 = 0
        var instruments: Int32 = 0
        title.withUnsafeMutableBufferPointer { titleBuffer in
            format.withUnsafeMutableBufferPointer { formatBuffer in
                leid_xmp_copy_metadata(context,
                                       titleBuffer.baseAddress, titleBuffer.count,
                                       formatBuffer.baseAddress, formatBuffer.count,
                                       &duration, &channels, &patterns, &samples, &instruments)
            }
        }
        let titleText = String(decoding: title.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let formatText = String(decoding: format.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return TrackerModuleMetadata(resourceName: resourceName,
                                     title: titleText.isEmpty ? resourceName : titleText,
                                     format: formatText.isEmpty ? "Tracker module" : formatText,
                                     durationMilliseconds: duration > 0 ? Int(duration) : nil,
                                     channelCount: max(0, Int(channels)),
                                     patternCount: max(0, Int(patterns)),
                                     sampleCount: max(0, Int(samples)),
                                     instrumentCount: max(0, Int(instruments)))
    }

    private static func message(forLibXMPError error: Int32) -> String {
        switch error {
        case 3: "libxmp does not recognise this module format."
        case 4, 5: "The tracker module is malformed or incomplete."
        case 6: "libxmp could not access a required module resource."
        case 7, 8: "libxmp could not start or position this module."
        default: "libxmp could not load or play this module (error \(error))."
        }
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let components = start.duration(to: .now).components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }
}

enum TrackerPlaybackError: LocalizedError, Equatable {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        }
    }
}
