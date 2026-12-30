#if DEBUG
import AVKit

extension WindowCheck {
    /// Exercise both real decoders. Only the TV's connection events are simulated.
    static func checkAirPlay(_ model: AppModel, window: NSWindow,
                             capture: (String) async throws -> Void) async throws {
        func wait(_ message: String, for condition: () -> Bool) async throws {
            for _ in 0..<160 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw SpoolError(player?.failure ?? player?.airPlayProblem ?? message)
        }
        func picker(in view: NSView) -> AVRoutePickerView? {
            if let picker = view as? AVRoutePickerView { return picker }
            for child in view.subviews {
                if let picker = picker(in: child) { return picker }
            }
            return nil
        }
        guard let path = ProcessInfo.processInfo.environment["SPOOL_AIRPLAY_FIXTURES"] else {
            throw SpoolError("Set SPOOL_AIRPLAY_FIXTURES to the folder created by Scripts/airplay-fixtures.sh.")
        }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        let clips = ["first.mp4", "second.mkv", "unsupported.mkv", "silent-audio.mkv"].map { directory.appendingPathComponent($0) }
        model.importMovies(clips)
        let movies = clips.compactMap { url in model.state.movies.first { $0.path == url } }
        guard movies.count == clips.count else { throw SpoolError("Missing AirPlay test clips") }
        model.state.playQueue = movies.prefix(3).map(\.id)
        model.playQueue()
        try await wait("Local player did not start") { player?.loaded == true && (player?.current ?? 0) > 0 }
        guard let engine = player, engine.muted else { throw SpoolError("Expected a muted player") }
        engine.toggle()
        engine.seek(to: 6)
        try await capture("local")
        engine.beginAirPlay()
        engine.cancelAirPlayPreparation()
        guard !engine.preparingAirPlay && engine.airPlay == nil else { throw SpoolError("Failed to cancel") }
        engine.beginAirPlay()
        try await wait("AirPlay failed to prepare") { engine.airPlay?.position != nil }
        try await capture("picker")
        guard let first = engine.airPlay, let view = window.contentView,
              let button = picker(in: view), button.player === first.player,
              !first.player.allowsExternalPlayback, first.player.isMuted, first.player.volume == 0,
              abs(engine.current - 6) < 0.25, engine.paused, !engine.isCasting else {
            throw SpoolError("Picker, silent output or paused position is incorrect")
        }
        engine.routeChanged(true, for: first)
        engine.changeSpeed(1.25)
        engine.toggle()
        try await wait("AirPlay transport did not advance") { engine.current > 6.4 }
        window.setContentSize(NSSize(width: 972, height: 645))
        try await capture("external")
        engine.seek(to: engine.duration - 0.7)
        try await wait("Queue did not advance") {
            engine.movieID == movies[1].id && engine.airPlay?.position != nil
        }
        guard let second = engine.airPlay, second.player === first.player, second !== first,
              engine.paused, engine.muted, engine.speed == 1.25,
              model.state.movies.first(where: { $0.id == movies[0].id })?.finished == true,
              model.queuedMovies.count == 2 else { throw SpoolError("Lost the route, settings or queue") }
        engine.routeChanged(true, for: second)
        engine.routeChanged(false, for: first)
        try await wait("Next episode did not start") { engine.isCasting && engine.current > 0.25 }
        engine.seek(to: 7)
        try await wait("AirPlay seek failed") { (second.position ?? 0) >= 7 }
        engine.routeChanged(false, for: second)
        try await capture("disconnected")
        guard engine.airPlay == nil, !engine.isCasting, engine.paused, engine.current >= 6.8,
              second.player.currentItem == nil else { throw SpoolError("Disconnect did not pause on the Mac") }
        engine.toggle()
        engine.beginAirPlay()
        try await wait("Second handoff failed") { engine.airPlay?.position != nil && !engine.paused }
        let position = engine.current
        engine.returnToMac()
        try await wait("Return to Mac lost the playhead") { engine.airPlay == nil && engine.current > position + 0.2 }
        model.advanceQueue(after: movies[1].id)
        try await wait("Local queue did not advance") { engine.movieID == movies[2].id && engine.current > 0 }
        engine.beginAirPlay()
        try await wait("Missing unsupported format feedback") { engine.airPlayProblem != nil }
        try await capture("unsupported")
        guard !engine.paused, engine.airPlay == nil, !engine.preparingAirPlay, engine.failure == nil,
              model.state.movies.first(where: { $0.id == movies[1].id })?.position ?? 0 > 6 else {
            throw SpoolError("Unsupported media interrupted playback or lost progress")
        }
        model.play(movies[3])
        try await wait("Missing local audio tracks") { engine.movieID == movies[3].id && engine.audioTracks.count == 2 }
        guard let spanish = engine.audioTracks.first(where: { $0.language == "es" }),
              let caption = engine.subtitleTracks.first(where: { $0.language == "es" }) else {
            throw SpoolError("Missing Spanish audio or subtitle track")
        }
        engine.selectAudio(spanish.id)
        engine.selectSubtitle(caption.id)
        engine.beginAirPlay()
        try await wait("Multi-track video did not open") { engine.airPlay?.position != nil }
        guard let last = engine.airPlay, let selected = last.audio.selected(in: last.item),
              last.audio.choices.first(where: { $0.id == selected })?.language == "es",
              let english = last.audio.choices.first(where: { $0.language == "en" }) else {
            throw SpoolError("Lost the selected audio language during handoff")
        }
        guard let subtitle = last.subtitles.selected(in: last.item),
              last.subtitles.choices.first(where: { $0.id == subtitle })?.language == "es" else {
            throw SpoolError("Lost the selected subtitle during handoff")
        }
        engine.toggle()
        engine.seek(to: 2)
        try await wait("Caption preview did not seek") { abs((last.position ?? 0) - 2) < 0.15 }
        try await capture("captions")
        engine.routeChanged(true, for: last)
        engine.selectAudio(english.id)
        engine.selectSubtitle("no")
        engine.seek(to: engine.duration - 0.7)
        engine.toggle()
        try await wait("Single video did not finish") { engine.ended }
        engine.returnToMac()
        try await Task.sleep(for: .milliseconds(550))
        engine.saveProgress()
        guard engine.ended, engine.paused, engine.airPlay == nil, engine.subtitleID == "no",
              engine.audioTracks.first(where: { $0.id == engine.audioID })?.language == "en",
              model.state.movies.first(where: { $0.id == movies[3].id })?.finished == true else {
            throw SpoolError("Return lost the language or finished state")
        }
        engine.toggle()
        try await wait("Replay after AirPlay failed") { !engine.ended && !engine.paused && engine.current > 0.1 && engine.current < 2 }
        model.playing = nil
        try await wait("Player remained open") { engine.movieID == nil }
    }
}
#endif
