import AppKit
import AVKit
import MediaPlayer
import Observation
import UniformTypeIdentifiers

/// One playable file: a single download, or one song of an album.
struct Track: Identifiable, Equatable, Sendable {
    let url: URL
    let title: String
    var source = ""
    var artwork: URL?
    /// Tracks of the same download (an album or playlist) share this.
    var group = UUID()

    var id: URL { url }
    var isAudio: Bool { UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true }
}

/// One in-app player shared by every view, the menu bar and the media keys.
@MainActor @Observable
final class Player {
    enum Repeat: String { case off, all, one }

    private(set) var track: Track?
    /// Everything lined up, in playing order, including what has already played.
    private(set) var queue: [Track] = []
    private(set) var isPlaying = false
    /// Seconds into the current file, and its length (0 until known).
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    /// Width ÷ height of the current video.
    private(set) var aspectRatio: Double = 16 / 9
    private(set) var shuffle = false
    /// The video fills the window instead of sitting in the side pane.
    private(set) var isTheater = false

    var repeatMode: Repeat { didSet { defaults.set(repeatMode.rawValue, forKey: "playerRepeat") } }
    var volume: Double {
        didSet {
            avPlayer.volume = Float(volume)
            if volume > 0 { isMuted = false }
            defaults.set(volume, forKey: "playerVolume")
        }
    }
    var isMuted = false { didSet { avPlayer.isMuted = isMuted } }
    var speed: Double {
        didSet {
            avPlayer.defaultRate = Float(speed)
            if isPlaying { avPlayer.rate = Float(speed) }
            defaults.set(speed, forKey: "playerSpeed")
            publishNowPlaying()
        }
    }
    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    var url: URL? { track?.url }
    var title: String { track?.title ?? "" }
    var isAudio: Bool { track?.isAudio ?? false }
    var upNext: [Track] { index.map { Array(queue[($0 + 1)...]) } ?? [] }
    var hasNext: Bool { !upNext.isEmpty || (repeatMode == .all && queue.count > 1) }

    @ObservationIgnored let avPlayer = AVPlayer()
    @ObservationIgnored private(set) lazy var surface = VideoSurface(player: avPlayer)
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var commandsReady = false
    @ObservationIgnored private var nowPlayingArtwork: MPMediaItemArtwork?
    /// The queue as it was before shuffling.
    @ObservationIgnored private var originalQueue: [Track] = []
    /// Bumped on every play request, so a slow load can tell it has been overtaken by a newer one.
    @ObservationIgnored private var request = 0

    private var index: Int? { track.flatMap { t in queue.firstIndex { $0.url == t.url } } }

    init() {
        repeatMode = Repeat(rawValue: defaults.string(forKey: "playerRepeat") ?? "") ?? .off
        volume = defaults.object(forKey: "playerVolume") as? Double ?? 1
        speed = defaults.object(forKey: "playerSpeed") as? Double ?? 1
        avPlayer.volume = Float(volume)
        avPlayer.defaultRate = Float(speed)

        // Track the real state, so pausing from picture in picture keeps our buttons in sync.
        statusObservation = avPlayer.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            let playing = p.timeControlStatus != .paused
            Task { @MainActor in
                guard let self, self.isPlaying != playing else { return }
                self.isPlaying = playing
                self.publishNowPlaying()
            }
        }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                             object: nil, queue: .main) { [weak self] note in
            let finished = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let current = self.avPlayer.currentItem, finished == ObjectIdentifier(current) else { return }
                self.reachedEnd()
            }
        }
    }

    private func tick(_ time: CMTime) {
        guard track != nil else { return }
        if time.seconds.isFinite { position = time.seconds }
        if let d = avPlayer.currentItem?.duration.seconds, d.isFinite, d > 0, d != duration {
            duration = d
            publishNowPlaying()
        }
    }

    // MARK: Starting playback

    /// Plays `tracks[start]` and lines up the rest.
    func play(_ tracks: [Track], startingAt start: Int = 0) {
        guard tracks.indices.contains(start) else { return }
        var seen = Set<URL>()
        let first = tracks[start]
        // The same file can be listed twice (an album downloaded again); the one that was clicked counts.
        let chosen = Set(tracks.filter { $0.group == first.group }.map(\.url))
        let unique = tracks.filter { ($0.group == first.group || !chosen.contains($0.url)) && seen.insert($0.url).inserted }
        load(first) { player in
            player.originalQueue = unique
            player.queue = player.shuffle ? player.shuffled(unique, keepingFirst: first) : unique
        }
    }

    /// Jumps to a track that is already in the queue.
    func jump(to track: Track) { load(track) }

    func next() { advance(by: 1, wrapping: repeatMode == .all) }

    /// Like every player: goes back to the start first, and to the previous track when already there.
    func previous() {
        if position > 3 || index == nil || index == 0 { seek(to: 0) } else { advance(by: -1, wrapping: false) }
    }

    /// `direction` is set when moving through the queue, where an unplayable file is skipped instead of opened elsewhere.
    private func load(_ new: Track, direction: Int = 0, onStart: ((Player) -> Void)? = nil) {
        request += 1
        let mine = request
        Task {
            // AVFoundation can't play webm/mkv, which yt-dlp often produces; hand those to the default app.
            let asset = AVURLAsset(url: new.url)
            let playable = (try? await asset.load(.isPlayable)) == true
            var ratio = 16.0 / 9
            if playable, !new.isAudio, let video = try? await asset.loadTracks(withMediaType: .video).first,
               let (size, transform) = try? await video.load(.naturalSize, .preferredTransform) {
                let shown = size.applying(transform)
                if shown.height != 0 { ratio = abs(shown.width / shown.height) }
            }
            guard mine == request else { return }   // the user has already picked something else
            guard playable else {
                if direction == 0, !FileManager.default.fileExists(atPath: new.url.path) {
                    removeFromQueue(new)
                    NSSound.beep()
                } else if direction != 0 {
                    skipUnplayable(new, direction: direction)
                } else {
                    avPlayer.pause()
                    NSWorkspace.shared.open(new.url)
                }
                return
            }
            onStart?(self)
            avPlayer.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            track = new
            aspectRatio = ratio
            position = 0
            duration = 0
            isTheater = !new.isAudio && defaults.bool(forKey: "playerTheater")
            nowPlayingArtwork = nil
            avPlayer.play()
            prepareCommands()
            publishNowPlaying()
            loadArtwork(for: new)
        }
    }

    private func skipUnplayable(_ bad: Track, direction: Int) {
        guard let i = queue.firstIndex(of: bad) else { return }
        move(from: i, by: direction, wrapping: direction > 0 && repeatMode == .all)
    }

    private func advance(by step: Int, wrapping: Bool) {
        if let index { move(from: index, by: step, wrapping: wrapping) }
    }

    private func move(from index: Int, by step: Int, wrapping: Bool) {
        var target = index + step
        if wrapping { target = (target + queue.count) % queue.count }
        guard queue.indices.contains(target) else { return }
        if queue[target] == track {   // everything else was skipped: this one starts over
            seek(to: 0)
            avPlayer.play()
        } else {
            load(queue[target], direction: step)
        }
    }

    /// Music plays on, and so does an album or playlist. A video on its own just ends.
    private func reachedEnd() {
        if repeatMode == .one {
            seek(to: 0)
            avPlayer.play()
            return
        }
        guard let track else { return }
        let following = upNext.first ?? (repeatMode == .all ? queue.first : nil)
        guard let following, following.group == track.group || (following.isAudio && track.isAudio) else { return }
        if following == track { seek(to: 0); avPlayer.play() } else { next() }
    }

    // MARK: Controls

    func toggle() {
        if isPlaying { avPlayer.pause(); return }
        guard let url, FileManager.default.fileExists(atPath: url.path) else { stop(); return }
        if let item = avPlayer.currentItem, item.currentTime() >= item.duration {
            avPlayer.seek(to: .zero) // finished: play again from the start
        }
        avPlayer.play()
    }

    func pause() { avPlayer.pause() }

    func seek(to seconds: Double) {
        let target = max(0, duration > 0 ? min(seconds, duration) : seconds)
        position = target
        avPlayer.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        publishNowPlaying()
    }

    func skip(_ seconds: Double) { seek(to: position + seconds) }

    func toggleShuffle() {
        shuffle.toggle()
        guard let track else { return }
        queue = shuffle ? shuffled(originalQueue, keepingFirst: track) : originalQueue
    }

    private func shuffled(_ tracks: [Track], keepingFirst first: Track) -> [Track] {
        [first] + tracks.filter { $0 != first }.shuffled()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode { case .off: .all; case .all: .one; case .one: .off }
    }

    func removeFromQueue(_ removed: Track) {
        guard removed != track else { return }
        queue.removeAll { $0 == removed }
        originalQueue.removeAll { $0 == removed }
    }

    /// Forgets files that are no longer in the download list, and stops if one of them is playing.
    func keepOnly(_ files: Set<URL>) {
        if let url, !files.contains(url) { stop(); return }
        queue.removeAll { !files.contains($0.url) }
        originalQueue.removeAll { !files.contains($0.url) }
    }

    /// Remembered, so the next video opens the same way.
    func setTheater(_ on: Bool) {
        guard track != nil, !isAudio else { return }
        isTheater = on
        defaults.set(on, forKey: "playerTheater")
    }

    /// Pauses here and hands the file to the default app.
    func openInDefaultApp() {
        guard let url else { return }
        avPlayer.pause()
        NSWorkspace.shared.open(url)
    }

    func stop() {
        request += 1
        avPlayer.pause()
        avPlayer.replaceCurrentItem(with: nil)
        track = nil
        queue = []
        originalQueue = []
        isTheater = false
        position = 0
        duration = 0
        nowPlayingArtwork = nil
        publishNowPlaying()
    }

    // MARK: Media keys and Control Center

    private func prepareCommands() {
        guard !commandsReady else { return }
        commandsReady = true
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in if let self, self.track != nil { action(self) } }
                return .success
            }
        }
        on(center.playCommand) { if !$0.isPlaying { $0.toggle() } }
        on(center.pauseCommand) { $0.pause() }
        on(center.togglePlayPauseCommand) { $0.toggle() }
        on(center.nextTrackCommand) { $0.next() }
        on(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func publishNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.source,
            MPNowPlayingInfoPropertyMediaType: (track.isAudio ? MPNowPlayingInfoMediaType.audio : .video).rawValue,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let nowPlayingArtwork { info[MPMediaItemPropertyArtwork] = nowPlayingArtwork }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }

    private func loadArtwork(for track: Track) {
        guard let url = track.artwork else { return }
        Task {
            guard let data = try? await URLSession.shared.data(from: url).0, self.track == track,
                  let artwork = Self.artwork(from: data) else { return }
            nowPlayingArtwork = artwork
            publishNowPlaying()
        }
    }

    /// Nonisolated because the system asks for the picture on a queue of its own.
    private nonisolated static func artwork(from data: Data) -> MPMediaItemArtwork? {
        guard let size = NSImage(data: data)?.size, size.width > 0 else { return nil }
        return MPMediaItemArtwork(boundsSize: size) { _ in NSImage(data: data) ?? NSImage() }
    }
}

/// The one view that shows video. It moves between the side pane and the theater, so switching never
/// interrupts the picture, and it owns picture in picture.
@MainActor
final class VideoSurface: NSView, @preconcurrency AVPictureInPictureControllerDelegate {
    private let playerLayer: AVPlayerLayer
    private var pictureInPicture: AVPictureInPictureController?

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
        if AVPictureInPictureController.isPictureInPictureSupported() {
            pictureInPicture = AVPictureInPictureController(playerLayer: playerLayer)
            pictureInPicture?.delegate = self
        }
        setAccessibilityLabel("Video")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var canPictureInPicture: Bool { pictureInPicture != nil }

    func togglePictureInPicture() {
        guard let pictureInPicture else { return }
        if pictureInPicture.isPictureInPictureActive {
            pictureInPicture.stopPictureInPicture()
        } else {
            pictureInPicture.startPictureInPicture()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        done(true)
    }
}
