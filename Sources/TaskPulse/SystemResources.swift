import Darwin
import Foundation
import IOKit

struct SystemResources {
    var cpu: Double?
    var gpu: Double?
    var memoryUsed: UInt64?
    var memoryTotal: UInt64?
    var pressure: Int32?
    var diskAvailable: Int64?
    var diskTotal: Int64?
    var readRate: Double?
    var writeRate: Double?
}

/// Each open panel gets a fresh baseline. Counters are read on this actor, outside the UI.
actor SystemResourceSampler {
    struct CPU {
        var busyTicks: [UInt32]
        var idle: UInt32

        func utilization(since previous: Self) -> Double? {
            let busy = zip(busyTicks, previous.busyTicks).reduce(0.0) { $0 + Double($1.0 &- $1.1) }
            let total = busy + Double(idle &- previous.idle)
            return total > 0 ? busy * 100 / total : nil
        }
    }
    struct IO {
        let read: UInt64
        let written: UInt64
    }
    private var previousCPU: CPU?
    private var lastCPU: Double?
    private var previousDisks: [UInt64: IO] = [:]
    private var previousTime: TimeInterval?

    func sample() -> SystemResources {
        var reading = SystemResources()
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cpu = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: cpu) / MemoryLayout<integer_t>.size)
        let cpuCount = Int(count)
        let result = withUnsafeMutablePointer(to: &cpu) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: cpuCount) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let ticks = cpu.cpu_ticks
            let current = CPU(busyTicks: [ticks.0, ticks.1, ticks.3], idle: ticks.2)
            if let previousCPU, let value = current.utilization(since: previousCPU) { lastCPU = value }
            reading.cpu = lastCPU
            previousCPU = current
        } else { previousCPU = nil; lastCPU = nil }

        var vm = vm_statistics64_data_t()
        count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let vmCount = Int(count)
        var pageSize: vm_size_t = 0
        let vmResult = withUnsafeMutablePointer(to: &vm) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: vmCount) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if vmResult == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS {
            let app = UInt64(vm.internal_page_count) - UInt64(min(vm.internal_page_count, vm.purgeable_count))
            let total = ProcessInfo.processInfo.physicalMemory
            let used = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * UInt64(pageSize)
            reading.memoryTotal = total
            reading.memoryUsed = min(used, total)
        }
        var pressure: Int32 = 0
        var size = MemoryLayout.size(ofValue: pressure)
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, nil, 0) == 0 {
            reading.pressure = pressure
        }

        var activity: [Double] = []
        forEachService("IOAccelerator", key: "PerformanceStatistics") { _, stats in
            if let value = (stats["Device Utilization %"] as? NSNumber)?.doubleValue, (0...100).contains(value) {
                activity.append(value)
            }
        }
        reading.gpu = activity.max()

        let volume = FileManager.default.homeDirectoryForCurrentUser
        if let capacity = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]) {
            reading.diskTotal = capacity.volumeTotalCapacity.map(Int64.init)
            reading.diskAvailable = capacity.volumeAvailableCapacity.map(Int64.init)
        }
        var disks: [UInt64: IO] = [:]
        forEachService("IOBlockStorageDriver", key: "Statistics") { entry, stats in
            var id: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS,
               let read = stats["Bytes (Read)"] as? NSNumber, let write = stats["Bytes (Write)"] as? NSNumber {
                disks[id] = IO(read: read.uint64Value, written: write.uint64Value)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let previousTime, let rates = Self.diskRates(disks, previous: previousDisks, seconds: now - previousTime) {
            (reading.readRate, reading.writeRate) = rates
        }
        previousDisks = disks
        previousTime = now
        return reading
    }

    static func diskRates(_ disks: [UInt64: IO], previous: [UInt64: IO], seconds: Double) -> (Double, Double)? {
        guard seconds > 0 else { return nil }
        var read = 0.0, written = 0.0, matched = false
        for (id, current) in disks {
            guard let old = previous[id], current.read >= old.read, current.written >= old.written else { continue }
            matched = true
            read += Double(current.read - old.read)
            written += Double(current.written - old.written)
        }
        return matched ? (read / seconds, written / seconds) : nil
    }

    private func forEachService(_ name: String, key: String, visit: (io_service_t, [String: Any]) -> Void) {
        var iterator: io_iterator_t = 0
        guard let match = IOServiceMatching(name), IOServiceGetMatchingServices(kIOMainPortDefault, match, &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                visit(service, value)
            }
        }
    }
}
