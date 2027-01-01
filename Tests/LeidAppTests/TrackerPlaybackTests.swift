import Foundation
import Testing
@testable import LeidApp

private final class ControlledTrackerAudioOutput: TrackerAudioOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [(Data, Int, @Sendable () -> Void)] = []
    private var _startCount = 0
    private var _stopCount = 0
    private var _disposeCount = 0
    private var _playCount = 0
    private var _pauseCount = 0

    var counts: (scheduled: Int, starts: Int, stops: Int, disposes: Int, plays: Int, pauses: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (buffers.count, _startCount, _stopCount, _disposeCount, _playCount, _pauseCount)
    }

    var firstScheduledPCM: Data? {
        lock.lock()
        defer { lock.unlock() }
        return buffers.first?.0
    }

    func completeNextBuffer() -> Bool {
        lock.lock()
        guard !buffers.isEmpty else { lock.unlock(); return false }
        let completion = buffers.removeFirst().2
        lock.unlock()
        completion()
        return true
    }

    func start() throws { lock.lock(); _startCount += 1; lock.unlock() }
    func play() { lock.lock(); _playCount += 1; lock.unlock() }
    func pause() { lock.lock(); _pauseCount += 1; lock.unlock() }
    func stop() { lock.lock(); _stopCount += 1; buffers.removeAll(); lock.unlock() }
    func dispose() { lock.lock(); _disposeCount += 1; lock.unlock() }

    func schedule(pcm: Data, frameCount: Int, completion: @escaping @Sendable () -> Void) -> Bool {
        lock.lock()
        buffers.append((pcm, frameCount, completion))
        lock.unlock()
        return true
    }
}

private struct FailingTrackerAudioOutput: TrackerAudioOutput {
    let message: String

    func start() throws { throw TrackerPlaybackError.unavailable(message) }
    func schedule(pcm: Data, frameCount: Int, completion: @escaping @Sendable () -> Void) -> Bool { false }
    func play() {}
    func pause() {}
    func stop() {}
    func dispose() {}
}

@Test func trackerEligibilityIsCaseInsensitiveAndLeavesArchivesToQuickLook() {
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/song.MOD")))
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/song.xM")))
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/song.S3M")))
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/song.it")))
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/mod.song")))
    #expect(TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/MOD.Classic Tune")))
    #expect(!TrackerModuleEligibility.supports(URL(fileURLWithPath: "/tmp/song.zip")))
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/song.MOD")) == .tracker)
    #expect(PreviewResourcePolicy.renderer(for: URL(fileURLWithPath: "/tmp/song.zip")) == .quickLook)
}

@Test func trackerPresentationStateRejectsObsoleteRendererCompletions() {
    var state = PreviewStateMachine()
    let oldRequest = state.begin()
    let currentRequest = state.begin()
    #expect(!state.showTracker(for: oldRequest))
    #expect(state.showTracker(for: currentRequest))
    #expect(state.presentation == .tracker(currentRequest))
    state.dismiss()
    #expect(state.presentation == .closed)
}

@Test func trackerKeyboardCommandsRequireRelevantModifiersAndKnownArrowKeys() {
    #expect(TrackerKeyboardCommand.command(keyCode: 35, unmodifiedCharacters: "p",
                                           modifiers: [], isRepeat: false) == .togglePlayback)
    #expect(TrackerKeyboardCommand.command(keyCode: 35, unmodifiedCharacters: "p",
                                           modifiers: [], isRepeat: true) == nil)
    #expect(TrackerKeyboardCommand.command(keyCode: 1, unmodifiedCharacters: "s",
                                           modifiers: [], isRepeat: false) == .stopPlayback)
    #expect(TrackerKeyboardCommand.command(keyCode: 123, unmodifiedCharacters: "",
                                           modifiers: [.option, .numericPad], isRepeat: false) == .seekBackward)
    #expect(TrackerKeyboardCommand.command(keyCode: 124, unmodifiedCharacters: "",
                                           modifiers: [.option, .numericPad], isRepeat: false) == .seekForward)
    #expect(TrackerKeyboardCommand.command(keyCode: 126, unmodifiedCharacters: "",
                                           modifiers: [.option], isRepeat: false) == nil)
    #expect(TrackerKeyboardCommand.command(keyCode: 123, unmodifiedCharacters: "",
                                           modifiers: [.command, .option], isRepeat: false) == nil)
    #expect(TrackerKeyboardCommand.command(keyCode: 35, unmodifiedCharacters: "p",
                                           modifiers: [.shift], isRepeat: false) == nil)
}

@Test func syntheticMODLoadsAndPlaybackUsesBoundedPCMWithExplicitState() async throws {
    let output = ControlledTrackerAudioOutput()
    let session = TrackerModulePlaybackSession(output: output)
    let requestID = UUID()
    await session.beginRequest(requestID)
    try await session.load(moduleData: makeSyntheticMOD(), resourceName: "synthetic.mod", requestID: requestID)

    let ready = await session.snapshot()
    #expect(ready.state == .ready)
    #expect(ready.metadata?.resourceName == "synthetic.mod")
    #expect(ready.metadata?.channelCount == 4)

    try await session.play()
    let playing = await session.snapshot()
    #expect(playing.state == .playing)
    let counts = output.counts
    #expect(counts.scheduled > 0)
    #expect(counts.scheduled <= TrackerPlaybackLimits.maximumScheduledBuffers)
    #expect(TrackerPlaybackLimits.maximumQueuedAudioMilliseconds <= 300)

    try await session.seek(to: 1_000)
    let playingSeek = await session.snapshot()
    #expect(playingSeek.state == .playing)
    #expect(playingSeek.positionMilliseconds == 1_000)
    await session.pause()
    let paused = await session.snapshot()
    #expect(paused.state == .paused)
    try await session.seek(to: 0)
    let sought = await session.snapshot()
    #expect(sought.state == .paused)
    await session.stop()
    let stopped = await session.snapshot()
    #expect(stopped.state == .stopped)
    #expect(stopped.positionMilliseconds == 0)
    await session.dispose()
    #expect(output.counts.disposes == 1)
}

@Test func audioOutputStartupFailurePreservesTheUnderlyingReason() async throws {
    let session = TrackerModulePlaybackSession(output: FailingTrackerAudioOutput(message: "device unavailable"))
    let requestID = UUID()
    await session.beginRequest(requestID)
    try await session.load(moduleData: makeSyntheticMOD(), resourceName: "synthetic.mod", requestID: requestID)

    do {
        try await session.play()
        Issue.record("Playback unexpectedly started")
    } catch {
        let snapshot = await session.snapshot()
        #expect(snapshot.state == .unavailable)
        #expect(snapshot.unavailableMessage?.contains("device unavailable") == true)
    }
    await session.dispose()
}

@Test func nativeTrackerOutputSchedulesInterleavedPCMWithinCapacity() {
    let output = AVAudioTrackerOutput()
    defer { output.dispose() }
    let frameCount = TrackerPlaybackLimits.pcmFramesPerBuffer
    let pcm = Data(count: frameCount * 2 * MemoryLayout<Int16>.size)
    #expect(output.schedule(pcm: pcm, frameCount: frameCount, completion: {}))
}

@Test func seekingDiscardsLibXMPPCMBufferedBeforeTheNewPosition() async throws {
    let activeOutput = ControlledTrackerAudioOutput()
    let activeSession = TrackerModulePlaybackSession(output: activeOutput)
    let activeRequest = UUID()
    await activeSession.beginRequest(activeRequest)
    try await activeSession.load(moduleData: makeSyntheticMOD(), resourceName: "seek.mod", requestID: activeRequest)
    try await activeSession.play()
    try await activeSession.seek(to: 1_000, for: activeRequest)
    let actualPCM = activeOutput.firstScheduledPCM

    let referenceOutput = ControlledTrackerAudioOutput()
    let referenceSession = TrackerModulePlaybackSession(output: referenceOutput)
    let referenceRequest = UUID()
    await referenceSession.beginRequest(referenceRequest)
    try await referenceSession.load(moduleData: makeSyntheticMOD(), resourceName: "seek.mod", requestID: referenceRequest)
    try await referenceSession.seek(to: 1_000, for: referenceRequest)
    try await referenceSession.play()
    let expectedPCM = referenceOutput.firstScheduledPCM

    #expect(actualPCM == expectedPCM)
    await activeSession.dispose()
    await referenceSession.dispose()
}

@Test func malformedAndOversizedTrackerInputsBecomeUnavailableAndReleaseResources() async {
    let output = ControlledTrackerAudioOutput()
    let session = TrackerModulePlaybackSession(output: output)
    let requestID = UUID()
    await session.beginRequest(requestID)
    do {
        try await session.load(moduleData: Data("not a module".utf8), resourceName: "bad.xm", requestID: requestID)
        Issue.record("Malformed module unexpectedly loaded")
    } catch {
        let snapshot = await session.snapshot()
        #expect(snapshot.state == .unavailable)
    }

    let nextRequest = UUID()
    await session.beginRequest(nextRequest)
    do {
        try await session.load(moduleData: Data(count: TrackerPlaybackLimits.maximumModuleBytes + 1),
                              resourceName: "too-large.it", requestID: nextRequest)
        Issue.record("Oversized module unexpectedly loaded")
    } catch {
        let snapshot = await session.snapshot()
        #expect(snapshot.state == .unavailable)
    }
    await session.dispose()
}

@Test func replacementAndDisposalStopOutputAndInvalidateEarlierRequest() async throws {
    let output = ControlledTrackerAudioOutput()
    let session = TrackerModulePlaybackSession(output: output)
    let oldRequest = UUID()
    await session.beginRequest(oldRequest)
    try await session.load(moduleData: makeSyntheticMOD(), resourceName: "old.mod", requestID: oldRequest)
    try await session.play()

    let newRequest = UUID()
    await session.beginRequest(newRequest)
    do {
        try await session.load(moduleData: makeSyntheticMOD(), resourceName: "old.mod", requestID: oldRequest)
        Issue.record("Obsolete request unexpectedly replaced the active module")
    } catch is CancellationError {
        let snapshot = await session.snapshot()
        #expect(snapshot.state == .loading)
    }
    try await session.load(moduleData: makeSyntheticMOD(), resourceName: "new.mod", requestID: newRequest)
    let snapshot = await session.snapshot()
    #expect(snapshot.metadata?.resourceName == "new.mod")
    #expect(output.counts.stops > 0)
    await session.dispose()
    #expect(output.counts.disposes == 1)
}

@Test func completedModuleCanRestartFromTheBeginning() async throws {
    let output = ControlledTrackerAudioOutput()
    let session = TrackerModulePlaybackSession(output: output)
    let requestID = UUID()
    await session.beginRequest(requestID)
    try await session.load(moduleData: makeSyntheticMOD(), resourceName: "complete.mod", requestID: requestID)
    try await session.play()

    var finalSnapshot = await session.snapshot()
    for _ in 0..<400 where finalSnapshot.state != .completed {
        _ = output.completeNextBuffer()
        await Task.yield()
        finalSnapshot = await session.snapshot()
    }
    #expect(finalSnapshot.state == .completed)
    try await session.play()
    let restarted = await session.snapshot()
    #expect(restarted.state == .playing)
    await session.dispose()
}

private func makeSyntheticMOD() -> Data {
    var data = [UInt8](repeating: 0, count: 1084 + 1024 + 32)
    let title = Array("Leid synthetic fixture".utf8)
    data.replaceSubrange(0..<title.count, with: title)
    let sampleName = Array("synthetic tone".utf8)
    data.replaceSubrange(20..<20 + sampleName.count, with: sampleName)
    data[42] = 0
    data[43] = 16 // 32 sample bytes in words
    data[45] = 64
    data[47] = 0
    data[48] = 0
    data[49] = 8 // 16 byte loop
    data[950] = 1 // one order
    data[952] = 0
    data.replaceSubrange(1080..<1084, with: Array("M.K.".utf8))
    // One playable note on the first row/channel, using sample one.
    data[1084] = 0x11
    data[1085] = 0xAC
    data[1086] = 0x10
    for index in 2108..<data.count {
        data[index] = UInt8((index * 37) & 0xFF)
    }
    return Data(data)
}
