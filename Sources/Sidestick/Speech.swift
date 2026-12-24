import AVFoundation
import Speech

/// Turns sound into text with the speech model built into macOS. Runs entirely on this Mac.
@available(macOS 26, *)
final class Transcription: @unchecked Sendable {
    private let analyzer: SpeechAnalyzer, feed: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat
    private let lock = NSLock()
    private var converter: AVAudioConverter?, reader: Task<String, Error>!

    enum Problem: Error { case language }

    init(downloading: @escaping @Sendable (Progress) -> Void = { _ in }, heard: @escaping @Sendable (String) -> Void) async throws {
        var found = await DictationTranscriber.supportedLocale(equivalentTo: .current)
        if found == nil { found = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
        guard let locale = found else { throw Problem.language }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            downloading(request.progress)
            try await request.downloadAndInstall()
        }
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Problem.language }
        format = f
        analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        feed = continuation
        reader = Task {
            var settled = ""
            for try await r in transcriber.results {
                let text = String(r.text.characters)
                if r.isFinal { settled += text; heard(settled) } else { heard(settled + text) }
            }
            return settled
        }
        try await analyzer.start(inputSequence: stream)
    }

    func add(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        if converter == nil || converter!.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        let room = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            given = true
            return buffer
        }
        if out.frameLength > 0 { feed.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() async throws -> String {
        feed.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await reader.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() async {
        feed.finish()
        await analyzer.cancelAndFinishNow()
        reader.cancel()
    }
}

/// Listens to the microphone, only between `start` and `finish` or `cancel`.
@available(macOS 26, *)
@MainActor final class Listener {
    enum Outcome { case text(String), nothing, failed(String) }
    /// Live words, loudness from 0 to 1, and whether the speech model is still being fetched.
    var onChange: (_ words: String, _ level: Double, _ fetching: Bool) -> Void = { _, _, _ in }

    private let engine = AVAudioEngine()
    private var session: Transcription?, opening: Task<Void, Error>?
    private var words = "", level = 0.0, fetching = false
    private let waiting = Waiting()

    /// Sound that arrives before the model is ready is kept, so the first word is never cut off.
    private final class Waiting: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [AVAudioPCMBuffer] = [], target: Transcription?
        func add(_ b: AVAudioPCMBuffer) { lock.withLock { if let target { target.add(b) } else { held.append(b) } } }
        func open(_ t: Transcription) { lock.withLock { held.forEach(t.add); held = []; target = t } }
    }

    nonisolated static var microphone: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    /// Nil when the microphone is running; otherwise what went wrong.
    func start() -> String? {
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return "No microphone found" }
        let waiting = waiting
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            waiting.add(buffer)
            let l = Self.loudness(buffer)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.level = l; self?.report() } }
        }
        do { try engine.start() } catch { input.removeTap(onBus: 0); return "The microphone would not start" }
        opening = Task { [weak self] in
            let t = try await Transcription(downloading: { _ in Task { @MainActor in self?.fetching = true; self?.report() } },
                                            heard: { w in Task { @MainActor in self?.words = w; self?.report() } })
            self?.fetching = false
            self?.session = t
            waiting.open(t)
        }
        return nil
    }

    func finish() async -> Outcome {
        stopMicrophone()
        do {
            try await opening?.value
            guard let text = try await session?.finish(), !text.isEmpty else { return .nothing }
            return .text(text)
        } catch { return .failed(error is Transcription.Problem ? "Speech is not available in your language" : "The speech model is not ready") }
    }

    func cancel() {
        stopMicrophone()
        Task { try? await opening?.value; await session?.cancel() }
    }

    private func report() { onChange(words, level, fetching) }
    private func stopMicrophone() { engine.inputNode.removeTap(onBus: 0); engine.stop() }

    nonisolated private static func loudness(_ b: AVAudioPCMBuffer) -> Double {
        guard let s = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += s[i] * s[i] }
        let decibels = 10 * log10(Double(sum) / Double(b.frameLength) + 1e-9)
        return min(max((decibels + 52) / 36, 0), 1)
    }
}
