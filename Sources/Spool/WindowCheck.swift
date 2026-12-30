#if DEBUG
import AppKit
import ScreenCaptureKit

/// Optional native smoke check. All file paths and credentials are isolated from normal use.
@MainActor enum WindowCheck {
    static weak var player: PlaybackEngine?
    static let directory = ProcessInfo.processInfo.environment["SPOOL_WINDOW_CHECK"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    private struct NoLogin: CredentialStore {
        func read() throws -> String? { nil }
        func save(_ value: String) throws { throw SpoolError("Sign-in is disabled during a window test.") }
        func clear() throws {}
    }
    static func makeModel() -> AppModel {
        guard let directory else { return AppModel() }
        let data = ProcessInfo.processInfo.environment["SPOOL_CHECK_MODE"] == "interactive" ? "Data" : UUID().uuidString
        let model = AppModel(credentials: NoLogin(), store: LibraryStore(directory: directory.appendingPathComponent(data)))
        model.state.folder = directory.appendingPathComponent("Files")
        return model
    }

    static func run(_ model: AppModel) async {
        guard let directory else { return }
        let mode = ProcessInfo.processInfo.environment["SPOOL_CHECK_MODE"] ?? "home"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await Task.sleep(for: .milliseconds(350))
            guard let window = NSApp.windows.first(where: { $0.title == "Spool" }) ?? NSApp.windows.first(where: { $0.canBecomeMain }) else { throw SpoolError("No app window") }
            window.setContentSize(NSSize(width: 1290, height: 848))
            window.center()
            if mode == "interactive" { return }
            func capture(_ label: String, delay: Int = 800) async throws {
                try await Task.sleep(for: .milliseconds(delay))
                let target = window.attachedSheet ?? window
                if model.panel != nil && target === window {
                    throw SpoolError("Expected a visible sheet for \(label).")
                }
                let output = directory.appendingPathComponent(label + ".png")
                // A sheet has its own content view. ScreenCaptureKit can return the
                // obscured parent instead while the window server is transitioning.
                if #available(macOS 14.4, *), target === window {
                    let own = try await SCShareableContent.currentProcess
                    if let appWindow = own.windows.first(where: { $0.windowID == target.windowNumber }) {
                        let filter = SCContentFilter(desktopIndependentWindow: appWindow)
                        let settings = SCStreamConfiguration()
                        settings.width = Int(target.frame.width)
                        settings.height = Int(target.frame.height)
                        settings.showsCursor = false
                        settings.ignoreShadowsSingleWindow = true
                        for _ in 0..<3 {
                            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: settings) {
                                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output)
                                return
                            }
                            try await Task.sleep(for: .milliseconds(350))
                        }
                    }
                }
                guard let view = target.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw SpoolError("No content view") }
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: output)
            }
            if mode == "airplay" {
                try await checkAirPlay(model, window: window) { label in
                    try await capture(label, delay: 420)
                }
            }
            if mode == "home" || mode == "all" {
                try await capture("discover", delay: 3400)
                window.setContentSize(NSSize(width: 972, height: 645))
                try await capture("compact")
                window.setContentSize(NSSize(width: 1290, height: 848))
            }
            if mode == "catalog" || mode == "all" {
                model.query = "Big Buck Bunny"
                try await capture("search", delay: 3400)
                model.open(Catalog.openFilms[0])
                try await capture("detail", delay: 1900)
                model.panel = .add(Submission(release: Catalog.openSources(for: Catalog.openFilms[0])[0], selection: Selection(title: Catalog.openFilms[0])))
                try await capture("confirm")
                model.panel = nil
                model.open(Title.spotlight[1])
                try await capture("series", delay: 2400)
                model.navigate(.movies)
                try await capture("movies", delay: 2100)
                model.navigate(.shows)
                try await capture("shows", delay: 1900)
                model.navigate(.settings)
                try await capture("settings")
                model.panel = .connect
                try await capture("connect")
                model.panel = nil
                try await Task.sleep(for: .milliseconds(450))
                model.panel = .add(nil)
                try await capture("link")
                model.panel = nil
                model.navigate(.downloads)
                try await capture("downloads")
                model.navigate(.library)
                try await capture("library")
            }
            if mode == "cloud" || mode == "all" {
                let user: Int64 = 1
                model.profile = Account(id: user, email: "viewer@example.org")
                let files = (1...6).map { index in
                    CloudFile(id: Int64(index), name: "Season 1/Example.S01E0\(index).1080p.mkv", size: Int64(index) * 211_431_554)
                }
                let one = CloudItem(id: CloudID(kind: .torrent, number: 5), name: "Example · Season 1", size: 4_439_000_000,
                                    progress: 1, state: "cached", available: true, files: files)
                let two = CloudItem(id: CloudID(kind: .web, number: 1), name: "Big Buck Bunny.mp4", size: 249_224_577, progress: 0.67,
                                    speed: 4_200_000, state: "downloading")
                let three = CloudItem(id: CloudID(kind: .web, number: 3), name: "Sintel 1080p", size: 751_000_000, progress: 1, state: "cached",
                                      available: true, files: [CloudFile(id: 1, name: "Sintel.mp4", size: 751_000_000)])
                model.cloud = [two,one,three]
                model.state.pending = [PendingSave(user: user, item: two.id, selection: Selection(), automatic: true, name: two.name)]
                model.autoDeleteFromTorBox = true
                model.navigate(.settings)
                try await capture("torbox-cleanup")
                model.navigate(.downloads)
                model.showingTransfers = false
                try await capture("torbox")
                model.panel = .files(one.id)
                try await capture("picker")
                model.panel = nil
                model.showingTransfers = true
                let entry = Transfer(origin: RemoteFileID(user: user, item: three.id, file: 1), filename: "Sintel.mp4", expectedSize: three.size,
                                     folder: model.state.folder, selection: Selection(title: Catalog.openFilms[1]), phase: .downloading)
                model.state.transfers = [entry]
                model.progress[entry.id] = TransferProgress(received: 401_000_000, total: 751_000_000, speed: 8_000_000)
                try await capture("transfer")
                model.autoDeleteFromTorBox = false
                model.profile = nil
                model.state.pending = []
                model.state.transfers = []
                model.cloud = []
            }
            if mode == "multitrack" || mode == "all" {
                let video = directory.appendingPathComponent("multitrack.mkv")
                model.importMovies([video])
                guard var movie = model.state.movies.first(where: { $0.path == video }) else { throw SpoolError("No multitrack MKV") }
                movie.position = 0
                model.play(movie)
                try await capture("mkv", delay: 2300)
                guard let engine = player, engine.muted, engine.loaded, engine.failure == nil, engine.current > 0,
                      engine.audioTracks.count == 2, engine.subtitleTracks.count >= 7 else {
                    throw SpoolError("Failed to decode multiple tracks")
                }
                engine.toggle()
                engine.selectAudio(engine.audioTracks[1].id)
                engine.selectSubtitle(engine.subtitleTracks[1].id)
                engine.changeSpeed(1.5)
                engine.seek(to: 12)
                try await capture("mkv-paused", delay: 1100)
                guard engine.paused, abs(engine.current - 12) < 0.5,
                      engine.audioID == engine.audioTracks[1].id, engine.subtitleID == engine.subtitleTracks[1].id else {
                    throw SpoolError("Failed to change tracks or seek")
                }
                engine.toggle()
                try await capture("mkv-playing", delay: 2400)
                guard !engine.paused, engine.current > 14.5 else { throw SpoolError("Failed to resume at 1.5x") }
                model.playing = nil
                try await Task.sleep(for: .milliseconds(750))
                guard let saved = try model.store.load().movies.first(where: { $0.id == movie.id }), saved.position > 14 else {
                    throw SpoolError("Failed to save playback position")
                }
                model.play(saved)
                try await capture("mkv-resumed", delay: 1800)
                guard let resumed = player, resumed.current > saved.position else { throw SpoolError("Couldn’t resume after reopening") }
                model.playing = nil
                try await Task.sleep(for: .milliseconds(500))
            }
            if mode == "play" || mode == "all" {
                let video = directory.appendingPathComponent("trailer.mp4")
                model.importMovies([video])
                try await capture("import", delay: 1200)
                guard let movie = model.state.movies.first(where: { $0.path == video }) else { throw SpoolError("Provide trailer.mp4 for player checks.") }
                model.play(movie)
                try await capture("player", delay: 2500)
                guard let engine = player, engine.muted, engine.loaded, engine.failure == nil, engine.current > 0 else {
                    throw SpoolError("The MP4 player failed to start.")
                }
                let position = engine.current
                try await capture("player-next", delay: 3300)
                guard engine.failure == nil, engine.current > position else {
                    throw SpoolError("The MP4 player stopped advancing.")
                }
                model.playing = nil
                try await capture("resume")
            }
            try Data("PASS".utf8).write(to: directory.appendingPathComponent("\(mode).result"))
        } catch {
            try? Data("FAIL \(error)".utf8).write(to: directory.appendingPathComponent("\(mode).result"))
        }
        model.panel = nil
        try? await Task.sleep(for: .milliseconds(350))
        NSApp.terminate(nil)
    }
}
#endif
