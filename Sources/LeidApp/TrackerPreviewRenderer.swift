import AppKit
import Foundation
import OSLog

@MainActor
final class TrackerPreviewRenderer: NSViewController {
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "TrackerPreview")
    private let playback: TrackerModulePlaybackSession
    private let titleLabel = NSTextField(labelWithString: "")
    private let formatLabel = NSTextField(labelWithString: "")
    private let detailsLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "Loading module…")
    private let timeLabel = NSTextField(labelWithString: "0:00 / —")
    private let progressSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let playPauseButton = NSButton(title: "Play", target: nil, action: nil)
    private let stopButton = NSButton(title: "Stop", target: nil, action: nil)
    private var loadTask: Task<Void, Never>?
    private var moduleReadTask: Task<Data, any Error>?
    private var tickerTask: Task<Void, Never>?
    private var currentRequestID: UUID?
    private var isPermanentlyDisposed = false
    var isDisposed: Bool { isPermanentlyDisposed }

    init(playback: TrackerModulePlaybackSession = TrackerModulePlaybackSession()) {
        self.playback = playback
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = ImagePreviewContentController.canvasColor.cgColor

        titleLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        titleLabel.textColor = .labelColor
        formatLabel.font = .systemFont(ofSize: 13, weight: .medium)
        formatLabel.textColor = .secondaryLabelColor
        detailsLabel.font = .systemFont(ofSize: 12)
        detailsLabel.textColor = .tertiaryLabelColor
        detailsLabel.maximumNumberOfLines = 2
        statusLabel.font = .systemFont(ofSize: 13)
        statusLabel.textColor = .secondaryLabelColor
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        timeLabel.textColor = .secondaryLabelColor
        progressSlider.isContinuous = false
        progressSlider.target = self
        progressSlider.action = #selector(seekFromSlider(_:))
        playPauseButton.target = self
        playPauseButton.action = #selector(togglePlayback(_:))
        stopButton.target = self
        stopButton.action = #selector(stopPlayback(_:))

        let controls = NSStackView(views: [playPauseButton, stopButton])
        controls.orientation = .horizontal
        controls.spacing = 10
        controls.alignment = .centerY
        let progress = NSStackView(views: [progressSlider, timeLabel])
        progress.orientation = .horizontal
        progress.spacing = 12
        progress.alignment = .centerY
        progressSlider.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [titleLabel, formatLabel, detailsLabel, progress, controls, statusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 42),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -42),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            progress.widthAnchor.constraint(equalTo: stack.widthAnchor),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 30)
        ])
        view = root
    }

    func activate(dataURL: URL, resourceName: String, requestID: UUID) {
        guard !isPermanentlyDisposed else { return }
        logger.info("tracker_renderer_activated id=\(requestID.uuidString, privacy: .public)")
        currentRequestID = requestID
        loadTask?.cancel()
        moduleReadTask?.cancel()
        moduleReadTask = nil
        tickerTask?.cancel()
        titleLabel.stringValue = resourceName
        formatLabel.stringValue = "Tracker module"
        detailsLabel.stringValue = ""
        statusLabel.stringValue = "Loading module…"
        playPauseButton.title = "Play"
        playPauseButton.isEnabled = false
        stopButton.isEnabled = false
        progressSlider.isEnabled = false
        progressSlider.doubleValue = 0
        timeLabel.stringValue = "0:00 / —"

        let previousTask = loadTask
        loadTask = Task { [weak self] in
            await previousTask?.value
            guard let self, self.currentRequestID == requestID, !Task.isCancelled else { return }
            await self.playback.beginRequest(requestID)
            do {
                let readTask = Task.detached(priority: .userInitiated) {
                    try Self.readBoundedModule(at: dataURL)
                }
                self.moduleReadTask = readTask
                let moduleData = try await readTask.value
                if self.currentRequestID == requestID { self.moduleReadTask = nil }
                guard self.currentRequestID == requestID, !Task.isCancelled else { return }
                try await self.playback.load(moduleData: moduleData, resourceName: resourceName, requestID: requestID)
                guard self.currentRequestID == requestID, !Task.isCancelled else { return }
                try await self.playback.play(for: requestID)
                await self.refresh(requestID: requestID)
                self.startTicker(for: requestID)
            } catch is CancellationError {
                self.logger.debug("tracker_load_cancelled id=\(requestID.uuidString, privacy: .public)")
                return
            } catch {
                guard self.currentRequestID == requestID else { return }
                await self.playback.failRequest(requestID, message: error.localizedDescription)
                self.statusLabel.stringValue = error.localizedDescription
                self.playPauseButton.title = "Play"
                self.logger.error("tracker_preview_load_failed id=\(requestID.uuidString, privacy: .public) error=\(error.localizedDescription, privacy: .private)")
                await self.refresh(requestID: requestID)
            }
        }
    }

    func deactivate() async {
        let previousRequestID = currentRequestID
        currentRequestID = nil
        loadTask?.cancel()
        moduleReadTask?.cancel()
        moduleReadTask = nil
        tickerTask?.cancel()
        await loadTask?.value
        loadTask = nil
        tickerTask = nil
        await playback.endRequest()
        if let previousRequestID {
            logger.info("tracker_renderer_deactivated id=\(previousRequestID.uuidString, privacy: .public)")
        }
    }

    func dispose() async {
        guard !isPermanentlyDisposed else { return }
        isPermanentlyDisposed = true
        currentRequestID = nil
        loadTask?.cancel()
        moduleReadTask?.cancel()
        moduleReadTask = nil
        tickerTask?.cancel()
        await loadTask?.value
        await playback.dispose()
        loadTask = nil
        tickerTask = nil
        logger.info("tracker_renderer_disposed")
    }

    func togglePlayback() {
        guard let requestID = currentRequestID else { return }
        Task {
            let snapshot = await playback.snapshot()
            guard currentRequestID == requestID else { return }
            do {
                if snapshot.state == .playing { await playback.pause(for: requestID) }
                else { try await playback.play(for: requestID) }
            } catch {
                guard currentRequestID == requestID else { return }
                statusLabel.stringValue = error.localizedDescription
            }
            await refresh(requestID: requestID)
            guard currentRequestID == requestID else { return }
            if (await playback.snapshot()).state == .playing { startTicker(for: requestID) }
            else { tickerTask?.cancel(); tickerTask = nil }
        }
    }

    func stopPlayback() {
        guard let requestID = currentRequestID else { return }
        Task {
            await playback.stop(for: requestID)
            guard currentRequestID == requestID else { return }
            tickerTask?.cancel()
            tickerTask = nil
            await refresh(requestID: requestID)
        }
    }

    func seek(by deltaMilliseconds: Int) {
        guard let requestID = currentRequestID else { return }
        Task {
            let snapshot = await playback.snapshot()
            guard currentRequestID == requestID else { return }
            do { try await playback.seek(to: snapshot.positionMilliseconds + deltaMilliseconds, for: requestID) }
            catch {
                guard currentRequestID == requestID else { return }
                statusLabel.stringValue = error.localizedDescription
            }
            await refresh(requestID: requestID)
            guard currentRequestID == requestID else { return }
            if (await playback.snapshot()).state == .playing { startTicker(for: requestID) }
        }
    }

    private func startTicker(for requestID: UUID) {
        guard currentRequestID == requestID else { return }
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled, self.currentRequestID == requestID else { return }
                await self.refresh(requestID: requestID)
                if (await self.playback.snapshot()).state != .playing { return }
            }
        }
    }

    private func refresh(requestID: UUID) async {
        let snapshot = await playback.snapshot()
        guard currentRequestID == requestID else { return }
        if let metadata = snapshot.metadata {
            titleLabel.stringValue = metadata.title
            formatLabel.stringValue = "\(metadata.format) · \(metadata.resourceName)"
            detailsLabel.stringValue = "\(metadata.channelCount) channels · \(metadata.patternCount) patterns · \(metadata.sampleCount) samples · \(metadata.instrumentCount) instruments"
            let duration = metadata.durationMilliseconds
            if let duration, duration > 0 {
                progressSlider.maxValue = Double(duration)
                progressSlider.doubleValue = Double(min(snapshot.positionMilliseconds, duration))
                timeLabel.stringValue = "\(Self.time(snapshot.positionMilliseconds)) / \(Self.time(duration))"
            }
        }
        playPauseButton.title = snapshot.state == .playing ? "Pause" : "Play"
        playPauseButton.isEnabled = [.ready, .playing, .paused, .stopped, .completed].contains(snapshot.state)
        stopButton.isEnabled = [.ready, .playing, .paused, .stopped, .completed].contains(snapshot.state)
        progressSlider.isEnabled = snapshot.metadata?.durationMilliseconds.map { $0 > 0 } ?? false
        statusLabel.stringValue = snapshot.unavailableMessage ?? Self.status(snapshot.state)
    }

    @objc private func togglePlayback(_ sender: Any?) { togglePlayback() }
    @objc private func stopPlayback(_ sender: Any?) { stopPlayback() }

    @objc private func seekFromSlider(_ sender: NSSlider) {
        guard let requestID = currentRequestID else { return }
        // Capture the thumb value before the asynchronous actor hop. A ticker
        // refresh during that hop must not replace the user's chosen target.
        let targetMilliseconds = Int(sender.doubleValue)
        tickerTask?.cancel()
        tickerTask = nil
        Task {
            let priorState = await playback.snapshot().state
            guard currentRequestID == requestID else { return }
            do { try await playback.seek(to: targetMilliseconds, for: requestID) }
            catch {
                guard currentRequestID == requestID else { return }
                statusLabel.stringValue = error.localizedDescription
            }
            await refresh(requestID: requestID)
            if priorState == .playing { startTicker(for: requestID) }
        }
    }

    nonisolated private static func readBoundedModule(at url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else {
            throw TrackerPlaybackError.unavailable("The selected module is not a regular file.")
        }
        if let size = values.fileSize, size > TrackerPlaybackLimits.maximumModuleBytes {
            throw TrackerPlaybackError.unavailable("The module exceeds Leið's 32 MiB input limit.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        data.reserveCapacity(min(values.fileSize ?? 64 * 1024, TrackerPlaybackLimits.maximumModuleBytes))
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: min(64 * 1024, TrackerPlaybackLimits.maximumModuleBytes + 1 - data.count)), !chunk.isEmpty else { break }
            if chunk.count > TrackerPlaybackLimits.maximumModuleBytes - data.count {
                throw TrackerPlaybackError.unavailable("The module exceeds Leið's 32 MiB input limit.")
            }
            data.append(chunk)
        }
        try Task.checkCancellation()
        guard !data.isEmpty else { throw TrackerPlaybackError.unavailable("The module file is empty.") }
        return data
    }

    private static func status(_ state: TrackerPlaybackState) -> String {
        switch state {
        case .loading: "Loading module…"
        case .ready: "Ready"
        case .playing: "Playing"
        case .paused: "Paused"
        case .stopped: "Stopped"
        case .completed: "Playback complete"
        case .unavailable: "This module is unavailable."
        }
    }

    private static func time(_ milliseconds: Int) -> String {
        let seconds = max(0, milliseconds) / 1_000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
