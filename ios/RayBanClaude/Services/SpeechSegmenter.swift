import AVFoundation

/// Cuts the running microphone recording into utterances (16 kHz, 16 bit, mono) for Whisper on the PC.
/// Called from the audio thread – hence a lock instead of the main actor.
final class SpeechSegmenter: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var isMuted = false
    private var handler: (@Sendable (Data) -> Void)?

    private static let outputRate = 16_000.0
    private static let frameLength = 480                  // 30 ms
    private static let preRollFrames = 10                 // 0.3 s before the first loud frame
    private static let startFrames = 3
    private static let endFrames = 24                     // 0.7 s of silence ends the utterance
    private static let minVoicedFrames = 9
    private static let maxFrames = 330                    // 10 s – long speeches arrive in pieces
    private static let minThreshold: Float = 0.004

    private var position = 0.0
    private var pending: [Float] = []
    private var preRoll: [[Float]] = []
    private var segment: [Float] = []
    private var segmentFrames = 0
    private var voicedFrames = 0
    private var loudRun = 0
    private var silentRun = 0
    private var inSpeech = false
    private var noiseFloor: Float = 0.002

    var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    func start(_ onSegment: @escaping @Sendable (Data) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        handler = onSegment
        guard !active else { return }
        active = true
        isMuted = false
        reset()
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        active = false
        handler = nil
        reset()
    }

    /// Claude is speaking: don't send the own voice back
    func setMuted(_ muted: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard isMuted != muted else { return }
        isMuted = muted
        reset()
    }

    private func reset() {
        position = 0
        pending.removeAll()
        preRoll.removeAll()
        loudRun = 0
        endSegment()
    }

    private func endSegment() {
        segment.removeAll()
        segmentFrames = 0
        voicedFrames = 0
        silentRun = 0
        inSpeech = false
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        var finished: [Data] = []
        if active, !isMuted, let samples = buffer.floatChannelData?[0] {
            resample(samples, count: Int(buffer.frameLength), rate: buffer.format.sampleRate)
            while pending.count >= Self.frameLength {
                let frame = Array(pending.prefix(Self.frameLength))
                pending.removeFirst(Self.frameLength)
                if let data = process(frame) { finished.append(data) }
            }
        }
        let callback = handler
        lock.unlock()
        finished.forEach { callback?($0) }
    }

    /// Averages the input samples that fall into one output sample (or repeats them for 8 kHz headsets)
    private func resample(_ input: UnsafePointer<Float>, count: Int, rate: Double) {
        guard rate > 0, count > 0 else { return }
        let step = rate / Self.outputRate
        while Int(position) < count {
            let first = Int(position)
            let last = min(max(Int(position + step), first + 1), count)
            var sum: Float = 0
            for index in first..<last { sum += input[index] }
            pending.append(sum / Float(last - first))
            position += step
        }
        position -= Double(count)
    }

    private func process(_ frame: [Float]) -> Data? {
        let energy: Float = frame.reduce(0) { $0 + $1 * $1 }
        let level = (energy / Float(frame.count)).squareRoot()
        let loud = level > max(Self.minThreshold, noiseFloor * 3)
        // The floor follows quiet passages quickly and rises slowly
        noiseFloor = level < noiseFloor ? level : min(noiseFloor * 1.003 + 0.000_001, 0.03)

        if !inSpeech {
            preRoll.append(frame)
            if preRoll.count > Self.preRollFrames { preRoll.removeFirst() }
            loudRun = loud ? loudRun + 1 : 0
            guard loudRun >= Self.startFrames else { return nil }
            inSpeech = true
            segment = preRoll.flatMap { $0 }
            segmentFrames = preRoll.count
            voicedFrames = loudRun
            preRoll.removeAll()
            loudRun = 0
            return nil
        }
        segment.append(contentsOf: frame)
        segmentFrames += 1
        voicedFrames += loud ? 1 : 0
        silentRun = loud ? 0 : silentRun + 1
        guard silentRun >= Self.endFrames || segmentFrames >= Self.maxFrames else { return nil }
        let result = voicedFrames >= Self.minVoicedFrames ? Self.pcm(segment) : nil
        endSegment()
        return result
    }

    private static func pcm(_ samples: [Float]) -> Data {
        let values = samples.map { Int16(max(-1, min(1, $0)) * Float(Int16.max)).littleEndian }
        return values.withUnsafeBytes { Data($0) }
    }
}
