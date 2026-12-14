import AppKit
import AVFoundation
import Carbon
import Foundation
import Testing
@testable import VoiceNotes

private let fixtureNote = VoiceNote(title: "Camera pickup", summary: "Pick up the camera on Friday.",
                                    points: ["Bring the receipt."], actions: ["Set a reminder."])

@MainActor
private final class TestAudio: RecordingAudio {
    let url: URL
    var elapsed: TimeInterval = 2.5
    var starts = 0
    var stops = 0
    var samples = 0

    init(url: URL) { self.url = url }
    func start() throws {
        starts += 1
        try Data("audio fixture".utf8).write(to: url)
    }
    func level() -> Double { samples += 1; return 0.82 }
    func stop() -> URL? { stops += 1; return url }
}

@MainActor
@Test(arguments: [CaptureMode.hold, .toggle])
func recordingMetersProcessesAndPersists(mode: CaptureMode) async throws {
    let directory = URL.temporaryDirectory.appending(path: "VoiceNotesTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let settingsName = "VoiceNotesTest.\(UUID().uuidString)"
    let settings = try #require(UserDefaults(suiteName: settingsName))
    defer { settings.removePersistentDomain(forName: settingsName) }
    settings.set(mode.rawValue, forKey: "mode")
    settings.set("en-US", forKey: "speechLanguage")
    let database = directory.appending(path: "Notes.json")
    let library = NoteLibrary(file: database)
    let audio = TestAudio(url: directory.appending(path: "recording.m4a"))
    let session = VoiceSession(
        library: library, audio: audio, settings: settings, authorized: { .authorized },
        transcribe: { url, language, update in
            update("Remember the tripod")
            #expect(language == "en-US")
            let fixture = try String(contentsOf: url, encoding: .utf8)
            #expect(fixture == "audio fixture")
            return "Remember the tripod on Friday."
        },
        summarize: { transcript, engine in
            #expect(transcript == "Remember the tripod on Friday.")
            #expect(engine == .onDevice)
            return VoiceNote(title: "Friday", summary: "Bring the tripod.", points: [], actions: ["Pack the tripod."])
        }
    )
    var writingPreview = ""
    var phases: [VoiceSession.Phase] = []
    session.phaseChanged = { [weak session] in
        if let session {
            phases.append(session.phase)
            if session.phase == .writing { writingPreview = session.preview }
        }
    }
    session.shortcutPressed()
    #expect(session.phase == .recording)
    if mode == .toggle {
        session.shortcutReleased()
        #expect(session.phase == .recording)
    }
    for _ in 0..<40 where session.level == 0 { try await Task.sleep(for: .milliseconds(12)) }
    #expect(session.level > 0.3)
    #expect(audio.samples > 0)

    if mode == .hold { session.shortcutReleased() }
    else { session.shortcutPressed() }
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }

    #expect(phases == [.recording, .transcribing, .writing, .ready])
    #expect(writingPreview == "Remember the tripod on Friday.")
    #expect(audio.starts == 1 && audio.stops == 1)
    #expect(!FileManager.default.fileExists(atPath: audio.url.path))
    let saved = try #require(library.notes.first)
    #expect(saved.id == session.completedNoteID)
    #expect(saved.transcript == "Remember the tripod on Friday.")
    #expect(saved.duration == 2.5)
    #expect(NoteLibrary(file: database).notes == [saved])
}

@MainActor
@Test func noteLibraryKeepsEditsAcrossReopens() throws {
    let folder = URL.temporaryDirectory.appending(path: "VoiceNotesLibrary-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Notes.json")
    let library = NoteLibrary(file: file)
    var earlier = SavedNote(createdAt: Date(timeIntervalSince1970: 20), note: fixtureNote,
                            transcript: "A discussion about the CAMERA.", duration: 9)
    let later = SavedNote(createdAt: Date(timeIntervalSince1970: 40), note: fixtureNote,
                          transcript: "Remember the keys.", duration: 13)
    try library.add(earlier)
    try library.add(later)
    #expect(library.records(matching: "").map(\.id) == [later.id, earlier.id])
    earlier.note.title = "Check the lens"
    earlier.pinned = true
    try library.update(earlier)
    let reopened = NoteLibrary(file: file)
    #expect(reopened.records(matching: "").map(\.id) == [earlier.id, later.id])
    #expect(reopened.records(matching: "discussion about the camera") == [earlier])
    try reopened.delete(earlier.id)
    #expect(NoteLibrary(file: file).notes == [later])
}

@MainActor
@Test func unreadableLibraryIsNeverOverwritten() throws {
    let file = URL.temporaryDirectory.appending(path: "UnreadableNotes-\(UUID().uuidString).json")
    let original = Data("unreadable contents".utf8)
    try original.write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let library = NoteLibrary(file: file)
    #expect(library.loadError != nil)
    #expect(throws: LibraryError.self) { try library.add(SavedNote.blank()) }
    #expect(try Data(contentsOf: file) == original)
}

@Test func positionStartsAboveTheDockAndPreservesTheDraggedDisplay() throws {
    let size = CGSize(width: 252, height: 54)
    let display = CGRect(x: 1_440, y: -260, width: 1_440, height: 810)
    #expect(OverlayPlacement.defaultOrigin(in: display, size: size) == CGPoint(x: 2_034, y: -246))
    let origin = CGPoint(x: 1_860, y: 90)
    let placed = OverlayPlacement(display: 23, origin: origin, frame: display, size: size)
    let decoded = try JSONDecoder().decode(OverlayPlacement.self, from: JSONEncoder().encode(placed))
    #expect(decoded.display == 23 && decoded.origin(in: display, size: size) == origin)
    let moved = CGRect(x: -1_600, y: 0, width: 1_600, height: 910)
    let restored = CGRect(origin: decoded.origin(in: moved, size: size), size: size)
    #expect(moved.contains(restored))
}

@MainActor
@Test func shortcutIgnoresPrintableModifierTransformationsAndRejectsBareTyping() throws {
    func event(_ flags: NSEvent.ModifierFlags, code: UInt16, characters: String) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: 0, context: nil, characters: characters,
                                     charactersIgnoringModifiers: "k", isARepeat: false, keyCode: code))
    }
    let input = try event([.control, .option], code: UInt16(kVK_ANSI_K), characters: "˚")
    let shortcut = try #require(RecordingShortcut(event: input))
    #expect(shortcut.modifiers == UInt32(controlKey | optionKey))
    #expect(shortcut.keyCode == UInt32(kVK_ANSI_K))
    #expect(try RecordingShortcut(event: event([], code: UInt16(kVK_ANSI_K), characters: "k")) == nil)
}

@MainActor
@Test func summaryRetryReusesTranscriptAndOnlySavesOneNote() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let audio = TestAudio(url: folder.appending(path: "retry.m4a"))
    let library = NoteLibrary(file: folder.appending(path: "notes.json"))
    var transcriptions = 0
    var summaries = 0
    let session = VoiceSession(library: library, audio: audio, authorized: { .authorized },
        transcribe: { _, _, update in
            transcriptions += 1
            update("Pick up")
            return "Pick up the camera."
        }, summarize: { _, _ in
            summaries += 1
            if summaries == 1 { throw VoiceNotesError.missingKey }
            return fixtureNote
        })
    session.toggleRecording()
    session.toggleRecording()
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }
    #expect(session.phase == .failed(VoiceNotesError.missingKey.localizedDescription))
    #expect(session.canRetry && session.transcript == "Pick up the camera.")
    #expect(!FileManager.default.fileExists(atPath: audio.url.path))
    #expect(library.notes.isEmpty)
    session.retry()
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }
    #expect(session.phase == .ready)
    #expect(!session.canRetry)
    #expect(library.notes.count == 1 && transcriptions == 1 && summaries == 2)
}

@MainActor
@Test func failedTranscriptionKeepsAudioForRetryUntilExplicitlyDiscarded() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let audio = TestAudio(url: folder.appending(path: "capture.m4a"))
    let library = NoteLibrary(file: folder.appending(path: "notes.json"))
    let session = VoiceSession(library: library, audio: audio, authorized: { .authorized },
        transcribe: { _, _, update in
            update("Unfinished")
            throw VoiceNotesError.unsupportedLanguage
        })
    session.toggleRecording()
    session.toggleRecording()
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }
    #expect(session.canRetry && session.transcript.isEmpty)
    #expect(FileManager.default.fileExists(atPath: audio.url.path))
    session.dismiss()
    #expect(session.phase == .idle && !session.canRetry)
    #expect(!FileManager.default.fileExists(atPath: audio.url.path))
    #expect(library.notes.isEmpty)
}

@MainActor
@Test func typedNoteAndLegacyEditsSurviveReopening() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Notes.json")
    let old = SavedNote(note: fixtureNote, transcript: "Camera ready Friday.", duration: 8)
    // The previous file format has no editedBody or updatedAt keys.
    try JSONEncoder().encode([old]).write(to: file)
    let library = NoteLibrary(file: file)
    let draft = LibrarySelection(library: library)
    #expect(draft.body.contains("Bring the receipt."))
    draft.body = "Pickup moved to **Saturday**."
    draft.newNote() // Switching flushes the previous note immediately.
    let typedID = try #require(draft.id)
    #expect(draft.wantsEditing && draft.title.isEmpty && draft.body.isEmpty)
    draft.title = "Weekend"
    draft.body = "## Plans\n\n- Pick up camera"
    #expect(draft.flush())

    let reopened = NoteLibrary(file: file)
    #expect(reopened.record(old.id)?.transcript == old.transcript)
    #expect(reopened.record(old.id)?.markdown.contains("**Saturday**") == true)
    #expect(reopened.records(matching: "receipt").isEmpty)
    #expect(reopened.record(typedID)?.markdown == "# Weekend\n\n## Plans\n\n- Pick up camera")
}

@MainActor
@Test func aRecordingRetriesAndAppendsToTheSameEditedNote() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "Notes.json")
    let audio = TestAudio(url: folder.appending(path: "capture.m4a"))
    let library = NoteLibrary(file: file)
    var note = SavedNote.blank()
    note.note.title = "Trip"
    note.editedBody = "Details I **typed**.\n\n- Pack a bag"
    note.transcript = "Original clip."
    note.duration = 4
    note.pinned = true
    try library.add(note)
    var attempts = 0
    let session = VoiceSession(library: library, audio: audio, authorized: { .authorized },
        transcribe: { _, _, _ in "Pick up the camera." },
        summarize: { _, _ in
            attempts += 1
            if attempts == 1 { throw VoiceNotesError.missingKey }
            return fixtureNote
        }
    )
    session.toggleRecording(into: note.id)
    session.toggleRecording()
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }
    #expect(session.hasPendingFailure && library.notes == [note])
    session.retry()
    for _ in 0..<80 where session.phase.isBusy { try await Task.sleep(for: .milliseconds(12)) }

    let saved = try #require(NoteLibrary(file: file).record(note.id))
    #expect(session.phase == .ready && session.completedNoteID == note.id)
    #expect(library.notes.count == 1 && saved.pinned)
    #expect(saved.title == "Trip")
    #expect(saved.body.hasPrefix(note.body + "\n\n## Camera pickup"))
    #expect(saved.transcript == "Original clip.\n\nPick up the camera.")
    #expect(saved.duration == 6.5)
}
