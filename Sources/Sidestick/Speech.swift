import AVFoundation
import Speech

/// Turns sound into text with the speech model built into macOS. Runs entirely on this Mac.
@available(macOS 26, *)
final class Transcription: @unchecked Sendable {
    private let analyzer: SpeechAnalyzer, feed: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat
    private let lock = NSLock()
    private var converter: AVAudioConverter?, reader: Task<String, Error>!, hasSound = false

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
        if out.frameLength > 0 { hasSound = true; feed.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() async throws -> String {
        // The analyzer never finishes if it was given no sound at all.
        guard lock.withLock({ hasSound }) else { await cancel(); return "" }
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

/// Somewhere sound comes from: the microphone, or a stand-in when testing.
protocol SoundSource: AnyObject, Sendable {
    /// Returns at once. Calls `failed` if there will be no sound.
    func start(_ sound: @escaping @Sendable (AVAudioPCMBuffer) -> Void, failed: @escaping @Sendable (String) -> Void)
    func stop() async
}

/// macOS can take a second to switch the microphone on, so that never happens on the main thread.
final class Microphone: SoundSource, @unchecked Sendable {
    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }

    private let queue = DispatchQueue(label: "app.sidestick.mac.microphone", qos: .userInitiated)
    private let lock = NSLock()
    private var stopped = false
    private var engine: AVAudioEngine?          // only touched on the queue

    func start(_ sound: @escaping @Sendable (AVAudioPCMBuffer) -> Void, failed: @escaping @Sendable (String) -> Void) {
        queue.async { [self] in
            guard !lock.withLock({ stopped }) else { return }           // let go before it got this far
            let e = AVAudioEngine(), input = e.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return failed("No microphone found") }
            input.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in sound(buffer) }
            do { try e.start(); engine = e } catch { input.removeTap(onBus: 0); failed("The microphone would not start") }
        }
    }

    func stop() async {
        lock.withLock { stopped = true }
        await withCheckedContinuation { c in
            queue.async { [self] in
                engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
                c.resume()
            }
        }
    }
}

/// One go at speaking, from holding the button to the finished words. It always ends: with words, with a reason, or because it was cancelled.
@available(macOS 26, *)
@MainActor final class Dictation {
    enum Outcome: Equatable { case text(String), tooSoon, nothing, failed(String) }

    /// What to show. Nil once it is over.
    private(set) var state: SpeakState? = SpeakState() { didSet { if state != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    /// Sound is arriving, so it is time to talk. Called once.
    var onReady: () -> Void = {}
    /// Called once, unless cancelled.
    var onEnd: (Outcome) -> Void = { _ in }

    private let source: SoundSource, limit: Duration, waiting = Waiting()
    private var opening: Task<Transcription, Error>?
    private var words = "", level = 0.0, fetching = false, opened = false, hasSound = false, isReady = false

    /// Sound that arrives before the model is ready is kept, so the first word is never cut off.
    private final class Waiting: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [AVAudioPCMBuffer] = [], target: Transcription?
        func add(_ b: AVAudioPCMBuffer) { lock.withLock { if let target { target.add(b) } else { held.append(b) } } }
        func open(_ t: Transcription) { lock.withLock { held.forEach(t.add); held = []; target = t } }
    }

    /// `limit` is how long the words may take once the button is let go. Normally it is a quarter of a second.
    init(from source: SoundSource, limit: Duration = .seconds(6)) { self.source = source; self.limit = limit }

    func start() {
        let waiting = waiting
        source.start({ buffer in
            waiting.add(buffer)
            let l = Self.loudness(buffer)
            Task { @MainActor [weak self] in self?.heard(l) }
        }, failed: { why in Task { @MainActor [weak self] in self?.end(.failed(why)) } })
        opening = Task { [weak self] in
            // macOS goes through this step even if it has the model already, so only a real wait is worth mentioning.
            let t = try await Transcription(downloading: { _ in Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.opened else { return }
                self.fetching = true; self.report()
            } },
                                            heard: { w in Task { @MainActor in self?.words = w; self?.report() } })
            waiting.open(t)
            self?.opened = true; self?.fetching = false; self?.report()
            return t
        }
    }

    /// The button was let go: write down what was said.
    func finish() {
        guard let step = state?.step, step != .writing else { return }
        state = SpeakState(step: .writing, words: words)
        Task {
            await source.stop()
            // Tasks for the last sound are still on their way here.
            await Task.yield()
            guard hasSound else { discard(); return end(.tooSoon) }
            do {
                guard let text = try await opening?.value.finish(), !text.isEmpty else { return end(.nothing) }
                end(.text(text))
            } catch { end(.failed(error is Transcription.Problem ? "Speech is not available in your language" : "The speech model is not ready")) }
        }
        Task {
            try? await Task.sleep(for: limit)
            guard state != nil else { return }
            // Better the words so far than none.
            end(!words.isEmpty ? .text(words) : .failed(fetching ? "Still getting the speech model" : "Speech did not answer"))
            discard()
        }
    }

    /// Throws the words away. Works at any moment, also while they are being written down.
    func cancel() {
        guard state != nil else { return }
        state = nil
        Task { await source.stop(); discard() }
    }

    private func end(_ outcome: Outcome) {
        guard state != nil else { return }
        state = nil
        Task { await source.stop() }
        onEnd(outcome)
    }
    private func discard() { let opening = opening; Task { try? await opening?.value.cancel() } }

    private func heard(_ l: Double) {
        level = l; hasSound = true
        report()
    }
    private func report() {
        guard let step = state?.step, step != .writing else { return }
        state = SpeakState(step: fetching ? .fetching : hasSound ? .listening : .starting, words: words, level: (level * 12).rounded() / 12)
        if hasSound, !fetching, !isReady { isReady = true; onReady() }
    }

    nonisolated private static func loudness(_ b: AVAudioPCMBuffer) -> Double {
        guard let s = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += s[i] * s[i] }
        let decibels = 10 * log10(Double(sum) / Double(b.frameLength) + 1e-9)
        return min(max((decibels + 52) / 36, 0), 1)
    }
}
