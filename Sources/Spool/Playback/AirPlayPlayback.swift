import AVFoundation
import Combine

/// A single local item in Apple's player. For an uninterrupted queue we replace
/// its item on the same AVPlayer, because the AirPlay route belongs to the player.
@MainActor final class AirPlayPlayback {
    let source: AirPlaySource
    let player: AVPlayer
    let item: AVPlayerItem
    let duration: Double
    let audio: Tracks
    let subtitles: Tracks
    private var observers = Set<AnyCancellable>()
    private(set) var ended = false
    private var failedToFinish = false
    private var pendingSeek: UUID?
    private let silent: Bool

    struct Tracks {
        private let group: AVMediaSelectionGroup?
        private let options: [AVMediaSelectionOption]

        init(group: AVMediaSelectionGroup?, convertedText: Bool = false) {
            self.group = group
            // AVFoundation also offers a forced-cues-only variant of each
            // timed text track. Our converted tracks have no such cues.
            options = group?.options.filter {
                $0.isPlayable && !(convertedText && $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles))
            } ?? []
        }

        var choices: [MediaTrack] {
            options.enumerated().map { index, option in
                MediaTrack(id: String(index), label: option.displayName,
                           language: option.extendedLanguageTag ?? option.locale?.identifier)
            }
        }

        func selected(in item: AVPlayerItem) -> String? {
            guard let group, let option = item.currentMediaSelection.selectedMediaOption(in: group),
                  let index = options.firstIndex(of: option) else { return nil }
            return String(index)
        }

        func select(_ id: String, in item: AVPlayerItem) {
            guard let group else { return }
            if id == "no" && group.allowsEmptySelection {
                item.select(nil, in: group)
            } else if let index = Int(id), options.indices.contains(index) {
                item.select(options[index], in: group)
            }
        }
    }

    init(source: AirPlaySource, continuing previous: AVPlayer?, silent: Bool) async throws {
        let asset = source.asset()
        let (playable, duration, tracks) = try await asset.load(.isPlayable, .duration, .tracks)
        guard playable, duration.seconds.isFinite, duration.seconds > 0,
              let video = tracks.first(where: { $0.mediaType == .video }),
              try await video.load(.isPlayable) else { throw AirPlaySource.unsupported }
        self.duration = duration.seconds
        audio = Tracks(group: try await asset.loadMediaSelectionGroup(for: .audible))
        subtitles = Tracks(group: try await asset.loadMediaSelectionGroup(for: .legible),
                           convertedText: source.isRemuxed)
        try Task.checkCancellation()
        self.source = source
        self.silent = silent
        item = AVPlayerItem(asset: asset)
        player = previous ?? AVPlayer()
        let center = NotificationCenter.default
        center.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.pendingSeek == nil else { return }
                self.ended = true
            }.store(in: &observers)
        center.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.failedToFinish = true }.store(in: &observers)
    }

    var failed: Bool { failedToFinish || item.status == .failed || player.status == .failed }
    var position: Double? {
        guard pendingSeek == nil, item.status == .readyToPlay else { return nil }
        let seconds = player.currentTime().seconds
        return seconds.isFinite ? max(0, min(duration, seconds)) : nil
    }

    func start(at time: Double, paused: Bool, settings: PlaybackSettings) {
        player.allowsExternalPlayback = !silent
        // Preserve Spool's explicit language and subtitle choices when the
        // item becomes ready, even if the system prefers a different language.
        player.appliesMediaSelectionCriteriaAutomatically = false
        apply(settings)
        player.actionAtItemEnd = .pause
        player.replaceCurrentItem(with: item)
        if time > 0 { seek(to: time) }
        if !paused { player.play() }
    }

    func observe(route: @escaping @MainActor (Bool) -> Void, tracks: @escaping @MainActor () -> Void) {
        player.publisher(for: \.isExternalPlaybackActive, options: [.initial, .new])
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { active in route(active) }.store(in: &observers)
        NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { _ in tracks() }.store(in: &observers)
    }

    func apply(_ settings: PlaybackSettings) {
        player.isMuted = silent || settings.muted
        player.volume = silent ? 0 : Float(settings.volume / 100)
        let speed = Float(settings.speed)
        if player.defaultRate != speed {
            player.defaultRate = speed
            if player.rate > 0 { player.rate = speed }
        }
    }

    func seek(to time: Double) {
        ended = false
        let id = UUID()
        pendingSeek = id
        let target = CMTime(seconds: max(0, min(duration - 0.05, time)), preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard self?.pendingSeek == id else { return }
                self?.pendingSeek = nil
            }
        }
    }

    func stop() {
        observers.removeAll()
        guard player.currentItem === item else { return }
        player.pause()
        player.allowsExternalPlayback = false
        player.replaceCurrentItem(with: nil)
    }
}
