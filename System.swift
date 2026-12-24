import AppKit
import AudioToolbox
import CoreAudio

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
