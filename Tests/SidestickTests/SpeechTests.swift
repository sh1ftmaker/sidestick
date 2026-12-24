import AVFoundation
import Testing
@testable import Sidestick

/// Stands in for the microphone. `delay` is how long it takes to switch on.
private final class FakeMicrophone: SoundSource, @unchecked Sendable {
    let sound: [AVAudioPCMBuffer], delay: Duration, stopHangs: Bool, problem: String?
    private let lock = NSLock()
    private var stopped = false, task: Task<Void, Never>?
    init(_ sound: [AVAudioPCMBuffer] = [], delay: Duration = .zero, stopHangs: Bool = false, problem: String? = nil) {
        self.sound = sound; self.delay = delay; self.stopHangs = stopHangs; self.problem = problem
    }
    func start(_ add: @escaping @Sendable (AVAudioPCMBuffer) -> Void, failed: @escaping @Sendable (String) -> Void) {
        task = Task { [self] in
            try? await Task.sleep(for: delay)
            if let problem { return failed(problem) }
            for b in sound where !lock.withLock({ stopped }) { add(b) }
        }
    }
    func stop() async {
        if stopHangs { try? await Task.sleep(for: .seconds(60)) }
        lock.withLock { stopped = true }
        await task?.value
    }
}

private func silence(_ seconds: Double, rate: Double = 48000, channels: AVAudioChannelCount = 1) -> [AVAudioPCMBuffer] {
    (0..<Int(seconds * rate / 2048) + 1).map { _ in
        let b = AVAudioPCMBuffer(pcmFormat: AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!, frameCapacity: 2048)!
        b.frameLength = 2048
        return b
    }
}

/// A sentence spoken by a Mac voice, in pieces as a microphone would deliver it.
private func voice(_ words: String) throws -> [AVAudioPCMBuffer] {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("sidestick-\(UUID().uuidString).aiff")
    defer { try? FileManager.default.removeItem(at: file) }
    let say = Process()
    say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
    say.arguments = ["-o", file.path, words]
    try say.run(); say.waitUntilExit()
    let audio = try AVAudioFile(forReading: file)
    var all: [AVAudioPCMBuffer] = []
    while audio.framePosition < audio.length, let b = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 2048) { try audio.read(into: b); all.append(b) }
    return all
}

private let speaksEnglish = Locale.current.language.languageCode == .english

@MainActor @Suite struct SpeechTests {
    /// Holds the button for a while, lets go, and waits for the end. Nil if it never ended.
    @available(macOS 26, *)
    private func hold(_ source: SoundSource, _ time: Duration, limit: Duration = .seconds(6), wait: Duration = .seconds(4)) async -> (Dictation.Outcome?, Duration, ready: Int) {
        let d = Dictation(from: source, limit: limit)
        var ends: [Dictation.Outcome] = [], ready = 0
        d.onEnd = { ends.append($0) }; d.onReady = { ready += 1 }
        d.start()
        #expect(d.state != nil)                 // the panel shows at once, however slow the microphone is
        try? await Task.sleep(for: time)
        let from = ContinuousClock.now
        d.finish()
        while ends.isEmpty, ContinuousClock.now - from < wait { try? await Task.sleep(for: .milliseconds(10)) }
        let took = ContinuousClock.now - from
        #expect(ends.count <= 1 && (ends.isEmpty || d.state == nil))
        return (ends.first, took, ready)
    }

    @Test func hearsASentence() async throws {
        guard #available(macOS 26, *), speaksEnglish else { return }
        let (end, took, ready) = await hold(FakeMicrophone(try voice("Hello there. Can you move the meeting to Thursday?")), .milliseconds(300))
        guard case .text(let text)? = end else { Issue.record("ended with \(String(describing: end))"); return }
        print("HEARD: \(text) | \(took)")
        #expect(text.lowercased().contains("move the meeting to thursday") && ready == 1)
    }
    /// The bump that says "talk now" must come however the microphone and the speech model race each other.
    @Test func theCueToTalkAlwaysComesOnce() async {
        guard #available(macOS 26, *) else { return }
        for delay in [0, 20, 60, 250, 700] {
            let (_, _, ready) = await hold(FakeMicrophone(silence(0.3), delay: .milliseconds(delay)), .milliseconds(delay + 900))
            #expect(ready == 1, "microphone after \(delay) ms")
        }
    }
    /// The first time, macOS takes a second to switch the microphone on, and people let go before any sound arrived.
    @Test func lettingGoBeforeAnySoundEnds() async {
        guard #available(macOS 26, *) else { return }
        for (delay, held) in [(0, 0), (0, 700), (300, 10)] {
            let (end, took, ready) = await hold(FakeMicrophone(delay: .milliseconds(delay)), .milliseconds(held))
            #expect(end == .tooSoon && took < .seconds(1.5) && ready == 0, "\(delay) \(held) \(took)")
        }
    }
    @Test func silenceEnds() async {
        guard #available(macOS 26, *) else { return }
        for s in [silence(0.01), silence(1), silence(1, rate: 44100, channels: 2)] {
            let (end, took, _) = await hold(FakeMicrophone(s), .milliseconds(50)); #expect(end == .nothing && took < .seconds(3), "\(took)")
        }
    }
    @Test func aStuckMicrophoneIsGivenUpOn() async {
        guard #available(macOS 26, *) else { return }
        let (end, took, _) = await hold(FakeMicrophone(stopHangs: true), .milliseconds(50), limit: .milliseconds(500))
        #expect(end == .failed("Speech did not answer") && took < .seconds(1.5))
    }
    @Test func aMissingMicrophoneSaysSo() async {
        guard #available(macOS 26, *) else { return }
        let d = Dictation(from: FakeMicrophone(problem: "No microphone found")); var end: Dictation.Outcome?
        d.onEnd = { end = $0 }; d.start(); try? await Task.sleep(for: .milliseconds(200))
        #expect(end == .failed("No microphone found") && d.state == nil)
    }
    @Test func cancelClosesAtAnyMoment() async {
        guard #available(macOS 26, *) else { return }
        for writing in [false, true] { for stuck in [false, true] {
            let d = Dictation(from: FakeMicrophone(silence(0.5), stopHangs: stuck), limit: .milliseconds(400)); var ends = 0, changes = 0
            d.onEnd = { _ in ends += 1 }; d.onChange = { changes += 1 }
            d.start(); try? await Task.sleep(for: .milliseconds(30))
            if writing { d.finish(); #expect(d.state?.step == .writing) }
            d.cancel(); #expect(d.state == nil && changes > 0)
            try? await Task.sleep(for: .milliseconds(600))
            #expect(ends == 0 && d.state == nil)          // nothing is typed later, and it does not come back
        } }
    }
}
