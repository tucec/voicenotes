import Foundation
import Testing
@testable import VoiceNotes

@Test func deepSeekSendsTranscriptAndSchemaWithARequestHeaderForTheKey() throws {
    let request = try DeepSeek.request(transcript: "Bring the tripod Friday.", key: "unit-test-value")
    let raw = try #require(request.httpBody)
    let body = try #require(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    let text = try #require(body["text"] as? [String: Any])
    let format = try #require(text["format"] as? [String: Any])
    #expect(request.url?.absoluteString == "https://api.deepseek.com/responses")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer unit-test-value")
    #expect(body["input"] as? String == "Bring the tripod Friday.")
    #expect(body["model"] as? String == "deepseek-flash")
    #expect(format["type"] as? String == "json_schema")
    #expect(!String(decoding: raw, as: UTF8.self).contains("unit-test-value"))
}

@Test func deepSeekDecodesNotesWithoutTheReasoningItem() throws {
    let response = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"{\"title\":\"Friday\",\"summary\":\"Bring the tripod.\",\"points\":[],\"actions\":[\"Pack the tripod.\"]}"}]}]}"#
    let note = try DeepSeek.notes(from: Data(response.utf8), status: 200)
    #expect(note.title == "Friday")
    #expect(note.markdown == "# Friday\n\nBring the tripod.\n\n## Next steps\n- Pack the tripod.")
}

@Test func incompleteResponseDoesNotBecomeAnEmptyNote() {
    let response = Data(#"{"status":"incomplete","output":[]}"#.utf8)
    #expect(throws: VoiceNotesError.self) {
        _ = try DeepSeek.notes(from: response, status: 200)
    }
}

@Test func markdownLeavesOutUnstatedActions() {
    let note = VoiceNote(title: "Idea", summary: "Record short ideas.", points: [], actions: [])
    #expect(note.markdown == "# Idea\n\nRecord short ideas.")
}
