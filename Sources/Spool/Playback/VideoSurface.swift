import AppKit
import SwiftUI

/// Ignore the transient 1x1 drawable that MoltenVK requests when retiring a swap chain.
private final class MovieLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if newValue.width > 1 && newValue.height > 1 && newValue != super.drawableSize {
                super.drawableSize = newValue
            }
        }
    }
}

/// The embedded MoltenVK backend reads drawableSize only on a video reconfiguration.
/// Keep that buffer stable and scale the *presented* layer, including when mpv is paused.
@MainActor final class VideoOutput {
    let layer: CAMetalLayer = MovieLayer()
    private var pixels = CGSize(width: 1920, height: 1080)
    private var picture: CGSize?
    private var viewport: CGRect = .zero
    private var scale: CGFloat = 1

    init() {
        layer.framebufferOnly = true
        layer.backgroundColor = NSColor.black.cgColor
    }

    /// Pick a canvas before mpv creates its first swap chain. Keep subtitles sharp on
    /// small sources without allocating an unbounded texture for very large files.
    func prepare(for source: CGSize) {
        guard source.width.isFinite, source.height.isFinite, min(source.width, source.height) > 1 else { return }
        let longest = max(source.width, source.height)
        let factor = min(4096, max(1920, longest)) / longest
        let size = CGSize(width: (source.width * factor).rounded(), height: (source.height * factor).rounded())
        guard min(size.width, size.height) > 1 else { return }
        pixels = size
        picture = nil
        layout()
    }

    /// mpv may letterbox the video inside the canvas, e.g. for anamorphic material.
    func setPictureSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size.width <= pixels.width, size.height <= pixels.height else { return }
        picture = size
        layout()
    }

    func resize(in bounds: CGRect, scale: CGFloat) {
        guard bounds.width > 0, bounds.height > 0, scale > 0 else { return }
        viewport = bounds
        self.scale = scale
        layout()
    }

    private func layout() {
        guard !viewport.isEmpty else { return }
        let visible = picture ?? pixels
        let fit = min(viewport.width / visible.width, viewport.height / visible.height) * scale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contentsScale = scale
        layer.bounds = CGRect(x: 0, y: 0, width: pixels.width / scale, height: pixels.height / scale)
        layer.drawableSize = pixels
        layer.position = CGPoint(x: viewport.midX, y: viewport.midY)
        layer.setAffineTransform(CGAffineTransform(scaleX: fit, y: fit))
        CATransaction.commit()
    }
}

struct VideoSurface: NSViewRepresentable {
    let onReady: (VideoOutput) -> Void

    final class Surface: NSView {
        let output = VideoOutput()
        var onReady: ((VideoOutput) -> Void)?
        private var started = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(output.layer)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); resize() }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
        override func layout() { super.layout(); resize() }
        override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); resize() }
        override func viewDidEndLiveResize() { super.viewDidEndLiveResize(); resize() }

        private func resize() {
            guard let window, bounds.width > 1, bounds.height > 1 else { return }
            output.resize(in: bounds, scale: window.backingScaleFactor)
            if !started {
                started = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    guard self.window != nil else { self.started = false; return }
                    self.onReady?(self.output)
                }
            }
        }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface(frame: .zero)
        view.onReady = onReady
        return view
    }
    func updateNSView(_ nsView: Surface, context: Context) { nsView.onReady = onReady }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.onReady = nil }
}
