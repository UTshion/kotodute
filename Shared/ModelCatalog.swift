import CryptoKit
import Darwin
import Foundation

enum ModelCatalog {
    static let revision = "98f452ae43451bd13c66d9a9ef697f439c5e8a61"
    static let source = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    nonisolated static let files: [(path: String, sha256: String)] = [
        ("vocab.json", "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076"),
        ("cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287"),
        ("cohere_encoder_v3.mlmodelc/coremldata.bin", "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192"),
        ("cohere_encoder_v3.mlmodelc/metadata.json", "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab"),
        ("cohere_encoder_v3.mlmodelc/model.mil", "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a"),
        ("cohere_encoder_v3.mlmodelc/weights/weight.bin", "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475"),
        ("cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08"),
        ("cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba"),
        ("cohere_decoder_cache_external_v4.mlmodelc/metadata.json", "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008"),
        ("cohere_decoder_cache_external_v4.mlmodelc/model.mil", "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386"),
        ("cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f"),
    ]

    static var directory: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: RecordingDiagnostic.groupID)?
            .appendingPathComponent("Models/q8", isDirectory: true)
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

func appMemoryMegabytes() -> Int {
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
