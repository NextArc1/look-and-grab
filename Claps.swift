import AVFoundation
import CoreAudio

/// Finds claps in sound: suddenly much louder than before, sharp, and over at once. Speech and music last longer.
struct ClapSound {
    struct Heard { let time: Double; let loudness: Double }
    static let rate = 16000.0
    private static let hop = 80                 // 5 ms
    /// In decibels. Above what it was like just before, at the least, and after a tenth of a second.
    static let rise = 18.0, least = -36.0, fall = 11.0

    private var last: Float = 0
    private var sum = 0.0, count = 0
    /// Loudness every 5 ms, the latest 400 ms of it.
    private var levels: [Double] = []
    private var latestClap = -Double.infinity

    /// `end`: when the last of the samples was heard.
    mutating func process(_ samples: [Float], endingAt end: Double) -> [Heard] {
        var heard: [Heard] = []
        for (index, sample) in samples.enumerated() {
            // Differences leave out hum and the low part of voices.
            let edge = Double(sample - last)
            last = sample
            sum += edge * edge
            count += 1
            guard count == Self.hop else { continue }
            levels.append(10 * log10(sum / Double(count) + 1e-10))
            sum = 0
            count = 0
            if levels.count > 80 { levels.removeFirst() }
            // Judged 100 ms later, once it is known how it went on.
            let at = levels.count - 21
            guard at >= 24 else { continue }
            let time = end - Double(samples.count - 1 - index) / Self.rate - 0.1
            let peak = levels[at]
            guard peak >= Self.least, peak == levels[(at - 4)...(at + 6)].max()!, time - latestClap >= 0.12 else { continue }
            let before = levels[(at - 24)..<(at - 4)].sorted()[10]
            let after = levels[(at + 14)...(at + 20)].reduce(0, +) / 7
            guard peak - before >= Self.rise, peak - after >= Self.fall,
                  // It starts within 40 ms: the hands do not always meet all at once.
                  peak - levels[at - 8] >= Self.rise * 0.6 else { continue }
            latestClap = time
            heard.append(Heard(time: time, loudness: peak))
        }
        return heard
    }
}

/// Two hands that clap exactly twice, both heard and seen. Applause goes on, so it does not count.
struct DoubleClap {
    /// From one clap to the next.
    static let pair = 0.12...0.9
    /// How long there must be no third one, which would come at the same pace.
    static func rest(after spacing: Double) -> Double { max(0.45, 1.25 * spacing + 0.15) }

    /// `gap`: between the hands, in palm lengths, if there are two.
    private struct View { let time: Double; let gap: Double?; let count: Int; let x: Double; let y: Double; let size: Double }
    /// How sure it is that the hands met. In a quick clap they are too blurred to be seen for a moment.
    private enum Meeting { case seen, blurred, no(String) }
    private var views: [View] = []
    private var nearAt = -Double.infinity
    private var waiting: [ClapSound.Heard] = []
    private var claps: [(time: Double, isSeen: Bool)] = []
    /// What became of each sound, to find out later why something did not work.
    private(set) var notes: [String] = []

    /// Two hands close to each other mean to clap, so one of them alone means nothing.
    func isClapping(at time: Double) -> Bool { time - max(nearAt, claps.last?.time ?? -.infinity) < 0.6 }

    mutating func process(_ hands: [HandPoints], heard: [ClapSound.Heard], aspect: Double, at time: Double, isBusy: Bool) -> Bool {
        notes = []
        look(at: hands.compactMap { HandShape($0, aspect: aspect) }, time)
        if isBusy { claps = [] }
        waiting += heard
        // The images from just after the sound tell too.
        while let next = waiting.first, time - next.time >= 0.12 {
            waiting.removeFirst()
            let loud = String(format: "%.0f dB", next.loudness)
            switch meeting(at: next.time) {
            case .no(let problem):
                // Sounds without any hands are not worth a note.
                if views.contains(where: { $0.count > 0 }) { notes.append("sound, \(loud), no clap: \(problem)") }
            case let how:
                var isSeen = false
                if case .seen = how { isSeen = true }
                notes.append("clap heard, \(loud), hands \(isSeen ? "seen together" : "blurred")")
                if !isBusy { claps.append((next.time, isSeen)) }
            }
        }
        guard let last = claps.last else { return false }
        // Only what followed quickly belongs together.
        var run = [last]
        for clap in claps.dropLast().reversed() where run[0].time - clap.time <= Self.pair.upperBound { run.insert(clap, at: 0) }
        if run.count == 2, run[1].time - run[0].time >= Self.pair.lowerBound {
            guard time - last.time >= Self.rest(after: run[1].time - run[0].time) else { return false }
            claps = []
            if run.contains(where: \.isSeen) { return true }
            notes.append("two claps heard, but the hands were never seen together")
            return false
        }
        // After applause, the last claps must not count as two.
        if time - last.time > Self.pair.upperBound + 0.2 { claps = [] }
        return false
    }

    private mutating func look(at shapes: [HandShape], _ time: Double) {
        views.removeAll { $0.time < time - 1.6 }
        guard shapes.count >= 2, max(shapes[0].size, shapes[1].size) < 1.9 * min(shapes[0].size, shapes[1].size) else {
            let one = shapes.first
            return views.append(View(time: time, gap: nil, count: shapes.count, x: one?.x ?? 0, y: one?.y ?? 0, size: one?.size ?? 1))
        }
        let a = shapes[0], b = shapes[1], size = (a.size + b.size) / 2, gap = hypot(a.x - b.x, a.y - b.y) / size
        views.append(View(time: time, gap: gap, count: 2, x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, size: size))
        if gap < 3.5 { nearAt = time }
    }

    private func meeting(at time: Double) -> Meeting {
        let follows = claps.last.map { time - $0.time <= Self.pair.upperBound } ?? false
        let before = views.filter { $0.time < time && $0.time >= time - 0.9 && $0.gap != nil }
        // The first one comes from two hands that were apart.
        if !follows {
            guard let widest = before.compactMap(\.gap).max() else { return .no("two hands were not seen") }
            guard widest >= 1.2 else { return .no("hands were not apart before") }
        }
        let now = views.filter { abs($0.time - time) <= 0.12 }
        if now.contains(where: { $0.gap ?? 9 <= 1.3 }) { return .seen }
        // Hands that touch are often seen as one, in the middle between where they were.
        if let last = before.last, last.gap! <= 3.5,
           now.contains(where: { $0.count == 1 && hypot($0.x - last.x, $0.y - last.y) <= 0.45 * last.gap! * $0.size }) { return .seen }
        if now.contains(where: { $0.count == 0 }) { return .blurred }
        return .no(now.compactMap(\.gap).min().map { String(format: "hands were apart, %.1f", $0) } ?? "only one hand was seen")
    }
}

/// The built-in microphone. Only the last half second is in memory, as loudness. Nothing is saved.
final class Ear: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "look.microphone", qos: .userInteractive)
    private let control = DispatchQueue(label: "look.microphone.control")
    private let lock = NSLock()
    private var heard: [ClapSound.Heard] = []
    /// Only used on `queue`.
    private var sound = ClapSound()
    /// Hears the same sound. Set before it starts.
    var voice: Voice?

    /// What was heard since the last time.
    func take() -> [ClapSound.Heard] {
        lock.lock()
        defer { lock.unlock(); heard = [] }
        return heard
    }

    /// Without a microphone, or without permission, it stays silent, and claps do nothing.
    func start() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        if session.inputs.isEmpty {
            // Never a headset: using its microphone would make its sound worse.
            guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
                .devices.first(where: { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) }),
                let input = try? AVCaptureDeviceInput(device: device) else { return }
            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: ClapSound.rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
            ]
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else { return }
            session.addInput(input)
            session.addOutput(output)
        }
        control.async {
            self.queue.sync { self.sound = ClapSound() }
            _ = self.take()
            if !self.session.isRunning { self.session.startRunning() }
        }
    }
    func stop() { control.async { if self.session.isRunning { self.session.stopRunning() } } }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        var samples = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size)
        guard !samples.isEmpty, CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: samples.count * MemoryLayout<Float>.size, destination: &samples) == noErr else { return }
        // By the same clock as the camera's images.
        var start = CMSampleBufferGetPresentationTimeStamp(buffer)
        if let clock = session.synchronizationClock { start = CMSyncConvertTime(start, from: clock, to: CMClockGetHostTimeClock()) }
        let end = start.seconds + Double(samples.count) / ClapSound.rate
        voice?.hear(samples, at: end)
        let new = sound.process(samples, endingAt: end)
        guard !new.isEmpty else { return }
        lock.withLock { heard += new }
    }
}
