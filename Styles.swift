import AppKit
import AVFoundation
import Speech

// What the whole Mac looks and sounds like. Regular is as it always was, without any of this.

enum Style: String, CaseIterable {
    case regular = "Regular", batman = "Batman", ironMan = "Iron Man"

    /// Counts only if nothing else was said, so that dictating a sentence with these words in it does nothing.
    static func said(_ text: String) -> Style? {
        var words = text.lowercased().split { !$0.isLetter }.map(String.init)
        let before: Set = ["hey", "ok", "okay", "please", "go", "to", "into", "in", "switch", "computer", "back"]
        while let first = words.first, before.contains(first) { words.removeFirst() }
        if words.last == "please" { words.removeLast() }
        switch words.joined() {
        case "batmanmode", "badmanmode", "batmansmode", "batmanmod": return .batman
        case "ironmanmode", "ironmansmode", "ironmanmod": return .ironMan
        case "regularmode", "normalmode", "regularmod": return .regular
        default: return nil
        }
    }
}

/// Whether somebody is at the desk.
struct Presence {
    enum Change { case left, back }
    static let pause = 20.0
    private(set) var isAway = false
    private(set) var leftAt = 0.0
    private var seenAt: Double?
    private var faces: [Double] = []

    /// `idle`: how long ago the keyboard or the mouse was used, in seconds.
    mutating func see(isFace: Bool, isHand: Bool, idle: Double, at time: Double) -> Change? {
        let last = seenAt ?? time
        // After a gap, such as sleep, it starts to wait again.
        if seenAt == nil { seenAt = time }
        if isFace { faces.append(time) }
        faces.removeAll { $0 < time - 0.6 }
        if isAway {
            // One image with a face in it can be a mistake.
            guard idle < 0.4 || (faces.count >= 6 && time - faces[0] >= 0.25) else { return nil }
            isAway = false
            seenAt = time
            return .back
        }
        if isFace || isHand { seenAt = time; return nil }
        guard time - last >= Self.pause, idle >= Self.pause else { return nil }
        isAway = true
        leftAt = last
        return .left
    }
}

/// Which screen stays bright. It waits a moment, so that a glance does not make them flicker.
struct Spotlight {
    private(set) var screen: Int?
    private var next: (screen: Int, since: Double)?

    /// Returns whether it moved.
    mutating func look(at new: Int?, time: Double) -> Bool {
        guard let new, new != screen else { next = nil; return false }
        guard screen != nil else { screen = new; return true }
        if next?.screen != new { next = (new, time) }
        guard time - next!.since >= 0.3 else { return false }
        screen = new
        next = nil
        return true
    }
}

/// Hears the names of the styles. The words are found on this Mac, and only while somebody speaks.
final class Voice {
    var onStyle: ((Style) -> Void)?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ClapSound.rate, channels: 1, interleaved: false)!
    private var isOn = false
    private let lock = NSLock()
    private var spokeAt = -Double.infinity
    /// So that nothing is said into what the user says, such as while they dictate.
    var isSomebodySpeaking: Bool { lock.withLock { CMClockGetTime(CMClockGetHostTimeClock()).seconds - spokeAt < 2.5 } }
    // Only used on the microphone's queue:
    private var before: [[Float]] = []
    private var request: SFSpeechAudioBufferRecognitionRequest?
    /// Kept until they have answered.
    private var tasks: [SFSpeechRecognitionTask] = []
    private var began = 0.0, loudAt = 0.0
    private var quiet: Float = 0.002

    static var isPossible: Bool { SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition ?? false }

    func start() {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, Self.isPossible else { return }
        isOn = true
    }
    func stop() { isOn = false }

    func hear(_ samples: [Float], at time: Double) {
        guard isOn else { return end() }
        let level = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        // Follows the noise in the room: quickly down, slowly up.
        quiet = level < quiet ? quiet * 0.8 + level * 0.2 : min(quiet * 1.002 + 0.000001, 0.02)
        if level > max(quiet * 3, 0.003) {
            loudAt = time
            lock.withLock { spokeAt = time }
        }
        guard request != nil else {
            before.append(samples)
            if before.reduce(0, { $0 + $1.count }) > 9600 { before.removeFirst() }
            if loudAt == time { begin(at: time) }
            return
        }
        push(samples)
        // The names are short. Longer speech is something else, and is not followed to its end.
        if time - loudAt > 0.7 || time - began > 4 { end() }
    }

    private func begin(at time: Double) {
        guard let recognizer, recognizer.isAvailable else { return }
        let new = SFSpeechAudioBufferRecognitionRequest()
        new.requiresOnDeviceRecognition = true
        new.shouldReportPartialResults = false
        new.addsPunctuation = false
        new.contextualStrings = ["Batman mode", "Iron Man mode", "Regular mode"]
        request = new
        began = time
        tasks = tasks.suffix(3) + [recognizer.recognitionTask(with: new) { [weak self] result, _ in
            guard let result, result.isFinal, let style = Style.said(result.bestTranscription.formattedString) else { return }
            DispatchQueue.main.async { self?.onStyle?(style) }
        }]
        before.forEach(push)
        before = []
    }
    private func push(_ samples: [Float]) {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        request?.append(buffer)
    }
    private func end() {
        guard request != nil else { return }
        request?.endAudio()
        request = nil
    }
}

/// What the AIs do. Claude Code keeps a file for each session on this Mac, and only the ends of those are read.
final class Agents {
    enum State { case working, finished, stopped }
    struct Session: Equatable { let id: String; let title: String; let project: String; let state: State; let date: Date }
    struct News: Equatable { var finished: [String] = []; var stopped: [String] = [] }

    private let folder: URL
    private var known: [URL: (changed: Date, session: Session?)] = [:]
    private var projects: [URL: String] = [:]
    private static let dates: ISO8601DateFormatter = {
        let form = ISO8601DateFormatter()
        form.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return form
    }()

    init(folder: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")) { self.folder = folder }

    /// The latest first. Files that did not change are not read again.
    func sessions(since date: Date, now: Date = Date()) -> [Session] {
        let files = FileManager.default
        var all: [Session] = []
        for project in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            for file in (try? files.contentsOfDirectory(at: project, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where file.pathExtension == "jsonl" {
                var fresh = file
                fresh.removeAllCachedResourceValues()
                guard let changed = try? fresh.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed > date else { continue }
                if known[file]?.changed != changed { known[file] = (changed, read(file)) }
                guard let one = known[file]?.session, one.date > date else { continue }
                // Quiet for long without an end: it was interrupted, or waits for the user.
                if one.state == .working, now.timeIntervalSince(changed) > 900 { continue }
                all.append(one)
            }
        }
        return all.sorted { $0.date > $1.date }
    }
    func news(since date: Date) -> News {
        let all = sessions(since: date)
        return News(finished: all.filter { $0.state == .finished }.map(\.project), stopped: all.filter { $0.state == .stopped }.map(\.project))
    }

    /// The last thing that was said in a session, by the user or the AI.
    private func read(_ file: URL) -> Session? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // It began in the folder of the project. Later it may have gone to others.
        if projects[file] == nil, let head = try? handle.read(upToCount: 200_000) {
            for line in head.split(separator: 10) {
                guard let place = Self.entry(line)?["cwd"] as? String else { continue }
                projects[file] = URL(fileURLWithPath: place).lastPathComponent
                break
            }
        }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        var title: String?, last: (state: State, date: Date)?
        for line in data.split(separator: 10).reversed() where last == nil || title == nil {
            let isTitle = line.count < 2000 && line.range(of: Data("-title\"".utf8)) != nil
            guard isTitle || last == nil, let entry = Self.entry(line), let type = entry["type"] as? String else { continue }
            if title == nil { title = entry["customTitle"] as? String ?? entry["aiTitle"] as? String }
            guard last == nil, type == "assistant" || type == "user", entry["isSidechain"] as? Bool != true,
                  let date = (entry["timestamp"] as? String).flatMap(Self.dates.date) else { continue }
            let reason = (entry["message"] as? [String: Any])?["stop_reason"] as? String
            last = (entry["isApiErrorMessage"] as? Bool == true ? .stopped : type == "assistant" && reason == "end_turn" ? .finished : .working, date)
        }
        guard let last else { return nil }
        let project = (projects[file] ?? "one project").replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return Session(id: file.lastPathComponent, title: title ?? project, project: project, state: last.state, date: last.date)
    }
    private static func entry(_ line: Data) -> [String: Any]? { try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] }

    /// As it is said out loud. It only knows that an AI finished, not whether what it made is good.
    static func sentence(_ news: News) -> String? {
        func list(_ names: [String]) -> String {
            let names = Array(Set(names)).sorted()
            return names.count > 3 ? "\(names.count) projects" : ListFormatter.localizedString(byJoining: names)
        }
        var parts: [String] = []
        if !news.finished.isEmpty {
            parts.append(news.finished.count == 1 ? "One A.I. finished, in \(list(news.finished))." : "\(news.finished.count) A.I.s finished, in \(list(news.finished)).")
        }
        if !news.stopped.isEmpty { parts.append("One stopped with an error, in \(list(news.stopped)).") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

/// Tells of an AI that is done, but only after it worked for a while. Short answers would be a constant chatter.
struct Watch {
    static let long = 120.0
    private var began: [String: Date] = [:]

    mutating func see(_ sessions: [Agents.Session], at now: Date) -> [Agents.Session] {
        var done: [Agents.Session] = []
        for one in sessions {
            if one.state == .working {
                if began[one.id] == nil { began[one.id] = now }
            } else if let start = began.removeValue(forKey: one.id), one.state == .stopped || now.timeIntervalSince(start) >= Self.long {
                done.append(one)
            }
        }
        let ids = Set(sessions.map(\.id))
        began = began.filter { ids.contains($0.key) }
        return done
    }
}

func spoken(minutes seconds: Double) -> String? {
    let minutes = Int(seconds / 60)
    if minutes < 1 { return nil }
    if minutes < 60 { return minutes == 1 ? "one minute" : "\(minutes) minutes" }
    let hours = minutes / 60, rest = minutes % 60
    return (hours == 1 ? "one hour" : "\(hours) hours") + (rest < 5 ? "" : " and \(rest) minutes")
}

/// Made here from waves, so that there are no recordings of anybody.
@MainActor final class Sounds {
    enum Kind: CaseIterable { case boom, ping, sweep, cut, power, lock, throwing, down, alert, chime }
    private var made: [Kind: NSSound] = [:]
    private let speaker = AVSpeechSynthesizer()

    func play(_ kind: Kind, volume: Float = 0.7) {
        let sound = made[kind] ?? NSSound(data: Self.file(Self.samples(kind)))
        made[kind] = sound
        sound?.stop()
        sound?.volume = volume
        sound?.play()
    }
    func speak(_ text: String, as style: Style) {
        speaker.stopSpeaking(at: .immediate)
        let words = AVSpeechUtterance(string: text)
        words.voice = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-GB" && $0.gender == .male }
            .max { ($0.quality.rawValue, $0.name.hasPrefix("Daniel") ? 1 : 0) < ($1.quality.rawValue, $1.name.hasPrefix("Daniel") ? 1 : 0) }
        words.pitchMultiplier = style == .batman ? 0.72 : 1.02
        words.rate = style == .batman ? 0.45 : 0.52
        words.volume = 0.8
        speaker.speak(words)
    }
    func hush() {
        speaker.stopSpeaking(at: .immediate)
        made.values.forEach { $0.stop() }
    }

    nonisolated static func samples(_ kind: Kind) -> [Float] {
        let rate = 44100.0
        var random = SystemRandomNumberGenerator(), low = 0.0, phase = 0.0, second = 0.0
        func noise() -> Double { Double.random(in: -1...1, using: &random) }
        func make(_ length: Double, _ wave: (Double) -> Double) -> [Float] {
            (0..<Int(length * rate)).map { i in
                let t = Double(i) / rate
                return Float(tanh(wave(t)) * min(1, (length - t) / 0.08))
            }
        }
        switch kind {
        case .boom:
            return make(3.4) { t in
                phase += 2 * .pi * (30 + 62 * exp(-t * 5)) / rate
                second += 2 * .pi * 55.4 / rate
                low += (noise() - low) * 0.02
                return 1.5 * sin(phase) * exp(-t * 1.3) + 2.6 * low * exp(-t * 2.2) + 0.22 * sin(second) * min(t * 2, 1) * exp(-t * 0.9)
            }
        case .ping:
            return make(2.2) { t in
                // The echoes come from further away each time.
                (0..<4).reduce(0) { sum, k in
                    let u = t - Double(k) * 0.33
                    return u < 0 ? sum : sum + sin(2 * .pi * (930 - 60 * u) * u) * exp(-u * 7) * pow(0.42, Double(k)) * 0.5 * min(u * 300, 1)
                }
            }
        case .sweep:
            return make(2.6) { t in
                low += (noise() - low) * (0.01 + 0.09 * sin(.pi * t / 2.6))
                phase += 2 * .pi * (44 + 16 * t) / rate
                return (2.2 * low + 0.35 * sin(phase)) * pow(sin(.pi * t / 2.6), 1.5)
            }
        case .power:
            // Something heavy starts to turn, and a chord opens up.
            return make(4.2) { t in
                let up = 1 - exp(-t * 1.5)
                phase += 2 * .pi * (48 + 330 * up * up) / rate
                second += 2 * .pi * (47 + 8 * up) / rate
                low += (noise() - low) * (0.02 + 0.10 * up)
                let hum = 0.6 * sin(second) + 0.22 * sin(2 * second) + 0.12 * sin(3 * second)
                let whine = 0.16 * sin(phase) * exp(-pow(t - 1.1, 2) * 1.4) + 0.06 * sin(phase * 2.01) * exp(-pow(t - 1.2, 2) * 2)
                let open = min(max((t - 1.3) / 0.35, 0), 1) * exp(-max(t - 1.65, 0) * 1.05)
                let chord = [220.0, 329.6, 440, 554.4, 659.3].enumerated().reduce(0.0) { $0 + sin(2 * .pi * $1.element * (1 + 0.0009 * sin(t * 5 + Double($1.offset))) * t) / Double($1.offset + 3) }
                return hum * min(t * 3, 1) * exp(-t * 0.55) + whine + 0.5 * low * exp(-pow(t - 1.25, 2) * 9) + 0.42 * chord * open
            }
        case .lock:
            return make(0.5) { t in
                [(0.0, 1480.0), (0.075, 2217.0)].reduce(0) { sum, one in
                    let u = t - one.0
                    return u < 0 ? sum : sum + 0.34 * (sin(2 * .pi * one.1 * u) + 0.3 * sin(4 * .pi * one.1 * u)) * exp(-u * 17) * min(u * 900, 1)
                }
            }
        case .throwing:
            return make(1.0) { t in
                low += (noise() - low) * (0.03 + 0.30 * exp(-pow(t - 0.22, 2) * 40))
                phase += 2 * .pi * (180 + 620 * exp(-pow(t - 0.2, 2) * 22)) / rate
                let hit = t - 0.40
                return 1.1 * low * exp(-pow(t - 0.22, 2) * 30) + 0.13 * sin(phase) * exp(-pow(t - 0.2, 2) * 20)
                    + (hit < 0 ? 0 : 0.9 * sin(2 * .pi * (58 + 70 * exp(-hit * 30)) * hit) * exp(-hit * 9))
            }
        case .down:
            return make(1.6) { t in
                phase += 2 * .pi * (38 + 420 * exp(-t * 3.4)) / rate
                low += (noise() - low) * 0.05
                return (0.5 * sin(phase) + 0.18 * sin(phase * 2)) * exp(-t * 1.8) + 0.6 * low * exp(-t * 3)
            }
        case .alert:
            return make(1.9) { t in
                let u = t.truncatingRemainder(dividingBy: 0.62)
                phase += 2 * .pi * (u < 0.24 ? 587.3 : 440) / rate
                return t > 1.86 ? 0 : 0.34 * (sin(phase) + 0.35 * sin(3 * phase)) * min(u * 60, 1) * (u < 0.48 ? 1 : max(0, 1 - (u - 0.48) * 12))
            }
        case .chime:
            return make(1.8) { t in
                [(0.0, 659.3), (0.11, 830.6), (0.22, 987.8)].reduce(0) { sum, one in
                    let u = t - one.0
                    return u < 0 ? sum : sum + 0.2 * (sin(2 * .pi * one.1 * u) + 0.25 * sin(2 * .pi * one.1 * 2.76 * u) * exp(-u * 6)) * exp(-u * 3.4) * min(u * 400, 1)
                }
            }
        case .cut:
            return make(0.9) { t in
                phase += 2 * .pi * (25 + 110 * exp(-t * 14)) / rate
                return 1.7 * sin(phase) * exp(-t * 5) + 0.5 * noise() * exp(-t * 90)
            }
        }
    }
    nonisolated static func file(_ samples: [Float]) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); add(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); add(UInt32(16)); add(UInt16(1)); add(UInt16(1))
        add(UInt32(44100)); add(UInt32(88200)); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); add(bytes)
        samples.forEach { add(Int16(max(-1, min(1, $0)) * 32000)) }
        return data
    }
}

/// Good morning, good afternoon or good evening.
func greeting(at date: Date = Date()) -> String {
    let hour = Calendar.current.component(.hour, from: date)
    return hour >= 5 && hour < 12 ? "Good morning." : hour >= 12 && hour < 17 ? "Good afternoon." : "Good evening."
}
