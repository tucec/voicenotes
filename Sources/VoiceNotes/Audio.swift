import AVFoundation
import Foundation
import Speech

@MainActor
protocol RecordingAudio: AnyObject {
    var elapsed: TimeInterval { get }
    func start() throws
    func level() -> Double
    func stop() -> URL?
}

@MainActor
final class AudioCapture: RecordingAudio {
    private var recorder: AVAudioRecorder?
    private var started: Date?
    private var captureURL: URL?

    var elapsed: TimeInterval { started.map { Date().timeIntervalSince($0) } ?? 0 }

    func start() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceNotes-\(UUID().uuidString).m4a")
        do {
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw VoiceNotesError.microphoneUnavailable }
            self.recorder = recorder
            captureURL = url
            started = Date()
        } catch {
            Self.remove(url)
            throw error
        }
    }

    func level() -> Double {
        guard let recorder else { return 0 }
        recorder.updateMeters()
        let reading = min(0, Double(recorder.averagePower(forChannel: 0)))
        return min(1, max(0, (reading + 54) / 43))
    }

    func stop() -> URL? {
        recorder?.stop()
        recorder = nil
        started = nil
        let url = captureURL
        captureURL = nil
        return url
    }

    static func remove(_ url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

typealias TranscriptUpdate = @MainActor @Sendable (String) -> Void

enum Transcription {
    static func transcribe(file url: URL, language: String, update: @escaping TranscriptUpdate) async throws -> String {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language))
        else { throw VoiceNotesError.unsupportedLanguage }

        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await installation.downloadAndInstall()
        }
        let audio = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        async let result = collect(transcriber, update: update)
        do {
            if let lastSample = try await analyzer.analyzeSequence(from: audio) {
                try await analyzer.finalizeAndFinish(through: lastSample)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            let transcript = try await result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !transcript.isEmpty else { throw VoiceNotesError.noSpeech }
            return transcript
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    private static func collect(_ transcriber: SpeechTranscriber, update: TranscriptUpdate) async throws -> String {
        var text = ""
        for try await result in transcriber.results where result.isFinal {
            let passage = String(result.text.characters)
            if !text.isEmpty, text.last?.isWhitespace == false, passage.first?.isWhitespace == false,
               transcriberSpaceNeeded(before: passage.first, after: text.last) {
                text += " "
            }
            text += passage
            await update(text)
        }
        return text
    }

    private static func transcriberSpaceNeeded(before next: Character?, after previous: Character?) -> Bool {
        guard let next, let previous else { return false }
        return next.isASCII && previous.isASCII && next.isLetter && (previous.isLetter || previous.isPunctuation)
    }
}
