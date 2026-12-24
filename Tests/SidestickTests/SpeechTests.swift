import AVFoundation
import Testing
@testable import Sidestick

@Suite struct SpeechTests {
    /// Speaks a sentence into a file with a Mac voice and reads it back, in pieces as a microphone would deliver it.
    @Test func hearsASentence() async throws {
        guard #available(macOS 26, *), Locale.current.language.languageCode == .english else { return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidestick-voice.aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", file.path, "Hello there. Can you move the meeting to Thursday?"]
        try say.run(); say.waitUntilExit()
        let audio = try AVAudioFile(forReading: file), t = try await Transcription(heard: { _ in })
        while audio.framePosition < audio.length, let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 2048) {
            try audio.read(into: b)
            t.add(b)
        }
        let start = ContinuousClock.now, text = try await t.finish()
        print("HEARD: \(text) | \(ContinuousClock.now - start)")
        #expect(text.lowercased().contains("move the meeting to thursday"))
    }
}
