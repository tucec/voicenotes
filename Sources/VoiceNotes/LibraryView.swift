import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct NoteWindow: View {
    let library: NoteLibrary
    let session: VoiceSession
    @Bindable var selection: LibrarySelection
    let shortcut: ShortcutPreferences
    let close: () -> Void
    let openSettings: () -> Void
    var isTransition = false

    @State private var editing = false
    @State private var showTranscript = false
    @State private var copied = false
    @State private var errorText: String?
    @State private var showDelete = false
    @State private var textSelection: TextSelection?
    @FocusState private var titleFocused: Bool
    @FocusState private var bodyFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                Divider()
                if let note = library.record(selection.id) {
                    detail(note)
                } else {
                    emptyState
                }
            }
        }
        .foregroundStyle(.white)
        .background {
            panelBackground.overlay {
                RadialGradient(colors: [.white.opacity(0.03), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 540)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: selection.arrival, initial: true) {
            editing = selection.wantsEditing && !isTransition
            titleFocused = editing
            showTranscript = false
            copied = false
            textSelection = nil
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.8))
            if !Task.isCancelled { copied = false }
        }
        .confirmationDialog("Delete this note?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete Note", role: .destructive) { change { try selection.deleteSelected() } }
        } message: {
            Text("This removes the note and any attached transcript.")
        }
        .alert("VoiceNotes", isPresented: Binding(
            get: { !isTransition && (errorText != nil || selection.saveError != nil) },
            set: { if !$0 { errorText = nil; selection.clearError() } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorText ?? selection.saveError ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: "waveform").font(.system(size: 16, weight: .semibold))
            Text("VoiceNotes").font(.system(size: 14, weight: .semibold))
            Spacer()
            Button {
                if selection.flush() { session.toggleRecording() }
            } label: {
                Label(session.phase == .recording ? "Stop" : "Record",
                      systemImage: session.phase == .recording ? "stop.fill" : "mic")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 29)
                    .background(.white.opacity(0.09), in: Capsule())
            }
            .buttonStyle(BubbleButton())
            .disabled((!session.canStart && session.phase != .recording) || shortcut.isChoosing)
            Button(action: selection.newNote) {
                Label("New Note", systemImage: "square.and.pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 13).frame(height: 29)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(BubbleButton())
            .disabled(library.loadError != nil)
            .keyboardShortcut("n", modifiers: .command)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(.white.opacity(0.085), in: Circle())
            }
            .buttonStyle(BubbleButton()).accessibilityLabel("Close")
        }
        .padding(.horizontal, 22).frame(height: 60)
        .background(LinearGradient(colors: [.white.opacity(0.042), .white.opacity(0.005)],
                                   startPoint: .top, endPoint: .bottom))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Notes").font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if !library.notes.isEmpty {
                    Text(library.notes.count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(secondaryText)
                }
            }
            .padding(.horizontal, 10)
            TextField("Search notes", text: $selection.query)
                .textFieldStyle(.roundedBorder).padding(.horizontal, 10)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        let records = library.records(matching: selection.query)
                        ForEach(records) { item in
                            noteRow(item)
                        }
                        if records.isEmpty && !selection.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("No matching notes")
                                .font(.caption).foregroundStyle(secondaryText).padding(10)
                        }
                    }
                    .padding(.horizontal, 3)
                }
                .onChange(of: selection.arrival, initial: true) {
                    if let id = selection.id { proxy.scrollTo(id) }
                }
            }
            Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
                .buttonStyle(.plain).foregroundStyle(secondaryText).padding(.horizontal, 10)
                .keyboardShortcut(",", modifiers: .command)
        }
        .padding(13)
        .frame(width: 210)
        .background(.white.opacity(0.028))
    }

    private func noteRow(_ item: SavedNote) -> some View {
        let selected = item.id == selection.id
        return Button {
            selection.select(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    if item.pinned { Image(systemName: "pin.fill").font(.caption2) }
                    Text(item.title).lineLimit(2).font(.system(size: 12, weight: .semibold))
                }
                Text(item.createdAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 10)).foregroundStyle(secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(.white.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.10), lineWidth: 0.75)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(item.id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func detail(_ note: SavedNote) -> some View {
        VStack(spacing: 0) {
            if editing {
                editor.id(note.id)
            } else {
                reader(note).id(selection.arrival)
            }
            Divider()
            HStack(spacing: 10) {
                if editing {
                    Text(selection.dirty ? "Saving…" : "Saved locally")
                        .font(.caption).foregroundStyle(secondaryText)
                } else if note.duration > 0 {
                    Text(Duration.seconds(note.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.caption.monospacedDigit()).foregroundStyle(secondaryText)
                }
                Spacer(minLength: 0)
                Button {
                    if selection.flush() { session.toggleRecording(into: note.id) }
                } label: { Label("Add recording", systemImage: "mic.badge.plus") }
                .disabled(!session.canStart || shortcut.isChoosing)
                Menu {
                    if !note.transcript.isEmpty {
                        Button("Copy Transcript") { copy(note.transcript) }
                    }
                    Button("Export Markdown…") {
                        if selection.flush(), let current = library.record(note.id) { export(current) }
                    }
                    Divider()
                    Button(note.pinned ? "Unpin Note" : "Pin Note") {
                        guard selection.flush(), var item = library.record(note.id) else { return }
                        item.pinned.toggle()
                        change { try library.update(item) }
                    }
                    Button("Delete…", role: .destructive) { showDelete = true }
                } label: { Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .fixedSize()
                Button {
                    if selection.flush(), let current = library.record(note.id) {
                        copy(current.markdown)
                    }
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "document.on.document")
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
            .controlSize(.small)
            .padding(.horizontal, 18).frame(height: 50)
            .background(.white.opacity(0.014))
        }
        .frame(maxWidth: .infinity)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                TextField("Untitled", text: $selection.title)
                    .font(.system(size: 29, weight: .semibold)).tracking(-0.7)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { bodyFocused = true }
                    .accessibilityLabel("Note title")
                Button("Done") {
                    if selection.flush() { editing = false }
                }
            }
            Divider()
            HStack(spacing: 8) {
                formatButton("bold", "Bold") { wrap("**", "**") }
                formatButton("italic", "Italic") { wrap("*", "*") }
                formatButton("number", "Heading") { prefixLine("## ") }
                formatButton("list.bullet", "Bulleted list") { prefixLine("- ") }
                formatButton("chevron.left.forwardslash.chevron.right", "Inline code") { wrap("\u{60}", "\u{60}") }
                Spacer()
                Text("Markdown").font(.caption).foregroundStyle(secondaryText)
            }
            ZStack(alignment: .topLeading) {
                if selection.body.isEmpty {
                    Text("Start writing…").foregroundStyle(secondaryText.opacity(0.8))
                        .padding(.leading, 5).padding(.top, 7)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextEditor(text: $selection.body, selection: $textSelection)
                    .font(.system(size: 14))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .focused($bodyFocused)
                    .accessibilityLabel("Note body")
            }
        }
        .padding(.horizontal, 24).padding(.top, 23).padding(.bottom, 10)
    }

    private func reader(_ note: SavedNote) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text((note.updatedAt ?? note.createdAt).formatted(date: .abbreviated, time: .shortened))
                        .font(.caption.monospacedDigit()).foregroundStyle(secondaryText)
                    Spacer()
                    Button("Edit") { editing = true }
                        .keyboardShortcut("e", modifiers: .command)
                }
                Text(note.title)
                    .font(.system(size: 31, weight: .semibold)).tracking(-0.9)
                    .textSelection(.enabled).accessibilityAddTraits(.isHeader)
                if note.body.isEmpty {
                    Text("This note is empty.").foregroundStyle(secondaryText)
                } else {
                    MarkdownBody(markdown: note.body)
                }
                if !note.transcript.isEmpty {
                    Divider().padding(.top, 4)
                    DisclosureGroup("Transcript", isExpanded: $showTranscript) {
                        Text(note.transcript).lineSpacing(4).foregroundStyle(secondaryText)
                            .textSelection(.enabled).padding(.top, 9)
                    }
                }
            }
            .font(.system(size: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(26)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "note.text").font(.system(size: 26, weight: .light))
                .frame(width: 62, height: 62)
                .background(.white.opacity(0.065), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.10)))
                .accessibilityHidden(true)
            Text(library.loadError == nil ? "No notes yet" : "Couldn’t load your notes")
                .font(.system(size: 23, weight: .semibold)).tracking(-0.55)
            if let problem = library.loadError {
                Text(problem)
            } else {
                Text("Write a note or start a recording.")
            }
        }
        .foregroundStyle(secondaryText)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func formatButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: 27, height: 25)
                .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(BubbleButton()).accessibilityLabel(label).help(label)
    }

    private var activeRange: Range<String.Index> {
        if let textSelection, case .selection(let range) = textSelection.indices,
           range.lowerBound >= selection.body.startIndex, range.upperBound <= selection.body.endIndex {
            return range
        }
        return selection.body.endIndex..<selection.body.endIndex
    }

    private func wrap(_ prefix: String, _ suffix: String) {
        var text = selection.body
        let range = activeRange
        let start = text.distance(from: text.startIndex, to: range.lowerBound) + prefix.count
        let selected = String(text[range])
        text.replaceSubrange(range, with: prefix + selected + suffix)
        let lower = text.index(text.startIndex, offsetBy: start)
        let upper = text.index(lower, offsetBy: selected.count)
        selection.body = text
        textSelection = TextSelection(range: lower..<upper)
        bodyFocused = true
    }

    private func prefixLine(_ prefix: String) {
        var text = selection.body
        let range = activeRange
        let lineStart = text[..<range.lowerBound].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        let end = text.distance(from: text.startIndex, to: range.upperBound) + prefix.count
        text.insert(contentsOf: prefix, at: lineStart)
        selection.body = text
        textSelection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: end))
        bodyFocused = true
    }

    private func change(_ operation: () throws -> Void) {
        do { try operation() }
        catch { errorText = error.localizedDescription }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(text, forType: .string)
    }

    private func export(_ note: SavedNote) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = note.title.replacingOccurrences(of: "/", with: "-") + ".md"
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                change { try note.markdown.write(to: url, atomically: true, encoding: .utf8) }
            }
        }
    }
}

private struct MarkdownBody: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.split(separator: "\n", omittingEmptySubsequences: false).enumerated()),
                    id: \.offset) { _, line in
                let hashes = line.prefix(while: { $0 == "#" })
                if (1...6).contains(hashes.count), line.dropFirst(hashes.count).first == " " {
                    Text(inline(line.dropFirst(hashes.count + 1)))
                        .font(.system(size: hashes.count < 3 ? 17 : 14, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(secondaryText).accessibilityHidden(true)
                        Text(inline(line.dropFirst(2))).lineSpacing(3)
                    }
                } else if line.isEmpty {
                    Color.clear.frame(height: 3).accessibilityHidden(true)
                } else {
                    Text(inline(line)).lineSpacing(3)
                }
            }
        }
        .textSelection(.enabled)
    }

    private func inline(_ text: Substring) -> AttributedString {
        (try? AttributedString(markdown: String(text), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(String(text))
    }
}
