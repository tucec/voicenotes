import AppKit
import SwiftUI

struct ActivityBubble: View {
    let session: VoiceSession
    let motion: BubbleMotion
    let library: NoteWindow
    let openSettings: () -> Void
    let dragEnded: (NSWindow) -> Void
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let pose = motion.pose
        let shape = RoundedRectangle(cornerRadius: pose.radius, style: .continuous)
        let reveal = pose.reveal
        let stage = pose.frame.size
        let unfold = min(1, reveal * 1.5)
        ZStack {
            if !solid { Rectangle().fill(.ultraThinMaterial) }
            LinearGradient(stops: [
                .init(color: Color(white: 0.195), location: 0),
                .init(color: Color(white: 0.09), location: 0.41),
                .init(color: Color(white: 0.036), location: 0.78),
                .init(color: Color(white: 0.12), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            .opacity(solid ? 1 : 0.89)

            RadialGradient(colors: [.white.opacity(0.075), .clear], center: .topLeading,
                           startRadius: 0, endRadius: 155)
            if motion.librarySize != .zero {
                library
                    .frame(width: motion.librarySize.width, height: motion.librarySize.height)
                    .scaleEffect(0.968 + 0.032 * unfold)
                    .offset(y: 11 * (1 - unfold))
                    .opacity(pose.libraryOpacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if pose.processing < 0.75 {
                recording(collapse: pose.processing)
                    .scaleEffect(0.92 + 0.08 * pose.opacity)
                    .opacity(max(0, 1 - pose.processing / 0.72))
            }
            if pose.processing > 0, pose.failure < 1, reveal < 1 {
                ProcessingView(session: session, pose: pose)
                    .frame(width: BubblePose.Stage.processing.size.width,
                           height: BubblePose.Stage.processing.size.height)
                    .overlay { dragSurface }
                    .opacity(max(0, 1 - 2 * pose.failure))
            }
            if pose.failure > 0 {
                FailureView(session: session, openSettings: openSettings, drag: dragSurface)
                    .frame(width: BubblePose.Stage.failure.size.width, height: BubblePose.Stage.failure.size.height)
                    .opacity(min(1, max(0, (pose.failure - 0.3) / 0.7)))
            }
        }
        .frame(width: stage.width, height: stage.height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.64), location: 0.02),
                .init(color: .white.opacity(0.18), location: 0.29),
                .init(color: .white.opacity(0.06), location: 0.68),
                .init(color: .white.opacity(0.36), location: 1)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.85)
            .opacity(1 - reveal * 0.75)
            .allowsHitTesting(false)
        }
        .foregroundStyle(.white)
        .opacity(pose.opacity)
        .position(x: pose.frame.midX - motion.viewport.minX, y: motion.viewport.maxY - pose.frame.midY)
        .preferredColorScheme(.dark)
        .allowsHitTesting(!motion.moving)
    }

    private var dragSurface: some View {
        DragSurface(ended: dragEnded)
    }

    private func recording(collapse: Double) -> some View {
        let controls = max(0, 1 - 3.8 * collapse)
        return HStack(spacing: 9) {
            HStack(spacing: 13) {
                Circle().fill(.white).frame(width: 5, height: 5)
                    .shadow(color: .white.opacity(0.65), radius: 4)
                    .opacity(controls)
                LiveWave(level: session.level).frame(height: 38)
                    .scaleEffect(x: 1 - collapse, y: 1 - 0.64 * collapse)
                    .offset(x: -78 * collapse)
                Text(session.timerText)
                    .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Color(white: 0.88))
                    .contentTransition(.numericText())
                    .opacity(controls)
            }
            .frame(maxHeight: .infinity)
            .overlay { dragSurface }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recording")
            .accessibilityValue(session.timerText)
            Button { session.toggleRecording() } label: {
                ZStack {
                    Circle().fill(.white.opacity(0.12))
                    Circle().strokeBorder(.white.opacity(0.20), lineWidth: 0.65)
                    RoundedRectangle(cornerRadius: 2.6).fill(.white).frame(width: 10, height: 10)
                }
                .frame(width: 31, height: 31)
                .contentShape(Circle())
            }
            .buttonStyle(BubbleButton())
            .opacity(controls)
            .accessibilityLabel("Stop recording")
            .help("Stop recording")
        }
        .padding(.leading, 21)
        .padding(.trailing, 14)
        .frame(width: BubblePose.Stage.recording.size.width, height: BubblePose.Stage.recording.size.height)
    }
}

private struct ProcessingView: View {
    let session: VoiceSession
    let pose: BubblePose
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var caption: String {
        switch session.phase {
        case .writing, .ready: "Writing notes"
        case .failed where !session.transcript.isEmpty: "Writing notes"
        case .permission: "Waiting for microphone"
        default: "Transcribing"
        }
    }

    private var passage: String {
        if !session.preview.isEmpty {
            let text = session.preview
            if session.phase == .transcribing, text.utf8.count > 80 {
                return "…" + text.suffix(77)
            }
            return String(text.prefix(160))
        }
        return session.phase == .permission ? "Allow access to start recording." : "Turning speech into text on this Mac."
    }

    var body: some View {
        // The compressed waveform gathers into the globe. On completion it travels to
        // the waveform mark in the library header while the note comes into focus.
        let formation = pose.processing
        let reveal = pose.reveal
        let size = pose.frame.size
        let gather = min(1, reveal * 1.5)
        let fadeIn = min(1, max(0, (formation - 0.26) / 0.56))
        let fadeOut = min(1, max(0, (reveal - 0.48) / 0.48))
        let dx = 78 * (1 - formation) + gather * (159 - size.width / 2)
        let dy = gather * (30 - size.height / 2)
        HStack(spacing: 13) {
            ParticleGlobe().frame(width: 81, height: 81)
                .scaleEffect((0.4 + 0.6 * formation) * (1 - 0.79 * gather))
                .offset(x: dx, y: dy)
                .opacity(fadeIn * (1 - fadeOut))
            VStack(alignment: .leading, spacing: 6) {
                Text(caption)
                    .font(.system(size: 14, weight: .semibold))
                    .contentTransition(.opacity)
                Text(passage)
                    .font(.system(size: 12, weight: .regular))
                    .lineSpacing(2.4).foregroundStyle(Color(white: 0.73))
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(session.phase == .transcribing ? .head : .tail)
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(reduced ? nil : .easeInOut(duration: 0.26), value: caption)
            .animation(reduced ? nil : .easeInOut(duration: 0.2), value: passage)
            .offset(y: 6 * (1 - formation))
            .opacity(pose.captionOpacity)
        }
        .padding(.leading, 12)
        .padding(.trailing, 26)
        .accessibilityElement(children: .combine)
    }
}

private struct FailureView<Drag: View>: View {
    let session: VoiceSession
    let openSettings: () -> Void
    let drag: Drag
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Label(session.transcript.isEmpty ? "Couldn’t finish the note" : "Transcript available",
                      systemImage: "waveform.badge.exclamationmark")
                    .font(.system(size: 13, weight: .semibold))
                Text(session.phase.statusText).font(.system(size: 12))
                    .lineSpacing(1.5).foregroundStyle(secondaryText).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay { drag }
            HStack(spacing: 8) {
                if session.canRetry {
                    Button("Retry", action: session.retry)
                }
                if !session.transcript.isEmpty {
                    Button(copied ? "Copied" : "Copy text") {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(session.transcript, forType: .string)
                    }
                }
                Button("Settings", action: openSettings)
                Spacer()
                Button(session.canRetry ? "Discard" : "Dismiss", action: session.dismiss)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 23)
        .padding(.vertical, 13)
    }
}

struct BubbleButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.76 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.93 : 1)
            .animation(reduced ? nil : .spring(duration: 0.25, bounce: 0.15), value: configuration.isPressed)
    }
}

private struct DragSurface: NSViewRepresentable {
    let ended: (NSWindow) -> Void

    func makeNSView(context: Context) -> BarDragSurface { BarDragSurface() }
    func updateNSView(_ view: BarDragSurface, context: Context) { view.onDragEnd = ended }
}

private final class BarDragSurface: NSView {
    var onDragEnd: ((NSWindow) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    private var anchor: CGPoint?
    private var initial: CGRect?
    private var moved = false

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        anchor = window.convertPoint(toScreen: event.locationInWindow)
        initial = window.frame
        moved = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let initial, let window, initial.size == window.frame.size else { return }
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let dx = point.x - anchor.x
        let dy = point.y - anchor.y
        guard moved || hypot(dx, dy) > 2 else { return }
        if !moved { NSCursor.closedHand.set() }
        moved = true
        window.setFrameOrigin(CGPoint(x: initial.minX + dx, y: initial.minY + dy))
    }

    override func mouseUp(with event: NSEvent) {
        if moved, let window, window.frame.size == initial?.size {
            onDragEnd?(window)
            window.invalidateCursorRects(for: self)
        }
        anchor = nil
        initial = nil
        moved = false
    }
}
