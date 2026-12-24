import AVFoundation
import MediaPlayer
import Observation

/// Plays songs and videos from a queue, and answers the keyboard's media keys.
@MainActor @Observable
final class Player {
    enum Repeat { case off, all, one }

    private(set) var current: FileItem?
    private(set) var isPlaying = false
    private(set) var time = 0.0
    private(set) var duration = 0.0
    var volume = UserDefaults.standard.object(forKey: "volume") as? Double ?? 0.8 {
        didSet { avPlayer.volume = Float(volume); UserDefaults.standard.set(volume, forKey: "volume") }
    }
    var isShuffling = false { didSet { if isShuffling != oldValue { arrangeQueue() } } }
    var repeatMode = Repeat.off

    @ObservationIgnored let avPlayer = AVPlayer()
    @ObservationIgnored var onTrackChange: ((FileItem) -> Void)?
    @ObservationIgnored var onError: ((String) -> Void)?
    /// What Play starts when nothing is loaded.
    @ObservationIgnored var defaultSource: (() -> (item: FileItem, queue: [FileItem])?)?

    @ObservationIgnored private var source: [FileItem] = []
    /// `source`, shuffled if asked.
    @ObservationIgnored private var queue: [FileItem] = []
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?

    var isShowingVideo: Bool { current?.isVideo == true }

    init() {
        avPlayer.volume = Float(volume)
        avPlayer.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
        observers = [avPlayer.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in self?.syncPlaying() }
        }]
        NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let ended = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let item = self.avPlayer.currentItem, ended == ObjectIdentifier(item) else { return }
                self.finishTrack()
            }
        }
        connectMediaKeys()
    }

    // MARK: Transport

    func play(_ item: FileItem, in items: [FileItem]) {
        source = items.filter(\.isPlayable)
        load(item)
        arrangeQueue()
    }

    func togglePlay() {
        if current == nil {
            if let start = defaultSource?() { play(start.item, in: start.queue) }
        } else if isPlaying {
            avPlayer.pause()
        } else {
            avPlayer.play()
        }
    }

    func next() { advance(by: 1) }

    /// Restarts the track, or goes back one if it has only just begun.
    func previous() { if time > 3 { seek(to: 0) } else { advance(by: -1) } }

    func seek(to seconds: Double) {
        time = min(max(seconds, 0), duration)
        avPlayer.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        publishNowPlaying()
    }

    func stop() {
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        itemObserver = nil
        current = nil
        time = 0
        duration = 0
        publishNowPlaying()
    }

    private func advance(by step: Int) {
        guard let current, let index = queue.firstIndex(where: { $0.id == current.id }) else { return stop() }
        let target = index + step
        if queue.indices.contains(target) {
            load(queue[target])
        } else if repeatMode == .all, let wrapped = step > 0 ? queue.first : queue.last {
            load(wrapped)
        } else if step > 0 {
            stop()
        } else {
            seek(to: 0)
        }
    }

    private func finishTrack() {
        if repeatMode == .one {
            seek(to: 0)
            avPlayer.play()
        } else {
            advance(by: 1)
        }
    }

    private func load(_ source: FileItem) {
        var tagged = source
        if tagged.media == nil { tagged.media = MediaInfo(url: source.url) }
        let item = tagged
        let playerItem = AVPlayerItem(url: item.url)
        itemObserver = playerItem.observe(\.status) { [weak self] playerItem, _ in
            let failed = playerItem.status == .failed
            let length = playerItem.duration.seconds
            Task { @MainActor in
                guard let self, self.current?.id == item.id else { return }
                if failed {
                    self.stop()
                    self.onError?("“\(item.title)” can’t be played here. Its format may be unsupported or protected.")
                } else if length.isFinite, length > 0 {
                    self.duration = length
                    self.publishNowPlaying()
                }
            }
        }
        current = item
        time = 0
        duration = item.media?.duration ?? 0
        avPlayer.replaceCurrentItem(with: playerItem)
        avPlayer.play()
        publishNowPlaying()
        onTrackChange?(item)
    }

    private func arrangeQueue() {
        guard isShuffling else { queue = source; return }
        // The current track leads, so that everything else still gets its turn.
        let rest = source.filter { $0.id != current?.id }.shuffled()
        queue = source.filter { $0.id == current?.id } + rest
    }

    private func tick(_ seconds: Double) {
        if current != nil, seconds.isFinite, abs(seconds - time) > 0.05 { time = seconds }
    }

    private func syncPlaying() {
        let playing = avPlayer.timeControlStatus != .paused
        if isPlaying != playing { isPlaying = playing }
        publishNowPlaying()
    }

    // MARK: Media keys and Control Centre

    private func connectMediaKeys() {
        let center = MPRemoteCommandCenter.shared()
        func connect(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Player) -> Void) {
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        connect(center.playCommand) { $0.avPlayer.play() }
        connect(center.pauseCommand) { $0.avPlayer.pause() }
        connect(center.togglePlayPauseCommand) { $0.togglePlay() }
        connect(center.nextTrackCommand) { $0.next() }
        connect(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }

    private func publishNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: current.title,
            MPMediaItemPropertyArtist: current.media?.artist ?? "",
            MPMediaItemPropertyAlbumTitle: current.media?.album ?? "",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        center.playbackState = isPlaying ? .playing : .paused
    }
}

/// Song details as indexed by Spotlight, which is instant even for large libraries.
struct MediaInfo: Hashable, Sendable {
    var title = "", artist = "", album = "", genre = ""
    var track = 0
    var duration = 0.0

    init(_ entry: MDItem) {
        func value<T>(_ key: CFString) -> T? { MDItemCopyAttribute(entry, key) as? T }
        title = value(kMDItemTitle) ?? ""
        artist = (value(kMDItemAuthors) as [String]?)?.joined(separator: ", ") ?? ""
        album = value(kMDItemAlbum) ?? ""
        genre = value(kMDItemMusicalGenre) ?? ""
        track = value(kMDItemAudioTrackNumber) ?? 0
        duration = value(kMDItemDurationSeconds) ?? 0
    }

    init?(url: URL) {
        guard let entry = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        self.init(entry)
    }
}

func clockText(_ seconds: Double) -> String {
    let total = Int(max(0, seconds.isFinite ? seconds : 0))
    let tail = String(format: "%02d", total % 60)
    return total >= 3600 ? "\(total / 3600):\(String(format: "%02d", total / 60 % 60)):\(tail)" : "\(total / 60):\(tail)"
}
