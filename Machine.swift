import AppKit
import IOKit
import IOKit.ps

/// More about this Mac than how busy it is. Everything here can be read without a permission. Used on one queue only.
final class Machine {
    struct State {
        /// How busy each core is, from 0 to 1.
        var cores: [Double] = []
        var graphics: Double?
        /// How full the disk is, and how many bytes are free.
        var disk: Double?, free: Int64 = 0
        /// From 0 to 1. Nil without a battery.
        var battery: Double?, isPlugged = false
        /// Bytes a second.
        var down = 0.0, up = 0.0
        /// The apps that need the most, in cores.
        var busiest: [App] = []
        /// Seconds since it was started.
        var uptime = 0.0
        var heat = ProcessInfo.ThermalState.nominal
    }
    struct App: Equatable { let name: String; let cores: Double }

    private var state = State()
    private var count = 0
    private var ticks: [(busy: UInt32, idle: UInt32)] = []
    private var net: (at: Double, all: [String: (down: UInt32, up: UInt32)])?
    private var spent: (at: Double, all: [pid_t: UInt64])?

    /// Once a second.
    func read() -> State {
        readCores()
        readNet()
        if count % 2 == 0 { state.graphics = Self.graphics() }
        if count % 4 == 0 { readApps() }
        if count % 30 == 0 { readDisk(); readBattery() }
        var began = timeval(), size = MemoryLayout<timeval>.stride
        if sysctlbyname("kern.boottime", &began, &size, nil, 0) == 0 { state.uptime = Date().timeIntervalSince1970 - Double(began.tv_sec) }
        state.heat = ProcessInfo.processInfo.thermalState
        count += 1
        return state
    }

    private func readCores() {
        var many: natural_t = 0, info: processor_info_array_t?, size: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &many, &info, &size) == KERN_SUCCESS, let info else { return }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let new = (0..<Int(many)).map { core -> (busy: UInt32, idle: UInt32) in
            func one(_ kind: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(kind)]) }
            return (one(CPU_STATE_USER) &+ one(CPU_STATE_SYSTEM) &+ one(CPU_STATE_NICE), one(CPU_STATE_IDLE))
        }
        if new.count == ticks.count {
            state.cores = zip(new, ticks).map { new, old in
                let busy = Double(new.busy &- old.busy), idle = Double(new.idle &- old.idle)
                return busy + idle > 0 ? busy / (busy + idle) : 0
            }
        }
        ticks = new
    }
    private func readNet() {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return }
        defer { freeifaddrs(first) }
        var all: [String: (down: UInt32, up: UInt32)] = [:], next = first
        while let one = next {
            next = one.pointee.ifa_next
            let name = String(cString: one.pointee.ifa_name)
            // Wi-Fi and cables. The others would count the same bytes twice.
            guard name.hasPrefix("en"), one.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), let data = one.pointee.ifa_data?.assumingMemoryBound(to: if_data.self).pointee else { continue }
            all[name] = (data.ifi_ibytes, data.ifi_obytes)
        }
        let now = CACurrentMediaTime()
        if let net, now > net.at {
            var down = 0.0, up = 0.0
            // The counters start again after 4 GB.
            for (name, one) in all { if let old = net.all[name] { down += Double(one.down &- old.down); up += Double(one.up &- old.up) } }
            (state.down, state.up) = (down / (now - net.at), up / (now - net.at))
        }
        net = (now, all)
    }
    private static func graphics() -> Double? {
        var found: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &found) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(found) }
        while case let one = IOIteratorNext(found), one != 0 {
            defer { IOObjectRelease(one) }
            let all = IORegistryEntryCreateCFProperty(one, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any]
            if let share = all?["Device Utilization %"] as? Int { return Double(min(max(share, 0), 100)) / 100 }
        }
        return nil
    }
    /// The user's own apps. macOS does not tell about those of others.
    private func readApps() {
        var pids = [pid_t](repeating: 0, count: 4096)
        let many = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard many > 0 else { return }
        var base = mach_timebase_info()
        mach_timebase_info(&base)
        let now = CACurrentMediaTime(), size = Int32(MemoryLayout<proc_taskinfo>.stride)
        var all: [pid_t: UInt64] = [:], sums: [String: Double] = [:]
        for pid in pids.prefix(many) where pid > 0 {
            var info = proc_taskinfo()
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let used = info.pti_total_user + info.pti_total_system
            all[pid] = used
            guard let spent, let old = spent.all[pid], used > old else { continue }
            let cores = Double(used - old) * Double(base.numer) / Double(base.denom) / 1e9 / (now - spent.at)
            guard cores > 0.02 else { continue }
            var name = [CChar](repeating: 0, count: 256)
            guard proc_name(pid, &name, UInt32(name.count)) > 0 else { continue }
            sums[Self.plain(String(cString: name)), default: 0] += cores
        }
        if spent != nil { state.busiest = sums.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(5).map { App(name: $0.key, cores: $0.value) } }
        spent = (now, all)
    }
    /// The parts of an app count as that app.
    static func plain(_ name: String) -> String { name.range(of: " Helper").map { String(name[..<$0.lowerBound]) } ?? name }
    private func readDisk() {
        guard let all = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = all.volumeTotalCapacity, let free = all.volumeAvailableCapacityForImportantUsage, total > 0 else { return }
        (state.disk, state.free) = (min(max(1 - Double(free) / Double(total), 0), 1), free)
    }
    private func readBattery() {
        state.battery = nil
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for one in list {
            guard let all = IOPSGetPowerSourceDescription(info, one)?.takeUnretainedValue() as? [String: Any], all[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = all[kIOPSCurrentCapacityKey] as? Int, let most = all[kIOPSMaxCapacityKey] as? Int, most > 0 else { continue }
            state.battery = Double(now) / Double(most)
            state.isPlugged = all[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        }
    }
}
