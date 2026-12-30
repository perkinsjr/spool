import AppKit
import AVFoundation
import Libmpv
import Observation
import UniformTypeIdentifiers

struct MediaTrack: Identifiable, Equatable {
    let id: String
    let label: String
    let language: String?

    /// mpv identifies streams by ID, Apple by selection group index. Prefer the
    /// same language even when an unsupported track was dropped during remux.
    static func match(_ id: String, from original: [Self], to choices: [Self]) -> String? {
        guard let index = original.firstIndex(where: { $0.id == id }) else { return nil }
        let language = original[index].language
        if original.count == choices.count,
           language == nil || choices[index].language == language {
            return choices[index].id
        }
        guard let language else { return nil }
        return choices.first { $0.language == language }?.id
    }

    init(id: String, label: String, language: String? = nil) {
        self.id = id
        self.label = label
        self.language = language.flatMap {
            Locale.Language(identifier: $0).languageCode?.identifier(.alpha2)
        }
    }
}

/// mpv holds the native layer pointer until its renderer has fully shut down.
private final class RenderingContext: @unchecked Sendable {
    let pointer: OpaquePointer
    let output: VideoOutput
    init(_ pointer: OpaquePointer, output: VideoOutput) {
        self.pointer = pointer
        self.output = output
    }
    deinit { mpv_terminate_destroy(pointer) }
}

/// Shared by consecutive players so changing episodes never resets mute, volume or speed.
@MainActor @Observable final class PlaybackSettings {
    var muted = false
    var volume: Double = 85
    var speed: Double = 1
}

@MainActor @Observable final class PlaybackEngine {
    @ObservationIgnored private var context: RenderingContext?
    private var handle: OpaquePointer? { context?.pointer }
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var resumeTime: Double = 0
    @ObservationIgnored private var checkPoint: ((Double, Double, Bool) -> Void)?
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var previousRoute: AirPlayPlayback?
    @ObservationIgnored private var playWhenConnected = false
    private(set) var movieID: UUID?
    private(set) var airPlay: AirPlayPlayback?
    private var preparationID: UUID?
    var preparingAirPlay: Bool { preparationID != nil }
    private(set) var preparationProgress: Double?
    private(set) var isCasting = false
    var choosingRoute = false
    var airPlayProblem: String?
    @ObservationIgnored private var file: URL?
    private var silent = false
    var current: Double = 0
    var duration: Double = 0
    var paused = false
    var ended = false
    var loaded = false
    var failure: String?
    private let settings: PlaybackSettings
    var muted: Bool { settings.muted }
    var volume: Double { settings.volume }
    var speed: Double { settings.speed }
    var audioTracks = [MediaTrack]()
    var subtitleTracks = [MediaTrack]()
    var audioID = ""
    var subtitleID = "no"
    var info = ""

    init(settings: PlaybackSettings = PlaybackSettings()) {
        self.settings = settings
    }

    /// load-scripts only controls user scripts. mpv 0.42 starts its built-in Lua
    /// clients separately, and their JIT code can be rejected by the hardened runtime.
    /// Spool supplies its own controls and plays local files without any scripts.
    static func disableScripts(_ mpv: OpaquePointer) -> Bool {
        let switches = [
            "config", "load-scripts", "osc", "ytdl", "load-stats-overlay", "load-console",
            "load-auto-profiles", "load-select", "load-positioning", "load-commands", "load-context-menu"
        ]
        return switches.allSatisfy { mpv_set_option_string(mpv, $0, "no") >= 0 }
    }

    func open(_ movie: LocalMovie, output: VideoOutput, continuingQueue: Bool,
              checkPoint: @escaping (Double, Double, Bool) -> Void) {
        guard movieID != movie.id else { return }
        // Only an explicit queue transition can keep an Apple TV connected.
        if movieID != nil { close(keepRoute: continuingQueue && isCasting) }
        movieID = movie.id
        self.checkPoint = checkPoint
        file = movie.path
        current = 0
        duration = 0
        paused = previousRoute != nil
        ended = false
        loaded = false
        failure = nil
        airPlayProblem = nil
        info = ""
        audioTracks = []
        subtitleTracks = []
        audioID = ""
        subtitleID = "no"
        guard movie.path.isFileURL, movie.path.lastPathComponent.isVideo,
              let mpv = mpv_create() else { failure = "Couldn’t initialize the player."; close(); return }
        context = RenderingContext(mpv, output: output)
        guard Self.disableScripts(mpv) else {
            failure = "Couldn’t disable the player’s built-in scripts. Please update Spool."
            close()
            return
        }
        let options = [
            "input-default-bindings":"no", "input-vo-keyboard":"no", "terminal":"no", "osd-level":"0", "keep-open":"yes",
            "vo":"gpu-next", "gpu-api":"vulkan", "gpu-context":"moltenvk", "hwdec":"videotoolbox",
            "sub-auto":"exact", "audio-file-auto":"no", "access-references":"no", "load-unsafe-playlists":"no",
            "mute": muted ? "yes" : "no", "speed": "\(speed)", "pause": paused ? "yes" : "no",
            "volume":"\(Int(volume))", "volume-max":"100", "idle":"yes", "stop-screensaver":"yes",
        ]
        for (name, value) in options { mpv_set_option_string(mpv, name, value) }
        #if DEBUG
        if WindowCheck.directory != nil {
            WindowCheck.player = self
            silent = true
            guard mpv_set_option_string(mpv, "mute", "yes") >= 0,
                  mpv_set_option_string(mpv, "ao", "null") >= 0 else {
                failure = "Couldn’t disable audio output for the playback check."
                close()
                return
            }
            settings.muted = true
        }
        #endif
        var address = Int64(Int(bitPattern: Unmanaged.passUnretained(output.layer).toOpaque()))
        guard mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &address) >= 0, mpv_initialize(mpv) >= 0 else {
            failure = "Couldn’t start the video renderer."
            close()
            return
        }
        mpv_observe_property(mpv, 1, "track-list", MPV_FORMAT_NONE)
        mpv_observe_property(mpv, 2, "osd-dimensions", MPV_FORMAT_NONE)
        mpv_hook_add(mpv, 0, "on_preloaded", 50)
        resumeTime = movie.canResume ? movie.position : 0
        let result = command(["loadfile", movie.path.path, "replace"])
        if result < 0 { failure = "Couldn’t open this file."; close(); return }
        setActivity(!paused)
        timer = Task { [weak self] in
            var lastSave = Date()
            while !Task.isCancelled {
                guard let self else { return }
                self.poll()
                if -lastSave.timeIntervalSinceNow >= 5 {
                    self.saveProgress()
                    lastSave = Date()
                }
                do { try await Task.sleep(for: .milliseconds(self.paused ? 250 : 120)) } catch { break }
            }
        }
    }

    func close() { close(keepRoute: false) }

    private func close(keepRoute: Bool) {
        timer?.cancel()
        timer = nil
        cancelAirPlayPreparation()
        if let airPlay {
            syncPosition(airPlay)
            airPlay.player.pause()
            if keepRoute { previousRoute = airPlay } else { airPlay.stop() }
        }
        airPlay = nil
        isCasting = false
        playWhenConnected = false
        choosingRoute = false
        if loaded && !paused { set("pause", "yes") }
        saveProgress()
        loaded = false
        checkPoint = nil
        file = nil
        movieID = nil
        setActivity(false)
        if let previous = context {
            context = nil
            // Renderer teardown may wait for the window server. Keep the main run loop responsive.
            DispatchQueue.global(qos: .userInitiated).async { withExtendedLifetime(previous) {} }
        }
    }

    func saveProgress() {
        if let airPlay { syncPosition(airPlay) }
        guard loaded, duration > 0 else { return }
        checkPoint?(current, duration, ended)
    }

    private func setActivity(_ playing: Bool) {
        if playing, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Playing a local video")
        } else if !playing, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    private func poll() {
        guard let handle else { return }
        while let event = mpv_wait_event(handle, 0)?.pointee, event.event_id != MPV_EVENT_NONE {
            switch event.event_id {
            case MPV_EVENT_HOOK:
                if let hook = event.data?.assumingMemoryBound(to: mpv_event_hook.self).pointee {
                    prepareVideoOutput()
                    mpv_hook_continue(handle, hook.id)
                }
            case MPV_EVENT_FILE_LOADED:
                loaded = true
                duration = number("duration") ?? 0
                if resumeTime > 0 && resumeTime < duration {
                    seek(to: resumeTime)
                    resumeTime = 0
                }
                updateTracks()
                if previousRoute != nil { beginAirPlay() }
            case MPV_EVENT_PLAYBACK_RESTART:
                updateTracks()
                let size = [string("width"), string("height")].compactMap { $0 }.joined(separator: " × ")
                info = [size, string("video-format")?.uppercased(), string("audio-codec-name")?.uppercased()]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
            case MPV_EVENT_PROPERTY_CHANGE:
                if event.reply_userdata == 1 && loaded { updateTracks() }
                if event.reply_userdata == 2 { updatePictureSize() }
            case MPV_EVENT_END_FILE:
                if let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee, end.reason == MPV_END_FILE_REASON_ERROR {
                    cancelAirPlayPreparation()
                    failure = "This video couldn’t be opened. The file may be incomplete or unsupported."
                    setActivity(false)
                }
            default: break
            }
        }
        guard loaded, failure == nil else { return }
        if let airPlay {
            pollAirPlay(airPlay)
            return
        }
        // Staying on the final frame after leaving AirPlay must not undo a
        // watched episode. A seek or Replay explicitly clears this state.
        if ended && paused { return }
        if let time = number("time-pos"), time.isFinite { current = max(0, time) }
        if duration <= 0, let value = number("duration"), value.isFinite { duration = value }
        let atEnd = flag("eof-reached")
        if atEnd != ended {
            ended = atEnd
            if atEnd { cancelAirPlayPreparation(); saveProgress() }
        }
        let isPaused = flag("pause") || ended
        if paused != isPaused {
            paused = isPaused
            setActivity(!isPaused)
            if isPaused { saveProgress() }
        }
    }

    func toggle() {
        guard loaded, previousRoute == nil else { return }
        playWhenConnected = false
        if ended { seek(to: 0); ended = false }
        if let airPlay {
            if paused { airPlay.player.play() } else { airPlay.player.pause() }
        } else {
            set("pause", paused ? "no" : "yes")
        }
        paused.toggle()
        setActivity(!paused)
        if paused { saveProgress() }
    }

    func seek(to value: Double) {
        guard loaded, value.isFinite else { return }
        let target = max(0, min(value, max(0, duration - 0.05)))
        if let airPlay { airPlay.seek(to: target) }
        else { command(["seek", String(target), "absolute+exact"]) }
        current = target
        ended = false
    }

    func adjustVolume(_ newValue: Double) {
        settings.volume = max(0, min(100, newValue))
        set("volume", String(volume))
        if muted && volume > 0 { toggleMute() }
        airPlay?.apply(settings)
    }

    func toggleMute() {
        settings.muted.toggle()
        set("mute", muted ? "yes" : "no")
        airPlay?.apply(settings)
    }

    func changeSpeed(_ value: Double) {
        guard value >= 0.25, value <= 3 else { return }
        settings.speed = value
        set("speed", String(value))
        airPlay?.apply(settings)
    }

    func selectAudio(_ id: String) {
        if let airPlay { airPlay.audio.select(id, in: airPlay.item) }
        else { set("aid", id) }
        audioID = id
    }
    func selectSubtitle(_ id: String) {
        if let airPlay { airPlay.subtitles.select(id, in: airPlay.item) }
        else { set("sid", id) }
        subtitleID = id
    }
    func addSubtitle(_ file: URL) {
        guard airPlay == nil, file.isFileURL, file.lastPathComponent.isSubtitle else { return }
        command(["sub-add", file.path, "select"])
    }
    func chooseSubtitle() {
        let panel = NSOpenPanel()
        panel.title = "Open a subtitle file"
        panel.allowedContentTypes = MediaFiles.subtitles.compactMap { UTType(filenameExtension: $0) }
        if panel.runModal() == .OK, let url = panel.url { addSubtitle(url) }
    }

    // Keep mpv in charge until the Apple player can actually open this file.
    // On subsequent episodes, start mpv paused to avoid a burst of local audio.
    func beginAirPlay() {
        guard loaded, !ended, failure == nil, let file, let movieID,
              airPlay == nil, preparation == nil else { return }
        airPlayProblem = nil
        let request = UUID()
        preparationID = request
        preparation = Task { [weak self, silent] in
            do {
                let source = try await AirPlaySource.prepare(file) { [weak self] progress in
                    Task { @MainActor in
                        guard let self, self.preparationID == request else { return }
                        self.preparationProgress = progress
                    }
                }
                try Task.checkCancellation()
                let playback = try await AirPlayPlayback(source: source, continuing: self?.previousRoute?.player, silent: silent)
                try Task.checkCancellation()
                guard let self, self.movieID == movieID, !self.ended else { return }
                self.activate(playback)
            } catch {
                guard !Task.isCancelled, let self, self.movieID == movieID else { return }
                self.cancelAirPlayPreparation()
                self.airPlayProblem = (error as? SpoolError)?.message ?? AirPlaySource.unsupported.message
            }
        }
    }

    func cancelAirPlayPreparation() {
        preparation?.cancel()
        preparation = nil
        preparationID = nil
        preparationProgress = nil
        previousRoute?.stop()
        previousRoute = nil
    }

    private func activate(_ playback: AirPlayPlayback) {
        let continuing = previousRoute != nil
        set("pause", "yes")
        duration = playback.duration
        current = min(current, max(0, duration - 0.05))
        // Replacing an item can also drop the route. Wait for AVFoundation
        // to confirm the TV before automatically starting the next episode.
        playWhenConnected = continuing
        if continuing { paused = true }
        if let id = MediaTrack.match(audioID, from: audioTracks, to: playback.audio.choices) {
            playback.audio.select(id, in: playback.item)
        }
        if subtitleID == "no" {
            playback.subtitles.select("no", in: playback.item)
        } else if let id = MediaTrack.match(subtitleID, from: subtitleTracks, to: playback.subtitles.choices) {
            playback.subtitles.select(id, in: playback.item)
        }
        airPlay = playback
        playback.start(at: current, paused: paused, settings: settings)
        playback.observe { [weak self, weak playback] external in
            guard let playback else { return }
            self?.routeChanged(external, for: playback)
        } tracks: { [weak self, weak playback] in
            guard let self, let playback, self.airPlay === playback else { return }
            self.updateTracks()
        }
        // The new item now owns the existing player and route.
        previousRoute = nil
        preparationID = nil
        preparationProgress = nil
        preparation = nil
        updateTracks()
        setActivity(!paused)
    }

    private func syncPosition(_ playback: AirPlayPlayback) {
        if playback.ended {
            ended = true
            current = duration
            paused = true
            setActivity(false)
        } else if !ended, let position = playback.position {
            current = position
        }
    }

    func routeChanged(_ external: Bool, for playback: AirPlayPlayback) {
        guard airPlay === playback else { return }
        if external {
            isCasting = true
            if playWhenConnected {
                playWhenConnected = false
                paused = false
                playback.player.play()
                setActivity(true)
            }
        } else if isCasting {
            // A disconnected TV should never surprise the viewer with local sound.
            returnToMac(pause: true)
        }
    }

    private func pollAirPlay(_ playback: AirPlayPlayback) {
        if playback.failed {
            returnToMac(pause: true)
            airPlayProblem = AirPlaySource.unsupported.message
            return
        }
        if playback.ended {
            if !ended {
                saveProgress()
            }
            return
        }
        guard let position = playback.position else { return }
        current = position
        let isPaused = playback.player.timeControlStatus == .paused
        if paused != isPaused {
            paused = isPaused
            setActivity(!paused)
            if paused { saveProgress() }
        }
    }

    func returnToMac(pause: Bool = false) {
        guard let playback = airPlay else { return }
        syncPosition(playback)
        let audio = audioTracks, subtitles = subtitleTracks
        let selectedAudio = audioID, selectedSubtitle = subtitleID
        playback.stop()
        airPlay = nil
        choosingRoute = false
        isCasting = false
        playWhenConnected = false
        paused = paused || pause || ended
        duration = number("duration").flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? duration
        updateTracks()
        if let id = MediaTrack.match(selectedAudio, from: audio, to: audioTracks), id != audioID {
            selectAudio(id)
        }
        if !subtitles.isEmpty, selectedSubtitle == "no", subtitleID != "no" {
            selectSubtitle("no")
        } else if let id = MediaTrack.match(selectedSubtitle, from: subtitles, to: subtitleTracks), id != subtitleID {
            selectSubtitle(id)
        }
        if ended {
            current = duration
            command(["seek", String(max(0, duration - 0.05)), "absolute+exact"])
        } else {
            seek(to: current)
        }
        set("pause", paused ? "yes" : "no")
        setActivity(!paused)
        saveProgress()
    }

    private func prepareVideoOutput() {
        let count = Int(string("track-list/count") ?? "") ?? 0
        for index in 0..<max(0, min(512, count)) {
            let base = "track-list/\(index)/"
            guard string(base + "type") == "video", !flag(base + "albumart"),
                  let width = number(base + "demux-w"), let height = number(base + "demux-h") else { continue }
            let rotated = (number(base + "demux-rotation") ?? 0).truncatingRemainder(dividingBy: 180) != 0
            context?.output.prepare(for: rotated ? CGSize(width: height, height: width) : CGSize(width: width, height: height))
            return
        }
    }

    private func updatePictureSize() {
        guard let width = number("osd-width"), let height = number("osd-height"),
              let left = number("osd-dimensions/ml"), let right = number("osd-dimensions/mr"),
              let top = number("osd-dimensions/mt"), let bottom = number("osd-dimensions/mb") else { return }
        context?.output.setPictureSize(CGSize(width: width - left - right, height: height - top - bottom))
    }

    private func updateTracks() {
        if let airPlay {
            audioTracks = airPlay.audio.choices
            subtitleTracks = airPlay.subtitles.choices
            audioID = airPlay.audio.selected(in: airPlay.item) ?? ""
            subtitleID = airPlay.subtitles.selected(in: airPlay.item) ?? "no"
            return
        }
        let count = Int(string("track-list/count") ?? "") ?? 0
        var audio = [MediaTrack]()
        var subtitles = [MediaTrack]()
        for i in 0..<max(0, min(512, count)) {
            let base = "track-list/\(i)/"
            guard let type = string(base + "type"), type == "audio" || type == "sub",
                  let id = string(base + "id") else { continue }
            let code = string(base + "lang")
            let language = code.map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            let description = [language, string(base + "title"), string(base + "codec")?.uppercased()]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let track = MediaTrack(id: id, label: description.isEmpty ? "Track \(id)" : description, language: code)
            if type == "audio" { audio.append(track) } else { subtitles.append(track) }
        }
        audioTracks = audio
        subtitleTracks = subtitles
        audioID = string("aid") ?? ""
        subtitleID = string("sid") ?? "no"
    }

    private func set(_ name: String, _ value: String) {
        if let handle { mpv_set_property_string(handle, name, value) }
    }
    private func flag(_ name: String) -> Bool {
        guard let handle else { return false }
        var value: Int32 = 0
        return mpv_get_property(handle, name, MPV_FORMAT_FLAG, &value) >= 0 && value != 0
    }
    private func number(_ name: String) -> Double? {
        guard let handle else { return nil }
        var value = Double()
        return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value) >= 0 ? value : nil
    }
    private func string(_ name: String) -> String? {
        guard let handle, let value = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }
    @discardableResult private func command(_ arguments: [String]) -> Int32 {
        guard let handle else { return -1 }
        let strings = arguments.map { strdup($0) }
        defer { for value in strings { free(value) } }
        var raw: [UnsafePointer<CChar>?] = strings.map { $0.map { UnsafePointer($0) } } + [nil]
        return mpv_command_async(handle, 0, &raw)
    }
}
