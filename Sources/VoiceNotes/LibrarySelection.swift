import Foundation
import Observation

@MainActor
@Observable
final class LibrarySelection {
    private(set) var id: SavedNote.ID?
    var query = ""
    private(set) var arrival = UUID()
    private(set) var wantsEditing = false
    private(set) var saveError: String?
    private(set) var dirty = false

    var title = "" { didSet { if title != oldValue { scheduleSave() } } }
    var body = "" { didSet { if body != oldValue { scheduleSave() } } }

    @ObservationIgnored private let library: NoteLibrary
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var loading = false

    init(library: NoteLibrary) {
        self.library = library
        load(library.records(matching: "").first)
    }

    func select(_ note: SavedNote) {
        guard id != note.id, flush(), let latest = library.record(note.id) else { return }
        load(latest)
    }

    func newNote() {
        guard flush() else { return }
        let blank = SavedNote.blank()
        do {
            try library.add(blank)
            query = ""
            load(blank, editing: true)
        } catch {
            saveError = error.localizedDescription
        }
    }

    func showCompletedNote(_ noteID: SavedNote.ID) {
        guard let note = library.record(noteID) else { return }
        query = ""
        load(note)
    }

    func deleteSelected() throws {
        guard let id, flush() else { return }
        try library.delete(id)
        load(library.records(matching: query).first)
    }

    func clearError() { saveError = nil }

    @discardableResult
    func flush() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard dirty, let id else { return true }
        do {
            try library.saveEdits(to: id, title: title, body: body)
            dirty = false
            saveError = nil
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    private func load(_ note: SavedNote?, editing: Bool = false) {
        saveTask?.cancel()
        loading = true
        id = note?.id
        title = note?.note.title ?? ""
        body = note?.body ?? ""
        loading = false
        dirty = false
        saveError = nil
        wantsEditing = editing
        arrival = UUID()
    }

    private func scheduleSave() {
        guard !loading, id != nil else { return }
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(360))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }
}
