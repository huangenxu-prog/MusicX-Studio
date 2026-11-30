import AVFoundation
import Combine
import MediaPlayer
import Foundation
import UIKit

extension Notification.Name {
    static let musicXRemoteNextTrack = Notification.Name("MusicXRemoteNextTrack")
    static let musicXRemotePreviousTrack = Notification.Name("MusicXRemotePreviousTrack")
    static let musicXPlaybackDidFinish = Notification.Name("MusicXPlaybackDidFinish")
    static let musicXPlaybackFailed = Notification.Name("MusicXPlaybackFailed")
}

@MainActor
final class PlayerStore: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var playbackDiagnostics = "等待播放"

    private let player = AVPlayer()
    private var currentStreamURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []
    private var trackTitle = "MusicX"
    private var trackArtist = "本地音乐"
    private var wantsPlayback = false
    private var hasPublishedDuration = false
    private var publishesNowPlayingInfo = true
    private var trackAlbum: String?
    private var artworkImage: UIImage?
    private var artworkTask: Task<Void, Never>?
    private var artworkRequestID = UUID()
    private var seekRequestID = UUID()
    private var playerStatusObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var bufferStartedAt: Date?

    private func logBufferEnd(_ result: String) {
        guard let started = bufferStartedAt else { return }
        bufferStartedAt = nil
        let elapsed = Date().timeIntervalSince(started)
        guard elapsed >= 1 else { return }
        MusicSourceDiagnostics.shared.record(
            event: "playback-buffer", source: activePlaybackDiagnosticSource,
            provider: "avplayer", duration: elapsed, result: result,
            detail: "playback_id=\(activePlaybackDiagnosticID ?? "unknown"); position=\(currentTime)"
        )
    }

    var diagnosticFileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MusicX-Playback-Diagnostics.txt")
    }

    private func recordDiagnostic(_ event: String) {
        let session = AVAudioSession.sharedInstance()
        let itemStatus = player.currentItem?.status.rawValue ?? -1
        let timeStatus = player.timeControlStatus.rawValue
        let seconds = player.currentTime().seconds
        let route = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(event) | player=\(timeStatus) item=\(itemStatus) time=\(seconds.isFinite ? String(format: "%.1f", seconds) : "n/a") wants=\(wantsPlayback) session=\(session.category.rawValue)/\(session.mode.rawValue) otherAudio=\(session.isOtherAudioPlaying) route=\(route)\n"
        playbackDiagnostics = "\(event) · player \(timeStatus) / item \(itemStatus)"
        if !FileManager.default.fileExists(atPath: diagnosticFileURL.path) {
            FileManager.default.createFile(atPath: diagnosticFileURL.path, contents: nil)
        }
        if let handle = try? FileHandle(forWritingTo: diagnosticFileURL) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            try? handle.close()
        }
    }

    private func observeCurrentItem(_ item: AVPlayerItem) {
        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                let error = item.error?.localizedDescription ?? "no-error"
                guard let self, item === self.player.currentItem else { return }
                self.recordDiagnostic("item-status=\(item.status.rawValue) \(error)")
                if item.status == .failed {
                    if let diagnosticID = self.activePlaybackDiagnosticID {
                        let elapsed = self.activePlaybackRequestedAt.map { Date().timeIntervalSince($0) } ?? 0
                        MusicSourceDiagnostics.shared.record(
                            event: "playback-item-failed", source: self.activePlaybackDiagnosticSource,
                            provider: "avplayer", duration: elapsed,
                            result: "failed",
                            detail: "playback_id=\(diagnosticID); error=\(error)"
                        )
                    }
                    let shouldAdvanceQueue = self.wantsPlayback
                    self.wantsPlayback = false
                    self.player.pause()
                    self.isPlaying = false
                    self.isBuffering = false
                    self.errorMessage = item.error?.localizedDescription ?? "歌曲加载失败，请尝试重新播放"
                    self.recordDiagnostic("playback-failed \(error)")
                    self.updateNowPlayingInfo()
                    if shouldAdvanceQueue {
                        NotificationCenter.default.post(name: .musicXPlaybackFailed, object: item)
                    }
                }
            }
        }
    }

    init() {
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        UIApplication.shared.beginReceivingRemoteControlEvents()
        configureAudioSession()
        configureRemoteCommands()
        playerStatusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.recordDiagnostic("player-time-control=\(player.timeControlStatus.rawValue)")
                let shouldBePlaying = self.wantsPlayback && player.timeControlStatus == .playing
                let shouldBeBuffering = self.wantsPlayback && player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if shouldBeBuffering {
                    if self.bufferStartedAt == nil {
                        self.bufferStartedAt = Date()
                        MusicSourceDiagnostics.shared.record(
                            event: "playback-buffer", source: self.activePlaybackDiagnosticSource,
                            provider: "avplayer", duration: 0, result: "waiting",
                            detail: "playback_id=\(self.activePlaybackDiagnosticID ?? "unknown"); position=\(self.currentTime)"
                        )
                    }
                } else {
                    self.logBufferEnd(shouldBePlaying ? "resumed" : "ended")
                }
                self.isBuffering = shouldBeBuffering
                if self.isPlaying != shouldBePlaying {
                    self.isPlaying = shouldBePlaying
                    if shouldBePlaying {
                        self.errorMessage = nil
                        if !self.didRecordPlaybackStart,
                           let diagnosticID = self.activePlaybackDiagnosticID,
                           let requestedAt = self.activePlaybackRequestedAt {
                            self.didRecordPlaybackStart = true
                            MusicSourceDiagnostics.shared.record(
                                event: "playback-started", source: self.activePlaybackDiagnosticSource,
                                provider: "studio-server", duration: Date().timeIntervalSince(requestedAt),
                                result: "playing",
                                detail: "playback_id=\(diagnosticID); marker=timeControlStatus.playing"
                            )
                        }
                    }
                    self.updateNowPlayingInfo()
                }
            }
        }
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: nil, queue: .main) { [weak self] note in
            Task { @MainActor [weak self] in
                guard let self, let item = note.object as? AVPlayerItem,
                      item === self.player.currentItem, self.wantsPlayback else { return }
                MusicSourceDiagnostics.shared.record(
                    event: "playback-stalled", source: self.activePlaybackDiagnosticSource,
                    provider: "avplayer", duration: 0, result: "stalled",
                    detail: "playback_id=\(self.activePlaybackDiagnosticID ?? "unknown"); position=\(self.currentTime)"
                )
            }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recordDiagnostic("app-did-enter-background") }
        })
        lifecycleObservers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recordDiagnostic("app-will-enter-foreground") }
        })
        lifecycleObservers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = rawReason.map(String.init) ?? "unknown"
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.recordDiagnostic("audio-route-change=\(reason)")
                if rawReason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                   self.wantsPlayback {
                    self.recordDiagnostic("audio-route-change-pause")
                    self.pause()
                }
            }
        })
        lifecycleObservers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.recordDiagnostic("media-services-reset")
                self.configureAudioSession()
                if self.wantsPlayback { self.resume() }
            }
        })

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            // Bind this tick to the item that produced it. The MainActor task may run
            // after a track change, in which case the old timestamp must be discarded.
            guard let observedItem = self?.player.currentItem else { return }
            Task { @MainActor [weak self, weak observedItem] in
                guard let self, let observedItem,
                      self.player.currentItem === observedItem else { return }
                self.currentTime = max(0, time.seconds.isFinite ? time.seconds : 0)
                let seconds = observedItem.duration.seconds
                self.duration = seconds.isFinite ? max(0, seconds) : 0

                // Publish duration once it becomes available. Do not continuously
                // overwrite elapsed time; iOS advances the lock-screen timeline itself.
                if self.duration > 0 && !self.hasPublishedDuration {
                    self.hasPublishedDuration = true
                    self.updateNowPlayingInfo()
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                guard let self,
                      let item = notification.object as? AVPlayerItem,
                      item === self.player.currentItem,
                      self.wantsPlayback else { return }
                self.wantsPlayback = false
                self.isPlaying = false
                self.currentTime = self.duration
                self.updateNowPlayingInfo()
                NotificationCenter.default.post(name: .musicXPlaybackDidFinish, object: item)
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleAudioInterruption(notification)
            }
        }
    }

    private func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
            errorMessage = nil
        } catch {
            errorMessage = "音频会话初始化失败：\(error.localizedDescription)"
        }
    }

    private func handleAudioInterruption(_ notification: Notification) {
        guard
            let userInfo = notification.userInfo,
            let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else { return }

        switch type {
        case .began:
            recordDiagnostic("audio-interruption-began")
            // Keep playback intent for a possible system-approved resume, but
            // stop presenting the interrupted stream as actively buffering.
            isPlaying = false
            isBuffering = false
            updateNowPlayingInfo()
        case .ended:
            recordDiagnostic("audio-interruption-ended")
            let rawOptions = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if wantsPlayback && options.contains(.shouldResume) {
                resume()
            }
        @unknown default:
            break
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        let play = center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.resume() }
            return .success
        }
        remoteTargets.append((center.playCommand, play))

        let pause = center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        remoteTargets.append((center.pauseCommand, pause))

        let toggle = center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayback() }
            return .success
        }
        remoteTargets.append((center.togglePlayPauseCommand, toggle))

        let position = center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor [weak self] in self?.seek(to: event.positionTime) }
            return .success
        }
        remoteTargets.append((center.changePlaybackPositionCommand, position))

        let next = center.nextTrackCommand.addTarget { _ in
            NotificationCenter.default.post(name: .musicXRemoteNextTrack, object: nil)
            return .success
        }
        remoteTargets.append((center.nextTrackCommand, next))

        let previous = center.previousTrackCommand.addTarget { _ in
            NotificationCenter.default.post(name: .musicXRemotePreviousTrack, object: nil)
            return .success
        }
        remoteTargets.append((center.previousTrackCommand, previous))

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = false
        center.previousTrackCommand.isEnabled = false
    }

    func setNowPlayingPublishing(_ enabled: Bool) {
        publishesNowPlayingInfo = enabled
        if enabled { updateNowPlayingInfo() }
        else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil }
    }

    private var activePlaybackDiagnosticID: String?
    private var activePlaybackRequestedAt: Date?
    private var activePlaybackDiagnosticSource = "unknown"
    private var didRecordPlaybackStart = false

    func play(url: URL, title: String, artist: String, album: String? = nil,
              artworkURL: URL? = nil, artworkSong: MusicSong? = nil,
              diagnosticID: String? = nil, requestedAt: Date? = nil,
              diagnosticSource: String? = nil, startAt: TimeInterval = 0) {
        logBufferEnd("replaced")
        errorMessage = nil
        activePlaybackDiagnosticID = diagnosticID
        activePlaybackRequestedAt = requestedAt
        activePlaybackDiagnosticSource = diagnosticSource ?? "unknown"
        didRecordPlaybackStart = false
        seekRequestID = UUID()
        trackTitle = title
        trackArtist = artist
        trackAlbum = album
        // Publish a visible fallback immediately; replace it with the real cover as soon as metadata resolves.
        artworkImage = defaultNowPlayingArtwork()
        artworkTask?.cancel()
        artworkRequestID = UUID()
        let requestID = artworkRequestID
        if artworkURL != nil || artworkSong != nil {
            artworkTask = Task { [weak self] in
                let data: Data?
                if let artworkSong {
                    data = await StudioArtworkRepository.shared.data(for: artworkSong, priority: true)
                } else if let artworkURL {
                    data = await StudioArtworkRepository.shared.data(for: artworkURL)
                } else { data = nil }
                guard !Task.isCancelled, let self, self.artworkRequestID == requestID,
                      let data, let image = UIImage(data: data) else { return }
                self.artworkImage = image
                self.updateNowPlayingInfo()
            }
        }
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = true
        MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = true
        wantsPlayback = true
        hasPublishedDuration = false
        configureAudioSession()
        currentStreamURL = url
        let item = AVPlayerItem(url: url)
        observeCurrentItem(item)
        player.replaceCurrentItem(with: item)
        currentTime = 0
        duration = 0
        isPlaying = false
        isBuffering = true
        recordDiagnostic("play-request")
        if startAt.isFinite && startAt > 0 {
            item.seek(to: CMTime(seconds: startAt, preferredTimescale: 600),
                      toleranceBefore: .zero, toleranceAfter: .zero) { [weak self, weak item] finished in
                Task { @MainActor in
                    guard let self, let item, self.player.currentItem === item else { return }
                    if finished { self.currentTime = startAt }
                    if self.wantsPlayback { self.player.playImmediately(atRate: 1.0) }
                    self.updateNowPlayingInfo()
                }
            }
        } else {
            player.playImmediately(atRate: 1.0)
        }
        updateNowPlayingInfo()
    }

    /// Pause the current stream while retaining its AVPlayer item and Now Playing ownership.
    /// Used while resolving the next track so the previous song does not continue underneath.
    func isCurrentItem(_ item: AVPlayerItem) -> Bool {
        player.currentItem === item
    }

    func pauseForTrackChange() {
        logBufferEnd("track-change")
        wantsPlayback = false
        player.pause()
        isPlaying = false
        isBuffering = false
        // The selected track has changed, but its new AVPlayerItem is not ready.
        // Do not expose the previous item's elapsed time or duration meanwhile.
        currentTime = 0
        duration = 0
        hasPublishedDuration = false
        updateNowPlayingInfo()
    }

    func resume() {
        guard player.currentItem != nil else {
            errorMessage = "当前歌曲暂不可播放"
            return
        }
        if duration > 0 && currentTime >= duration {
            if replayCurrentTrack() { return }
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            errorMessage = "无法恢复音频会话：\(error.localizedDescription)"
            return
        }
        wantsPlayback = true
        recordDiagnostic("resume-request")
        player.playImmediately(atRate: 1.0)
        isPlaying = false
        isBuffering = true
        errorMessage = nil
        updateNowPlayingInfo()
    }

    func pause() {
        logBufferEnd("paused")
        wantsPlayback = false
        player.pause()
        isPlaying = false
        isBuffering = false
        currentTime = max(0, player.currentTime().seconds.isFinite ? player.currentTime().seconds : currentTime)
        updateNowPlayingInfo()
    }

    func togglePlayback() { wantsPlayback ? pause() : resume() }

    /// End-of-item notifications are needed for every repeat mode. Do not set
    /// .none here: that leaves some streams parked at EOF without a new item.
    func setRepeatOneEnabled(_ enabled: Bool) {
        player.actionAtItemEnd = .pause
        recordDiagnostic(enabled ? "repeat-one-enabled" : "repeat-one-disabled")
    }

    /// Recreate a fresh AVPlayerItem from the selected stream on natural end.
    /// Seeking a completed network AVPlayerItem is not reliable on all providers.
    /// If this URL has expired, regular playback failure handling resolves a new URL.
    @discardableResult
    func replayCurrentTrack() -> Bool {
        guard let url = currentStreamURL, player.currentItem != nil else { return false }
        logBufferEnd("replay")
        seekRequestID = UUID()
        wantsPlayback = true
        isPlaying = false
        isBuffering = true
        errorMessage = nil
        currentTime = 0
        duration = 0
        hasPublishedDuration = false
        didRecordPlaybackStart = false
        configureAudioSession()
        let newItem = AVPlayerItem(url: url)
        observeCurrentItem(newItem)
        player.replaceCurrentItem(with: newItem)
        recordDiagnostic("repeat-one-new-item")
        player.playImmediately(atRate: 1.0)
        updateNowPlayingInfo()
        return true
    }

    func seek(to seconds: TimeInterval) {
        guard duration > 0, let item = player.currentItem else { return }
        let target = min(max(0, seconds), duration)
        seekRequestID = UUID()
        let requestID = seekRequestID
        item.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        ) { [weak self, weak item] finished in
            guard finished else { return }
            Task { @MainActor [weak self, weak item] in
                guard let self, let item,
                      self.player.currentItem === item,
                      self.seekRequestID == requestID else { return }
                self.currentTime = target
                self.updateNowPlayingInfo()
            }
        }
    }

    func stop(error: String? = nil) {
        logBufferEnd("stopped")
        if let error { errorMessage = error }
        wantsPlayback = false
        seekRequestID = UUID()
        player.pause()
        let oldItem = player.currentItem
        player.replaceCurrentItem(with: nil)
        oldItem?.cancelPendingSeeks()
        isPlaying = false
        isBuffering = false
        currentTime = 0
        duration = 0
        hasPublishedDuration = false
        artworkTask?.cancel()
        artworkImage = nil
        trackAlbum = nil
        MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = false
        MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func defaultNowPlayingArtwork() -> UIImage {
        if let bundled = UIImage(named: "player_cover") { return bundled }
        let size = CGSize(width: 256, height: 256)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor(red: 0.12, green: 0.22, blue: 0.42, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            if let note = UIImage(systemName: "music.note")?.withTintColor(.white.withAlphaComponent(0.92)) {
                note.draw(in: CGRect(x: 88, y: 78, width: 80, height: 100))
            }
        }
    }

    private func updateNowPlayingInfo() {
        guard publishesNowPlayingInfo else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: trackTitle,
            MPMediaItemPropertyArtist: trackArtist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let trackAlbum, !trackAlbum.isEmpty {
            info[MPMediaItemPropertyAlbumTitle] = trackAlbum
        }
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        let publishedArtwork = artworkImage ?? defaultNowPlayingArtwork()
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: publishedArtwork.size) { _ in publishedArtwork }
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    deinit {
        artworkTask?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        for (command, target) in remoteTargets { command.removeTarget(target) }
        playerStatusObservation = nil
        itemStatusObservation = nil
        for observer in lifecycleObservers { NotificationCenter.default.removeObserver(observer) }
    }
}
