import AppKit
import Observation
import QuartzCore

/// Screen-space poses allow a transition to start from the exact point of an interrupted spring.
struct BubblePose: Equatable {
    enum Stage {
        case recording, processing, failure, library
        var size: CGSize {
            switch self {
            case .recording: CGSize(width: 284, height: 58)
            case .processing: CGSize(width: 360, height: 102)
            case .failure: CGSize(width: 380, height: 144)
            case .library: CGSize(width: 790, height: 560)
            }
        }
        var radius: CGFloat {
            switch self {
            case .recording: 29
            case .processing: 38
            case .failure: 31
            case .library: 16
            }
        }
    }

    var frame: CGRect
    var radius: CGFloat
    var opacity: CGFloat = 1
    var processing: CGFloat
    var failure: CGFloat
    var reveal: CGFloat

    init(_ stage: Stage, frame: CGRect) {
        self.frame = frame
        radius = stage.radius
        processing = stage == .recording ? 0 : 1
        failure = stage == .failure ? 1 : 0
        reveal = stage == .library ? 1 : 0
    }

    // Give the caption a clean exit before any of the library text is visible.
    var libraryOpacity: CGFloat { min(1, max(0, (reveal - 0.22) / 0.66)) }
    var captionOpacity: CGFloat { max(0, 2 * processing - 1) * max(0, 1 - reveal / 0.18) }

    var tucked: Self {
        var result = self
        result.frame = frame.insetBy(dx: frame.width * 0.09, dy: frame.height * 0.105).offsetBy(dx: 0, dy: -7)
        result.radius *= 0.79
        result.opacity = 0
        return result
    }

    func interpolated(to end: Self, fraction t: CGFloat) -> Self {
        guard t > 0 else { return self }
        guard t < 1 else { return end }
        // Analytic underdamped step. A single slight overshoot, independent of refresh rate.
        let spring = 1 - exp(-8 * t) * (cos(5.5 * t) + (8 / 5.5) * sin(5.5 * t))
        func mix(_ a: CGFloat, _ b: CGFloat, _ p: CGFloat) -> CGFloat { a + (b - a) * p }
        func fade(_ start: CGFloat, _ finish: CGFloat) -> CGFloat {
            let x = min(1, max(0, (t - start) / (finish - start)))
            return x * x * (3 - 2 * x)
        }

        var result = self
        result.frame = CGRect(x: mix(frame.minX, end.frame.minX, spring),
                              y: mix(frame.minY, end.frame.minY, spring),
                              width: mix(frame.width, end.frame.width, spring),
                              height: mix(frame.height, end.frame.height, spring))
        result.radius = mix(radius, end.radius, min(1, spring))
        result.opacity = mix(opacity, end.opacity, fade(0, 0.54))
        result.processing = mix(processing, end.processing, fade(0, 0.59))
        result.failure = mix(failure, end.failure, fade(0.05, 0.66))
        result.reveal = mix(reveal, end.reveal, fade(0.09, 0.78))
        return result
    }
}

@MainActor
@Observable
final class BubbleMotion: NSObject {
    private(set) var pose = BubblePose(.recording, frame: .zero)
    private(set) var viewport = CGRect.zero
    private(set) var librarySize = CGSize.zero
    private(set) var moving = false

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var startTime: CFTimeInterval = 0
    @ObservationIgnored private var duration: CFTimeInterval = 0
    @ObservationIgnored private var start = BubblePose(.recording, frame: .zero)
    @ObservationIgnored private var end = BubblePose(.recording, frame: .zero)
    @ObservationIgnored private var completion: (() -> Void)?
    @ObservationIgnored private weak var panel: NSPanel?

    func stop() {
        link?.invalidate()
        link = nil
        completion = nil
        moving = false
    }

    /// Allocate the union once. The window server never has to resize the panel per frame.
    func move(in panel: NSPanel, to target: BubblePose, duration: TimeInterval,
              completion: (() -> Void)? = nil) {
        stop()
        self.panel = panel
        start = panel.isVisible ? pose : target.tucked
        end = target
        self.completion = completion
        self.duration = duration
        librarySize = end.reveal == 1 ? end.frame.size : .zero
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || duration == 0 || start == end {
            settle()
            return
        }
        moving = true
        pose = start
        viewport = start.frame.union(target.frame).insetBy(dx: -14, dy: -14).integral
        panel.setFrame(viewport, display: true)
        panel.orderFrontRegardless()
        let link = panel.displayLink(target: self, selector: #selector(tick(_:)))
        self.link = link
        startTime = CACurrentMediaTime()
        link.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let fraction = (link.targetTimestamp - startTime) / duration
        if fraction >= 1 { settle() }
        else { pose = start.interpolated(to: end, fraction: fraction) }
    }

    private func settle() {
        let callback = completion
        stop()
        pose = end
        viewport = end.frame
        if let panel, end.opacity > 0, end.reveal < 1 {
            panel.setFrame(end.frame, display: true)
            panel.invalidateShadow()
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
        callback?()
    }

    func dragged(to rect: CGRect) {
        guard !moving else { return }
        viewport = rect
        pose.frame = rect
    }
}
