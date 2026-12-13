import Darwin
import Foundation

/// The app group shared by the containing app and the keyboard extension.
nonisolated enum AppGroup {
    private static let baseIdentifier = "group.shion.localvoicekeyboard"

    /// The group as signed. AltStore re-signs with the installing user's team and renames the
    /// group to `<base>.<team ID>`, listing the new name under `ALTAppGroups` in every bundle's
    /// Info.plist (the app's and each extension's), so all three processes agree on it.
    static let identifier: String = {
        let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return groups.first { $0.hasPrefix(baseIdentifier) } ?? baseIdentifier
    }()

    /// URL scheme the keyboard uses to bring the containing app to the foreground.
    static let openAppURL = URL(string: "localvoicekeyboard://open")!

    /// Opened by the keyboard when no model is installed: the app downloads the selected one.
    static let downloadModelURL = URL(string: "localvoicekeyboard://download")!

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// Shared defaults. `UserDefaults` is thread-safe, so the unchecked access is fine.
    nonisolated(unsafe) static let defaults: UserDefaults = UserDefaults(suiteName: identifier) ?? .standard

    /// Returns a URL inside the shared container, creating the parent directory on demand.
    static func url(_ relativePath: String, isDirectory: Bool = false) -> URL? {
        guard let container else { return nil }
        let url = container.appendingPathComponent(relativePath, isDirectory: isDirectory)
        let parent = isDirectory ? url : url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        return url
    }
}

/// Physical memory footprint of the current process, in megabytes.
nonisolated func processMemoryMegabytes() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1 }
    return Int(info.phys_footprint) / (1024 * 1024)
}
