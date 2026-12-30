import AVKit
import SwiftUI

struct AirPlayControls: View {
    let engine: PlaybackEngine

    var body: some View {
        Group {
            if engine.preparingAirPlay {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Preparing AirPlay")
                    if let progress = engine.preparationProgress {
                        Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    GlyphButton(symbol: "xmark", help: "Cancel AirPlay setup", size: 24) {
                        engine.cancelAirPlayPreparation()
                    }
                }
                .padding(.leading, 12).padding(.trailing, 6).frame(height: 36)
                .background(.black.opacity(0.65), in: Capsule())
            } else if let playback = engine.airPlay {
                HStack(spacing: 9) {
                    Text(engine.isCasting ? "AirPlay" : "Choose Apple TV")
                    if !engine.isCasting { Image(systemName: "arrow.right").foregroundStyle(Color.soft) }
                    AirPlayPicker(player: playback.player, engine: engine)
                        .frame(width: 42, height: 36)
                        .background(Color.orangeRed.opacity(0.17), in: RoundedRectangle(cornerRadius: 9))
                    if !engine.isCasting || engine.ended {
                        GlyphButton(symbol: "xmark", help: "Return to local player", size: 28) { engine.returnToMac() }
                    }
                }
            } else {
                Button { engine.beginAirPlay() } label: {
                    Label("AirPlay", systemImage: "airplayvideo")
                }
                .buttonStyle(ActionStyle(.glass, compact: true))
                .help("AirPlay to Apple TV")
            }
        }
        .font(.system(size: 13, weight: .semibold))
        .fixedSize()
    }
}

struct AirPlayNowPlaying: View {
    let movie: LocalMovie
    let engine: PlaybackEngine

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color.orangeRed.opacity(0.13), .ink, .black],
                           center: .center, startRadius: 0, endRadius: 520)
                .background(Color.ink).allowsHitTesting(false)
            VStack(spacing: 14) {
                Image(systemName: "airplayvideo").font(.system(size: 54, weight: .light))
                    .foregroundStyle(Color.orangeRed).accessibilityHidden(true)
                Text(engine.paused ? "Paused on AirPlay" : "Playing via AirPlay").font(.title.weight(.semibold))
                Text(movie.playbackTitle).foregroundStyle(Color.soft).lineLimit(2).multilineTextAlignment(.center)
                Button { engine.returnToMac() } label: { Label("Play on This Mac", systemImage: "macbook") }
                    .buttonStyle(ActionStyle(.secondary)).padding(.top, 8)
            }
            .frame(maxWidth: 520)
        }
    }
}

/// Let macOS handle discovery, pairing, and the route menu. Keep it bound to the
/// player that's decoding the selected video for the entire presentation.
private struct AirPlayPicker: NSViewRepresentable {
    let player: AVPlayer
    let engine: PlaybackEngine

    @MainActor final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        weak var engine: PlaybackEngine?
        nonisolated func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            Task { @MainActor [weak self] in self?.engine?.choosingRoute = true }
        }
        nonisolated func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
            Task { @MainActor [weak self] in self?.engine?.choosingRoute = false }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.delegate = context.coordinator
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.white, for: .normal)
        picker.setRoutePickerButtonColor(.systemOrange, for: .active)
        picker.toolTip = "Choose an AirPlay device"
        picker.setAccessibilityLabel("Choose an AirPlay device")
        return picker
    }

    func updateNSView(_ picker: AVRoutePickerView, context: Context) {
        context.coordinator.engine = engine
        if picker.player !== player { picker.player = player }
    }

    static func dismantleNSView(_ picker: AVRoutePickerView, coordinator: Coordinator) {
        coordinator.engine = nil
        picker.delegate = nil
        picker.player = nil
    }
}

/// Keep a local picture while choosing a receiver, with Spool's own transport UI.
struct AirPlayVideo: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView(frame: .zero)
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.allowsVideoFrameAnalysis = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}
