import SwiftUI

struct PlayerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var engine: PlaybackEngine
    @State private var monitor: Any?
    @State private var visible = true
    @State private var hiding: Task<Void, Never>?
    @State private var dragging: Double?
    @State private var overControls = false
    let movie: LocalMovie

    init(movie: LocalMovie, settings: PlaybackSettings) {
        self.movie = movie
        _engine = State(initialValue: PlaybackEngine(settings: settings))
    }

    private var controls: Bool {
        visible || engine.paused || dragging != nil || overControls || engine.failure != nil ||
        engine.preparingAirPlay || engine.airPlay != nil || engine.airPlayProblem != nil
    }

    var body: some View {
        ZStack {
            Color.black
            VideoSurface { output in
                guard model.playing?.id == movie.id else { return }
                engine.open(movie, output: output, continuingQueue: model.playingQueue) { position, duration, ended in
                    model.remember(movie.id, position: position, duration: duration, finished: ended)
                }
            }.id(movie.id).clipped().allowsHitTesting(false)
            if let playback = engine.airPlay {
                // The device picker and transport stay visible during setup.
                // Give the local preview its own space so neither covers captions.
                AirPlayVideo(player: playback.player)
                    .padding(.top, 88).padding(.bottom, 112)
                    .background(.black).allowsHitTesting(false)
            }
            Color.clear.contentShape(Rectangle())
                .gesture(TapGesture(count: 2).onEnded { fullScreen() }
                    .exclusively(before: TapGesture().onEnded { engine.toggle(); reveal() }))
            if let message = engine.failure {
                EmptyPanel(icon: "film", title: "Can’t play this file", description: message, button: "Back to library") { model.playing = nil }
            } else if !engine.loaded {
                ProgressView().controlSize(.large)
            } else if engine.ended {
                Button { engine.toggle() } label: { Label("Replay", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(ActionStyle(.primary))
            } else if engine.isCasting {
                AirPlayNowPlaying(movie: movie, engine: engine)
            }
            if controls {
                PlayerControls(movie: movie, engine: engine, dragging: $dragging, overControls: $overControls,
                               reveal: reveal, fullScreen: fullScreen).transition(.opacity)
            }
        }
        .onChange(of: engine.ended) { _, ended in
            if ended, engine.movieID == movie.id { model.advanceQueue(after: movie.id) }
        }
        .onChange(of: movie.id) { _, _ in dragging = nil; reveal() }
        .onContinuousHover { phase in if case .active = phase { reveal() } }
        .foregroundStyle(.white)
        .onAppear {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let keyCode = event.keyCode, repeated = event.isARepeat
                let key = event.charactersIgnoringModifiers?.lowercased()
                let modifiers = event.modifierFlags
                let handled = MainActor.assumeIsolated {
                    guard !engine.choosingRoute, NSApp.keyWindow?.attachedSheet == nil, NSApp.keyWindow?.sheetParent == nil,
                          modifiers.intersection([.command, .control, .option]).isEmpty else { return false }
                    switch keyCode {
                    case 49: if !repeated { engine.toggle() }
                    case 123: engine.seek(to: engine.current - 10)
                    case 124: engine.seek(to: engine.current + 10)
                    case 125: engine.adjustVolume(engine.volume - 5)
                    case 126: engine.adjustVolume(engine.volume + 5)
                    case 53:
                        if engine.airPlayProblem != nil { engine.airPlayProblem = nil }
                        else if engine.preparingAirPlay { engine.cancelAirPlayPreparation() }
                        else if engine.airPlay != nil && !engine.isCasting { engine.returnToMac() }
                        else if NSApp.mainWindow?.styleMask.contains(.fullScreen) == true { fullScreen() }
                        else { model.playing = nil }
                    default:
                        switch key {
                        case "f": if !repeated { fullScreen() }
                        case "m": if !repeated { engine.toggleMute() }
                        default: return false
                        }
                    }
                    reveal()
                    return true
                }
                return handled ? nil : event
            }
            reveal()
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            hiding?.cancel()
            engine.close()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in engine.close() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            if let window = note.object as? NSWindow, window.title == "Spool" {
                engine.close()
                model.playing = nil
            }
        }
    }

    private func fullScreen() { NSApp.mainWindow?.toggleFullScreen(nil) }
    private func reveal() {
        visible = true
        hiding?.cancel()
        hiding = Task {
            do { try await Task.sleep(for: .milliseconds(2700)) } catch { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { visible = false }
        }
    }
}

struct PlayerControls: View {
    @Environment(AppModel.self) private var model
    let movie: LocalMovie
    let engine: PlaybackEngine
    @Binding var dragging: Double?
    @Binding var overControls: Bool
    let reveal: () -> Void
    let fullScreen: () -> Void
    private var progress: Double { engine.duration > 0 ? min(1, max(0, engine.current / engine.duration)) : 0 }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let message = engine.airPlayProblem {
                HStack(spacing: 10) {
                    Image(systemName: "airplayvideo")
                    Text(message).font(.system(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    GlyphButton(symbol: "xmark", help: "Dismiss", size: 24) { engine.airPlayProblem = nil }
                }
                .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: 520)
                .background(Color.ink.opacity(0.96), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.rule))
            }
            Spacer()
            if engine.loaded && engine.failure == nil { controlBar }
        }
    }

    private var topBar: some View {
        HStack(spacing: 13) {
            GlyphButton(symbol: "chevron.left", help: "Back (Esc)", size: 36, solid: true) { model.playing = nil }
            let episode = LocalLibrary.identify(movie)
            VStack(alignment: .leading, spacing: 4) {
                Text(episode?.0 ?? movie.playbackTitle)
                    .lineLimit(1).truncationMode(.middle).font(.system(size: 20, weight: .semibold)).tracking(-0.45)
                let detail = [episode?.1.label, engine.info.isEmpty ? nil : engine.info].compactMap { $0 }.joined(separator: "  ·  ")
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
            }
            Spacer()
            if model.playingQueue { UpNext(movieID: movie.id) }
            if engine.loaded && engine.failure == nil && (!engine.ended || engine.airPlay != nil) {
                AirPlayControls(engine: engine)
            }
            GlyphButton(symbol: "folder", help: "Show in Finder", size: 36) {
                NSWorkspace.shared.activateFileViewerSelecting([movie.path])
            }
        }
        .padding(.horizontal, 27).padding(.top, 37).padding(.bottom, 44)
        .background(LinearGradient(stops: [.init(color: .black.opacity(0.9), location: 0), .init(color: .black.opacity(0.64), location: 0.62), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    private var controlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 15) {
                Text(Format.time(dragging.map { $0 * engine.duration } ?? engine.current))
                TimelineBar(progress: dragging ?? progress, duration: engine.duration, dragging: $dragging) { value in
                    engine.seek(to: value * engine.duration)
                    reveal()
                }
                Text(Format.time(engine.duration)).foregroundStyle(Color.soft)
            }.font(.system(size: 13, weight: .medium, design: .monospaced))
            ZStack {
                HStack(spacing: 12) {
                    GlyphButton(symbol: "gobackward.10", help: "Back 10 seconds (←)", size: 46) { engine.seek(to: engine.current - 10) }
                    GlyphButton(symbol: engine.paused ? "play.fill" : "pause.fill", help: "Play or pause (Space)", size: 56, tint: .ink) { engine.toggle() }
                        .background(.white, in: Circle())
                    GlyphButton(symbol: "goforward.10", help: "Forward 10 seconds (→)", size: 46) { engine.seek(to: engine.current + 10) }
                }
                HStack(spacing: 9) {
                    GlyphButton(symbol: engine.muted || engine.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                                help: "Mute (M)", size: 38) { engine.toggleMute() }
                    Slider(value: Binding(get: { engine.muted ? 0 : engine.volume }, set: { engine.adjustVolume($0) }), in: 0...100)
                        .frame(width: 100).controlSize(.small).accessibilityLabel("Volume")
                    Spacer()
                    Menu {
                        ForEach([0.5,0.75,1,1.25,1.5,1.75,2], id: \.self) { rate in
                            Button((engine.speed == rate ? "✓  " : "") + rate.formatted() + "×") { engine.changeSpeed(rate) }
                        }
                    } label: { Text(engine.speed.formatted() + "×").font(.system(size: 14, weight: .semibold)) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .padding(.horizontal, 13).frame(height: 32).background(.white.opacity(0.13), in: Capsule())
                        .accessibilityLabel("Playback speed").help("Playback speed")
                    if engine.airPlay == nil || !engine.audioTracks.isEmpty || !engine.subtitleTracks.isEmpty { trackMenu }
                    GlyphButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Toggle full screen (F)", size: 40) { fullScreen() }
                }
            }
        }.padding(.horizontal, 35).padding(.bottom, 28).padding(.top, 52)
            .background(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black.opacity(0.65), location: 0.38), .init(color: .black.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom))
            .onHover { hovered in overControls = hovered; if !hovered { reveal() } }
    }

    private var trackMenu: some View {
        Menu {
            if !engine.audioTracks.isEmpty {
                Section("Audio") {
                    ForEach(engine.audioTracks) { track in
                        Button((engine.audioID == track.id ? "✓  " : "") + track.label) { engine.selectAudio(track.id) }
                    }
                }
            }
            if engine.airPlay == nil || !engine.subtitleTracks.isEmpty {
                Section("Subtitles") {
                    Button((engine.subtitleID == "no" ? "✓  " : "") + "Off") { engine.selectSubtitle("no") }
                    ForEach(engine.subtitleTracks) { track in
                        Button((engine.subtitleID == track.id ? "✓  " : "") + track.label) { engine.selectSubtitle(track.id) }
                    }
                    if engine.airPlay == nil { Button("Open subtitle file…") { engine.chooseSubtitle() } }
                }
            }
        } label: {
            Image(systemName: "captions.bubble").font(.system(size: 18)).frame(width: 36, height: 36)
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Audio and subtitles").help("Audio and subtitles")
    }
}

private struct UpNext: View {
    @Environment(AppModel.self) private var model
    let movieID: UUID

    var body: some View {
        let upcoming = model.queuedMovies.dropFirst()
        if let next = upcoming.first {
            Menu {
                ForEach(upcoming) { item in
                    Button(item.playbackTitle) { model.advanceQueue(after: movieID, to: item.id) }
                }
                Divider()
                Button("Clear queue") { model.clearQueue() }
            } label: {
                Label("Up next (\(upcoming.count))", systemImage: "list.number")
                    .font(.system(size: 13, weight: .semibold))
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(ActionStyle(.glass, compact: true)).fixedSize()
            GlyphButton(symbol: "forward.end.fill", help: "Next · \(next.playbackTitle)", size: 36, solid: true) {
                model.advanceQueue(after: movieID)
            }
        }
    }
}

private struct TimelineBar: View {
    let progress: Double
    let duration: Double
    @Binding var dragging: Double?
    let commit: (Double) -> Void
    @State private var hover: Double?
    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let size: CGFloat = hover != nil || dragging != nil ? 13 : 9
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.31)).frame(height: 5)
                Capsule().fill(Color.orangeRed).frame(width: width * progress, height: 5)
                Circle().fill(.white).frame(width: size, height: size).offset(x: max(0, (width - size) * progress))
                if let preview = dragging ?? hover, duration > 0 {
                    Text(Format.time(duration * preview)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .frame(width: 86, height: 30)
                        .background(.black.opacity(0.83), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.24)))
                        .offset(x: max(0, min(width - 86, width * preview - 43)), y: -29)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: geo.size.height).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                dragging = max(0, min(1, $0.location.x / max(1, width)))
            }.onEnded {
                commit(max(0, min(1, $0.location.x / max(1, width))))
                dragging = nil
            })
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = min(1, max(0, point.x / max(1, width))) }
                else { hover = nil }
            }
        }.frame(height: 22)
        .accessibilityElement(children: .ignore).accessibilityLabel("Playback position")
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            commit(min(1, max(0, progress + (direction == .increment ? 0.01 : -0.01))))
        }
    }
}
