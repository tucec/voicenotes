import AppKit
import Observation
import SwiftUI

let panelBackground = Color(white: 0.085)
let secondaryText = Color(white: 0.68)

struct PanelHeader: View {
    let label: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
            Text(label).font(.system(size: 13, weight: .semibold))
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .background(.white.opacity(0.10), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 15)
    }
}

@MainActor
@Observable
final class ShortcutPreferences {
    var value = RecordingShortcut.initial
    var isChoosing = false
    var message = ""
}

struct SettingsView: View {
    @Bindable var session: VoiceSession
    let shortcut: ShortcutPreferences
    let beginShortcut: () -> Void
    let resetPosition: () -> Void
    let close: () -> Void
    let quit: () -> Void

    @State private var newKey = ""
    @State private var keyStatus = ""
    @State private var keyPresent = false
    @State private var didReset = false

    var body: some View {
        VStack(spacing: 0) {
            PanelHeader(label: "Settings", close: close)
            Divider().overlay(.white.opacity(0.06))
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 11) {
                        section("Recording")
                        HStack {
                            Text("Global shortcut")
                            Spacer()
                            Button(shortcut.isChoosing ? "Press a shortcut…" : shortcut.value.label, action: beginShortcut)
                                .disabled(session.phase == .recording)
                        }
                        if !shortcut.message.isEmpty {
                            Text(shortcut.message).font(.caption).foregroundStyle(secondaryText)
                        }
                        Picker("Shortcut mode", selection: $session.mode) {
                            ForEach(CaptureMode.allCases) { mode in Text(mode.label).tag(mode) }
                        }
                        .pickerStyle(.segmented)
                        .disabled(session.phase == .recording)
                        HStack {
                            Button("Reset bubble above Dock") {
                                resetPosition()
                                didReset = true
                            }
                            if didReset {
                                Label("Reset", systemImage: "checkmark").font(.caption)
                                    .foregroundStyle(secondaryText)
                                    .task {
                                        try? await Task.sleep(for: .seconds(1.6))
                                        didReset = false
                                    }
                            }
                        }
                        TextField("Speech language (locale)", text: $session.speechLanguage)
                            .help("Examples: en-US, en-GB, es-ES, fr-FR")
                        Text("Use a locale like en-US, en-GB, or fr-FR. macOS may download speech assets the first time.")
                            .font(.caption).foregroundStyle(secondaryText)
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        section("Summary engine")
                        Picker("Summary engine", selection: $session.engine) {
                            ForEach(SummaryEngine.allCases) { engine in Text(engine.label).tag(engine) }
                        }
                        .pickerStyle(.segmented)
                        if session.engine == .deepSeek {
                            Text("Your Mac transcribes the audio and sends the transcript to DeepSeek to write the notes.")
                                .font(.caption).foregroundStyle(secondaryText)
                            SecureField("DeepSeek API key", text: $newKey)
                                .textContentType(.password)
                            HStack {
                                Button("Save to Keychain", action: saveKey)
                                    .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                if keyPresent {
                                    Button("Remove Key", action: removeKey)
                                }
                            }
                            Text(keyStatus.isEmpty ? (keyPresent ? "A key is saved in Keychain." : "No key saved.") : keyStatus)
                                .font(.caption).foregroundStyle(secondaryText)
                        } else {
                            Text("Apple Intelligence summarizes the transcript on this Mac when its model is available.")
                                .font(.caption).foregroundStyle(secondaryText)
                        }
                    }
                    Divider()
                    Button("Quit VoiceNotes", action: quit)
                }
                .padding(24)
            }
        }
        .foregroundStyle(.white)
        .background(panelBackground)
        .preferredColorScheme(.dark)
        .onChange(of: session.engine, initial: true) { _, engine in
            if engine == .deepSeek {
                do { keyPresent = try Keychain.get() != nil }
                catch { keyStatus = error.localizedDescription }
            } else {
                newKey = ""
                keyStatus = ""
            }
        }
        .onDisappear { newKey = "" }
    }

    private func section(_ title: String) -> some View {
        Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }

    private func saveKey() {
        let key = newKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        do {
            try Keychain.save(key)
            keyPresent = true
            newKey = ""
            keyStatus = "Saved in macOS Keychain."
        } catch {
            keyStatus = error.localizedDescription
        }
    }

    private func removeKey() {
        do {
            try Keychain.remove()
            keyPresent = false
            keyStatus = "Key removed."
        } catch {
            keyStatus = error.localizedDescription
        }
    }
}
