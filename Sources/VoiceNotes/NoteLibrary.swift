import Foundation
import Observation

struct SavedNote: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var createdAt = Date()
    var note: VoiceNote
    var transcript: String
    var duration: TimeInterval
    var pinned = false

    var editedBody: String?
    var updatedAt: Date?

    var title: String { note.title.isEmpty ? "Untitled" : note.title }
    var body: String { editedBody ?? note.markdownBody() }
    var markdown: String { body.isEmpty ? "# \(title)" : "# \(title)\n\n\(body)" }

    static func blank() -> Self {
        SavedNote(note: VoiceNote(title: "", summary: "", points: [], actions: []),
                  transcript: "", duration: 0, editedBody: "")
    }
}

@MainActor
@Observable
final class NoteLibrary {
    private(set) var notes: [SavedNote] = []
    private(set) var loadError: String?
    private let file: URL

    init(file: URL = URL.applicationSupportDirectory.appending(path: "VoiceNotes/Notes.json")) {
        self.file = file
        do {
            notes = try JSONDecoder().decode([SavedNote].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // First launch.
        } catch {
            loadError = error.localizedDescription
        }
    }

    func records(matching query: String) -> [SavedNote] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return notes.filter { note in
            query.isEmpty || [note.title, note.body, note.transcript].contains {
                $0.localizedStandardContains(query)
            }
        }.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.createdAt > $1.createdAt
        }
    }

    func record(_ id: SavedNote.ID?) -> SavedNote? {
        notes.first { $0.id == id }
    }

    func saveEdits(to id: SavedNote.ID, title: String, body: String) throws {
        guard var item = record(id) else { throw LibraryError.missingNote }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard item.note.title != title || item.body != body else { return }
        item.note.title = title
        item.editedBody = body
        item.updatedAt = .now
        try update(item)
    }

    func append(_ recording: SavedNote, to id: SavedNote.ID) throws {
        guard var item = record(id) else { throw LibraryError.missingNote }
        let section = "## \(recording.title)\n\n" + recording.note.markdownBody(headingLevel: 3)
        let existing = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        item.editedBody = existing.isEmpty ? section : item.body + "\n\n" + section
        let separator = "\n\n"
        item.transcript = [item.transcript, recording.transcript].filter { !$0.isEmpty }.joined(separator: separator)
        item.duration += recording.duration
        item.updatedAt = .now
        try update(item)
    }

    func add(_ item: SavedNote) throws {
        guard !notes.contains(where: { $0.id == item.id }) else { return }
        try save(notes + [item])
    }

    func update(_ item: SavedNote) throws {
        guard let index = notes.firstIndex(where: { $0.id == item.id }) else { return }
        var next = notes
        next[index] = item
        try save(next)
    }

    func delete(_ id: SavedNote.ID) throws {
        try save(notes.filter { $0.id != id })
    }

    private func save(_ next: [SavedNote]) throws {
        if loadError != nil {
            throw LibraryError.unreadable
        }
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(next)
        try data.write(to: file, options: .atomic)
        notes = next
    }
}

enum LibraryError: LocalizedError {
    case unreadable, missingNote

    var errorDescription: String? {
        switch self {
        case .unreadable: "The existing note library couldn’t be read. Its file was left in Application Support/VoiceNotes."
        case .missingNote: "This note is no longer in the library."
        }
    }
}
