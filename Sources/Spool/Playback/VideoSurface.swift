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

struct VideoSurface: NSViewRepresentable {
    let onReady: (CAMetalLayer) -> Void

    final class Surface: NSView {
        fileprivate let movieLayer = MovieLayer()
        var onReady: ((CAMetalLayer) -> Void)?
        private var started = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            movieLayer.framebufferOnly = true
            movieLayer.backgroundColor = NSColor.black.cgColor
            layer = movieLayer
            wantsLayer = true
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); resize() }
        override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
        override func layout() { super.layout(); resize() }

        private func resize() {
            guard let window, bounds.width > 1, bounds.height > 1 else { return }
            movieLayer.contentsScale = window.backingScaleFactor
            movieLayer.drawableSize = convertToBacking(bounds).size
            if !started {
                started = true
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil else { return }
                    self.onReady?(self.movieLayer)
                }
            }
        }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface(frame: .zero)
        view.onReady = onReady
        return view
    }
    func updateNSView(_ nsView: Surface, context: Context) {}
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.onReady = nil }
}
