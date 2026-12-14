import CoreGraphics
import Foundation

struct OverlayPlacement: Codable, Equatable {
    var display: UInt32
    var x: CGFloat
    var y: CGFloat

    static func defaultOrigin(in frame: CGRect, size: CGSize) -> CGPoint {
        clamp(CGPoint(x: frame.midX - size.width / 2, y: frame.minY + 14), to: frame, size: size)
    }

    init(display: UInt32, origin: CGPoint, frame: CGRect, size: CGSize) {
        let origin = Self.clamp(origin, to: frame, size: size)
        self.display = display
        x = (origin.x - frame.minX) / max(1, frame.width - size.width)
        y = (origin.y - frame.minY) / max(1, frame.height - size.height)
    }

    func origin(in frame: CGRect, size: CGSize) -> CGPoint {
        let point = CGPoint(x: frame.minX + x * (frame.width - size.width),
                            y: frame.minY + y * (frame.height - size.height))
        return Self.clamp(point, to: frame, size: size)
    }

    static func libraryFrame(previous: CGRect, in frame: CGRect) -> CGRect {
        let size = CGSize(width: min(previous.width, frame.width),
                          height: min(previous.height, frame.height))
        let centered = CGPoint(x: (frame.midX - size.width / 2).rounded(),
                               y: (frame.midY - size.height / 2).rounded())
        let preferred = frame.contains(CGPoint(x: previous.midX, y: previous.midY)) ? previous.origin : centered
        return CGRect(origin: clamp(preferred, to: frame, size: size), size: size)
    }

    private static func clamp(_ point: CGPoint, to frame: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: max(frame.minX, min(point.x, frame.maxX - size.width)),
                y: max(frame.minY, min(point.y, frame.maxY - size.height)))
    }
}
