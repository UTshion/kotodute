import Darwin
import Foundation

/// Measures disk writes so storage growth can be traced to a process.
///
/// Each process (app or keyboard) reports the bytes it wrote itself, and the app also tracks the
/// device's free space, which falls when any process on the device writes.
nonisolated enum DiskMonitor {
    struct Sample: Sendable {
        let date: Date
        let processBytesWritten: UInt64
        let freeBytes: Int64
    }

    /// Bytes this process has written to disk since it started.
    static func processBytesWritten() -> UInt64 {
        var usage = rusage_info_v4()
        let result = withUnsafeMutableBytes(of: &usage) { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return procPidRusage(getpid(), RUSAGE_INFO_V4, base)
        }
        return result == 0 ? usage.ri_diskio_byteswritten : 0
    }

    /// Free space on the data volume, without purgeable space.
    static func freeBytes() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    static func sample() -> Sample {
        Sample(date: Date(), processBytesWritten: processBytesWritten(), freeBytes: freeBytes())
    }

    static func megabytes(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }
}

/// `proc_pid_rusage` from libproc; the iOS SDK ships the symbol without a Swift declaration.
@_silgen_name("proc_pid_rusage")
nonisolated private func procPidRusage(_ pid: Int32, _ flavor: Int32, _ buffer: UnsafeMutableRawPointer) -> Int32
