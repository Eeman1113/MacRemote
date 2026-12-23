import CoreVideo
import MacRemoteKit
import SwiftUI
import UIKit

/// How touches on the viewer behave.
enum WindowInteractionMode: String, CaseIterable, Identifiable {
    /// Pinch, pan and double-tap to zoom: a telescope.
    case view
    /// Tap clicks where you tap, touch-and-hold right-clicks, drag moves the pointer; two fingers pan the view.
    case control

    var id: String { rawValue }
}

/// Lets SwiftUI buttons drive the UIKit viewer (fit, zoom in/out).
@MainActor
final class WindowViewerController {
    fileprivate weak var view: WindowScrollView?

    var isZoomed: Bool { (view?.zoomScale ?? 1) > 1.01 }
    func fit() { view?.fit(animated: true) }
    func zoomIn() { view?.zoom(by: 1.6) }
    func zoomOut() { view?.zoom(by: 1 / 1.6) }

    #if DEBUG
    /// Screenshot hook (Debug only): zoom to `scale`, centred on a point given as 0...1 of the Mac display.
    func debugZoom(scale: CGFloat, normalizedCenter center: CGPoint) {
        view?.debugZoom(scale: scale, normalizedCenter: center)
    }
    #endif
}

#if DEBUG
extension WindowScrollView {
    fileprivate func debugZoom(scale: CGFloat, normalizedCenter center: CGPoint) {
        let size = frameView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let point = CGPoint(x: center.x * size.width, y: center.y * size.height)
        zoom(to: zoomRect(center: point, scale: min(scale, maximumZoomScale)), animated: false)
    }
}
#endif

struct WindowViewer: UIViewRepresentable {
    let model: WindowStreamModel
    let controller: WindowViewerController
    var mode: WindowInteractionMode
    /// Whether this viewer is on screen; only the visible viewer receives frames.
    var isActive = true
    /// Display size in points: the stream's aspect ratio and the pointer coordinate space.
    var displaySize: CGSize?
    let onZoomChange: (CGFloat) -> Void
    let onSingleTap: () -> Void
    let sendCommand: (RemoteCommand) -> Void

    func makeUIView(context: Context) -> WindowScrollView {
        let view = WindowScrollView()
        update(view)
        return view
    }

    func updateUIView(_ view: WindowScrollView, context: Context) {
        update(view)
    }

    static func dismantleUIView(_ view: WindowScrollView, coordinator: ()) {
        view.onViewportChange = nil
    }

    private func update(_ view: WindowScrollView) {
        if isActive {
            controller.view = view
            if model.sink !== view {
                model.sink = view
                // Becoming the visible viewer: tell the Mac this viewer's zoom (#13).
                view.reportViewport()
            }
        }
        view.mode = mode
        view.displayID = model.currentDisplay?.id
        view.sourcePixelWidth = CGFloat(model.currentDisplay?.pixelWidth ?? 0)
        if let displaySize { view.contentAspect = displaySize }
        // Only the visible viewer drives stream quality; a hidden one zoomed in mustn't keep detail mode on (#13).
        view.onViewportChange = isActive ? { [weak model] zoom, longEdge in
            model?.updateViewport(zoom: zoom, viewerLongEdgePixels: longEdge)
            onZoomChange(zoom)
        } : nil
        view.onSingleTap = onSingleTap
        view.sendCommand = sendCommand
    }
}

/// UIScrollView-based viewer: native pinch with focal point, momentum panning, bounce and double-tap zoom.
/// The frame is drawn by Core Animation straight from the decoded (IOSurface-backed) pixel buffer, so zooming
/// samples the real stream pixels rather than an upscaled preview.
final class WindowScrollView: UIScrollView, UIScrollViewDelegate, WindowFrameSink {
    let frameView = UIView()
    var mode = WindowInteractionMode.view { didSet { if mode != oldValue { applyMode() } } }
    var displayID: UInt32?
    /// The display's native pixel width: how much detail exists to zoom into.
    var sourcePixelWidth: CGFloat = 0 { didSet { if sourcePixelWidth != oldValue { updateMaximumZoom() } } }
    var contentAspect = CGSize(width: 16, height: 10) {
        didSet { if contentAspect != oldValue { setNeedsLayout(); fittedFor = .zero } }
    }
    var onViewportChange: ((Double, Int) -> Void)?
    var onSingleTap: (() -> Void)?
    var sendCommand: ((RemoteCommand) -> Void)?

    private var fittedFor = CGSize.zero
    private let doubleTap = UITapGestureRecognizer()
    private let singleTap = UITapGestureRecognizer()
    private let pointerPan = UIPanGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private var lastPointerSend: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        backgroundColor = .clear
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .normal
        bouncesZoom = true
        minimumZoomScale = 1
        maximumZoomScale = 8

        frameView.layer.contentsGravity = .resizeAspect
        frameView.layer.magnificationFilter = .linear
        frameView.layer.minificationFilter = .linear
        frameView.layer.cornerCurve = .continuous
        frameView.isAccessibilityElement = true
        frameView.accessibilityLabel = "Mac screen"
        frameView.accessibilityTraits = .image
        addSubview(frameView)

        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(handleDoubleTap))
        singleTap.addTarget(self, action: #selector(handleSingleTap))
        singleTap.require(toFail: doubleTap)
        pointerPan.maximumNumberOfTouches = 1
        pointerPan.addTarget(self, action: #selector(handlePointerPan))
        longPress.minimumPressDuration = 0.45
        longPress.addTarget(self, action: #selector(handleLongPress))
        for recognizer in [doubleTap, singleTap, pointerPan, longPress] { addGestureRecognizer(recognizer) }
        applyMode()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func applyMode() {
        let controlling = mode == .control
        // In Control mode one finger drives the Mac pointer; two fingers still pan the zoomed view.
        panGestureRecognizer.minimumNumberOfTouches = controlling ? 2 : 1
        pointerPan.isEnabled = controlling
        longPress.isEnabled = controlling
        // Double-tap zooms in View mode; in Control mode taps must click immediately (two taps = double-click).
        doubleTap.isEnabled = !controlling
    }

    // MARK: Frames

    func display(_ pixelBuffer: CVPixelBuffer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameView.layer.contents = pixelBuffer
        CATransaction.commit()
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if fittedFor != bounds.size {
            // New size (rotation, full screen) or new display: re-fit, keeping the zoom and the point being looked at.
            let previous = fittedFor
            fittedFor = bounds.size
            let previousZoom = zoomScale
            let focus = previous == .zero ? nil : convert(CGPoint(x: bounds.midX, y: bounds.midY), to: frameView)
            let oldSize = frameView.bounds.size
            setZoomScale(1, animated: false)
            let scale = min(bounds.width / contentAspect.width, bounds.height / contentAspect.height)
            let fitted = CGSize(width: contentAspect.width * scale, height: contentAspect.height * scale)
            frameView.frame = CGRect(origin: .zero, size: fitted)
            contentSize = fitted
            updateMaximumZoom()
            centerContent()
            if previousZoom > 1.01, let focus, oldSize.width > 0 {
                // Same spot, same magnification, in the new layout.
                let mapped = CGPoint(x: focus.x / oldSize.width * fitted.width, y: focus.y / oldSize.height * fitted.height)
                zoom(to: zoomRect(center: mapped, scale: min(previousZoom, maximumZoomScale)), animated: false)
            } else {
                contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
            }
            reportViewport()
        }
        centerContent()
    }

    /// Allow zooming until one stream pixel covers ~4 screen pixels; beyond that there's nothing more to see.
    private func updateMaximumZoom() {
        let fittedPixels = frameView.bounds.width * traitCollection.displayScale
        guard fittedPixels > 0 else { return }
        let sourcePixels = sourcePixelWidth > 0 ? sourcePixelWidth : contentAspect.width * 2
        maximumZoomScale = max(3, min(12, sourcePixels / fittedPixels * 4))
    }

    private func centerContent() {
        let horizontal = max(0, (bounds.width - contentSize.width) / 2)
        let vertical = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { frameView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContent()
        reportViewport()
    }

    func reportViewport() {
        let longEdgePixels = Int(max(frameView.bounds.width, frameView.bounds.height) * traitCollection.displayScale)
        onViewportChange?(Double(zoomScale), longEdgePixels)
    }

    func fit(animated: Bool) {
        setZoomScale(1, animated: animated)
    }

    func zoom(by factor: CGFloat) {
        let target = min(maximumZoomScale, max(minimumZoomScale, zoomScale * factor))
        let visibleCenter = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: frameView)
        zoom(to: zoomRect(center: visibleCenter, scale: target), animated: true)
    }

    private func zoomRect(center: CGPoint, scale: CGFloat) -> CGRect {
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        return CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
    }

    // MARK: Gestures

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.01 {
            setZoomScale(1, animated: true)
        } else {
            // Zoom to where the user tapped, enough to read normal-size text.
            let point = recognizer.location(in: frameView)
            zoom(to: zoomRect(center: point, scale: min(maximumZoomScale, 3)), animated: true)
        }
    }

    @objc private func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
        guard mode == .control, let point = normalized(recognizer.location(in: frameView)), let displayID else {
            onSingleTap?()
            return
        }
        haptic.impactOccurred()
        sendCommand?(.movePointerTo(display: displayID, x: point.x, y: point.y))
        sendCommand?(.mouseButton(.left, .click))
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let point = normalized(recognizer.location(in: frameView)), let displayID else { return }
        haptic.impactOccurred(intensity: 0.9)
        sendCommand?(.movePointerTo(display: displayID, x: point.x, y: point.y))
        sendCommand?(.mouseButton(.right, .click))
    }

    @objc private func handlePointerPan(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began || recognizer.state == .changed,
              let point = normalized(recognizer.location(in: frameView)), let displayID else { return }
        // ~60 updates a second is plenty for absolute positioning.
        let now = CACurrentMediaTime()
        guard now - lastPointerSend > 1.0 / 60 || recognizer.state == .began else { return }
        lastPointerSend = now
        sendCommand?(.movePointerTo(display: displayID, x: point.x, y: point.y))
    }

    /// A point in `frameView` coordinates as 0…1 of the display, or nil if outside it.
    private func normalized(_ point: CGPoint) -> (x: Double, y: Double)? {
        let size = frameView.bounds.size
        guard size.width > 0, size.height > 0, frameView.bounds.contains(point) else { return nil }
        return (Double(point.x / size.width), Double(point.y / size.height))
    }
}
