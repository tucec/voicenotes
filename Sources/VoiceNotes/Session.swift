import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class VoiceSession {
    enum Phase: Equatable {
        case idle, permission, recording, transcribing, writing, ready
        case failed(String)

        var isBusy: Bool { [.permission, .transcribing, .writing].contains(self) }
        var statusText: String {
            switch self {
            case .idle, .ready: ""
            case .permission: "Waiting for microphone"
            case .recording: "Recording"
            case .transcribing: "Transcribing"
            case .writing: "Writing notes"
            case .failed(let message): message
            }
        }
    }

    private(set) var phase = Phase.idle {
        didSet { if oldValue != phase { phaseChanged?() } }
    }
    var level: Double = 0
    var seconds: Int = 0
    var mode: CaptureMode {
        didSet { settings.set(mode.rawValue, forKey: "mode") }
    }
    var engine: SummaryEngine {
        didSet { settings.set(engine.rawValue, forKey: "engine") }
    }
    var speechLanguage: String {
        didSet { settings.set(speechLanguage, forKey: "speechLanguage") }
    }

    private(set) var completedNoteID: SavedNote.ID?
    private(set) var transcript = ""
    private(set) var preview = ""
    @ObservationIgnored var phaseChanged: (() -> Void)?
    @ObservationIgnored let library: NoteLibrary
    @ObservationIgnored private let audio: any RecordingAudio
    @ObservationIgnored private let settings: UserDefaults
    @ObservationIgnored private let authorized: () -> AVAuthorizationStatus
    @ObservationIgnored private let transcribe: (URL, String, @escaping TranscriptUpdate) async throws -> String
    @ObservationIgnored private let summarize: (String, SummaryEngine) async throws -> VoiceNote
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var pendingNote: SavedNote?
    @ObservationIgnored private var targetNoteID: SavedNote.ID?
    @ObservationIgnored private var duration: TimeInterval = 0
    @ObservationIgnored private var meter: Task<Void, Never>?
    @ObservationIgnored private var processing: Task<Void, Never>?
    @ObservationIgnored private var shortcutOwnsRecording = false

    init(library: NoteLibrary = NoteLibrary(),
         audio: any RecordingAudio = AudioCapture(),
         settings: UserDefaults = .standard,
         authorized: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) },
         transcribe: @escaping (URL, String, @escaping TranscriptUpdate) async throws -> String = Transcription.transcribe,
         summarize: @escaping (String, SummaryEngine) async throws -> VoiceNote = NoteSummarizer.summarize) {
        self.library = library
        self.audio = audio
        self.settings = settings
        self.authorized = authorized
        self.transcribe = transcribe
        self.summarize = summarize
        mode = CaptureMode(rawValue: settings.string(forKey: "mode") ?? "") ?? .hold
        engine = SummaryEngine(rawValue: settings.string(forKey: "engine") ?? "") ?? .onDevice
        speechLanguage = settings.string(forKey: "speechLanguage") ?? Locale.current.identifier
    }

    var canRetry: Bool { file != nil || !transcript.isEmpty || pendingNote != nil }
    var hasPendingFailure: Bool {
        if case .failed = phase { return canRetry }
        return false
    }
    var canStart: Bool { !phase.isBusy && phase != .recording && !hasPendingFailure }
    var timerText: String { String(format: "%02d:%02d", seconds / 60, seconds % 60) }

    func dismiss() {
        guard case .failed = phase else { return }
        AudioCapture.remove(file)
        file = nil
        transcript = ""
        pendingNote = nil
        targetNoteID = nil
        preview = ""
        phase = .idle
    }

    func shortcutPressed() {
        if mode == .toggle {
            toggleRecording()
        } else if phase != .recording {
            start(fromShortcut: true)
        }
    }

    func shortcutReleased() {
        if shortcutOwnsRecording, phase == .recording { finish() }
    }

    func toggleRecording(into noteID: SavedNote.ID? = nil) {
        if phase == .recording { finish() }
        else { start(fromShortcut: false, into: noteID) }
    }

    func retry() {
        guard case .failed = phase, canRetry else { return }
        process()
    }

    func interruptRecording() {
        guard phase == .recording else { return }
        meter?.cancel()
        AudioCapture.remove(audio.stop())
        shortcutOwnsRecording = false
        phase = .idle
    }

    func tearDown() {
        interruptRecording()
        processing?.cancel()
        AudioCapture.remove(file)
    }

    private func start(fromShortcut: Bool, into noteID: SavedNote.ID? = nil) {
        guard canStart else { return }
        switch authorized() {
        case .authorized:
            begin(fromShortcut: fromShortcut, into: noteID)
        case .notDetermined:
            phase = .permission
            Task {
                if await AVCaptureDevice.requestAccess(for: .audio) {
                    if fromShortcut { phase = .idle }
                    else { begin(fromShortcut: false, into: noteID) }
                } else {
                    phase = .failed("Allow VoiceNotes to use the microphone in System Settings → Privacy & Security.")
                }
            }
        default:
            phase = .failed("Allow VoiceNotes to use the microphone in System Settings → Privacy & Security.")
        }
    }

    private func begin(fromShortcut: Bool, into noteID: SavedNote.ID?) {
        do {
            try audio.start()
            targetNoteID = noteID
            AudioCapture.remove(file)
            file = nil
            pendingNote = nil
            transcript = ""
            completedNoteID = nil
            preview = ""
            level = 0
            seconds = 0
            shortcutOwnsRecording = fromShortcut
            phase = .recording
            meter = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.phase == .recording else { return }
                    let target = self.audio.level()
                    self.level += (target - self.level) * (target > self.level ? 0.54 : 0.14)
                    self.seconds = Int(self.audio.elapsed)
                    if self.seconds >= 720 { self.finish(); return }
                    try? await Task.sleep(for: .milliseconds(32))
                }
            }
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func finish() {
        meter?.cancel()
        shortcutOwnsRecording = false
        duration = audio.elapsed
        file = audio.stop()
        guard duration > 0.28, file != nil else {
            AudioCapture.remove(file)
            file = nil
            phase = .idle
            return
        }
        process()
    }

    private func process() {
        let selectedEngine = engine
        let selectedLanguage = speechLanguage
        phase = transcript.isEmpty ? .transcribing : .writing
        processing = Task {
            do {
                if transcript.isEmpty {
                    guard let file else { throw VoiceNotesError.noSpeech }
                    preview = ""
                    transcript = try await transcribe(file, selectedLanguage) { [weak self] text in
                        guard let self, self.phase == .transcribing, !Task.isCancelled else { return }
                        self.preview = text
                    }
                    preview = transcript
                    try Task.checkCancellation()
                    AudioCapture.remove(file)
                    self.file = nil
                }
                phase = .writing
                if pendingNote == nil {
                    let summary = try await summarize(transcript, selectedEngine)
                    try Task.checkCancellation()
                    pendingNote = SavedNote(note: summary, transcript: transcript, duration: duration)
                }
                guard let pendingNote else { return }
                if let targetNoteID {
                    try library.append(pendingNote, to: targetNoteID)
                } else {
                    try library.add(pendingNote)
                }
                completedNoteID = targetNoteID ?? pendingNote.id
                targetNoteID = nil
                self.pendingNote = nil
                transcript = ""
                phase = .ready
            } catch VoiceNotesError.noSpeech {
                AudioCapture.remove(file)
                file = nil
                if !Task.isCancelled { phase = .failed(VoiceNotesError.noSpeech.localizedDescription) }
            } catch {
                if !Task.isCancelled { phase = .failed(error.localizedDescription) }
            }
        }
    }
}
