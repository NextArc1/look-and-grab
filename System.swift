import AppKit
import AudioToolbox
import CoreAudio
import QuartzCore

/// The volume of whatever the sound comes out of.
enum Volume {
    private static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static var device: AudioDeviceID? {
        var device = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var place = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        let result = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &place, 0, nil, &size, &device)
        return result == noErr && device != 0 ? device : nil
    }

    /// From 0 to 1. Nil if it cannot be changed, as with many monitors.
    static var level: Double? {
        guard let device else { return nil }
        var place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var canSet = DarwinBoolean(false), level = Float32(0), size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectIsPropertySettable(device, &place, &canSet) == noErr, canSet.boolValue,
              AudioObjectGetPropertyData(device, &place, 0, nil, &size, &level) == noErr else { return nil }
        return Double(level)
    }

    static func set(_ level: Double) {
        guard let device else { return }
        var level = Float32(min(max(level, 0), 1)), mute = UInt32(0)
        var place = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        AudioObjectSetPropertyData(device, &place, 0, nil, UInt32(MemoryLayout<Float32>.size), &level)
        var muted = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
        if level > 0, AudioObjectHasProperty(device, &muted) {
            AudioObjectSetPropertyData(device, &muted, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
        }
    }
}

/// Mission Control: every open window at once.
@MainActor final class Overview {
    private var wasOpened = false
    private var openedAt = Date.distantPast
    /// The Dock told of this opening, so it will also tell of the closing.
    private var isTold = false
    private var observer: AXObserver?

    /// Without word from the Dock, a click or a key closed it, or it was long ago. It must never seem open for good,
    /// because the hand can do little then.
    var isOpen: Bool {
        guard wasOpened, !isTold else { return wasOpened }
        let age = Date().timeIntervalSince(openedAt)
        return age < 20 && ![CGEventType.leftMouseDown, .keyDown].contains {
            CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) < age
        }
    }

    /// The Dock says when it opens or closes, so also when the user does it another way. Needs the permission.
    func watch() {
        guard observer == nil, AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        var made: AXObserver?
        guard AXObserverCreate(dock.processIdentifier, { _, _, name, context in
            guard let context else { return }
            let overview = Unmanaged<Overview>.fromOpaque(context).takeUnretainedValue(), name = name as String
            MainActor.assumeIsolated {
                overview.wasOpened = name != "AXExposeExit"
                overview.isTold = overview.wasOpened
            }
        }, &made) == .success, let made else { return }
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        for name in ["AXExposeShowAllWindows", "AXExposeExit"] {
            AXObserverAddNotification(made, element, name as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .defaultMode)
        observer = made
    }

    /// Opening the application a second time closes it.
    func toggle(onFailure: @escaping () -> Void) {
        watch()
        let wanted = !isOpen
        wasOpened = wanted
        isTold = false
        openedAt = Date()
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: .init()
        ) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated {
                self.wasOpened = false
                onFailure()
            } }
        }
    }
}

/// The lock screen, at once, as with Control + Command + Q.
enum LockScreen {
    /// macOS has no public call for it, and the keys are other ones on some keyboards. Returns whether it could.
    static func lock() -> Bool {
        guard let library = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW),
              let symbol = dlsym(library, "SACLockScreenImmediate") else { return false }
        return unsafeBitCast(symbol, to: (@convention(c) () -> Int32).self)() == 0
    }
}

/// Turns the wheel under the pointer, evenly although the camera has only 30 images a second.
@MainActor final class Scroller {
    private var left = 0.0
    private var timer: Timer?

    /// When it last turned, so that it is not taken for the user's own mouse. Read from the camera's queue.
    nonisolated static func wasJustTurned() -> Bool { lock.withLock { CACurrentMediaTime() - turnedAt < 1 } }
    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var turnedAt = -Double.infinity

    /// In points, up is positive.
    func push(_ points: Double) {
        // A new direction counts at once.
        if left * points < 0 { left = 0 }
        left += points
        guard timer == nil, left != 0 else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 90, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.turn() }
        }
    }
    func stop() {
        left = 0
        timer?.invalidate()
        timer = nil
    }
    private func turn() {
        let step = Self.step(left)
        guard step != 0 else { return stop() }
        left -= Double(step)
        Self.lock.withLock { Self.turnedAt = CACurrentMediaTime() }
        let event = CGEvent(
            scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState), units: .pixel, wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0)
        event?.flags = []
        event?.post(tap: .cghidEventTap)
    }
    nonisolated static func step(_ left: Double) -> Int32 {
        abs(left) < 1 ? 0 : Int32((left * 0.14).rounded(.awayFromZero))
    }
}
