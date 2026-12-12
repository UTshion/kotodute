import CryptoKit
import Foundation

/// Pinned files of `FluidInference/cohere-transcribe-2.0-nano-coreml` per variant.
/// Every file is verified with SHA-256 so a truncated or tampered download is never loaded.
nonisolated enum ModelCatalog {
    struct File: Sendable, Hashable {
        let path: String
        let sha256: String
        let bytes: Int64
    }

    static let repository = "FluidInference/cohere-transcribe-2.0-nano-coreml"
    static let revision = "98f452ae43451bd13c66d9a9ef697f439c5e8a61"

    private static let vocab = File(path: "vocab.json", sha256: "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076", bytes: 322_131)

    private static let decoder: [File] = [
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin", sha256: "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08", bytes: 243),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin", sha256: "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba", bytes: 1_127),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/metadata.json", sha256: "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008", bytes: 8_703),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/model.mil", sha256: "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386", bytes: 193_766),
        File(path: "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin", sha256: "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f", bytes: 167_981_120),
    ]

    private static let encoderQ8: [File] = [
        File(path: "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", sha256: "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287", bytes: 243),
        File(path: "cohere_encoder_v3.mlmodelc/coremldata.bin", sha256: "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192", bytes: 758),
        File(path: "cohere_encoder_v3.mlmodelc/metadata.json", sha256: "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab", bytes: 3_600),
        File(path: "cohere_encoder_v3.mlmodelc/model.mil", sha256: "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a", bytes: 1_200_000),
        File(path: "cohere_encoder_v3.mlmodelc/weights/weight.bin", sha256: "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475", bytes: 343_000_000),
    ]

    private static let encoderF16: [File] = [
        File(path: "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin", sha256: "fc59f7238bcc83c37264b606ebca423a43e0febdc0981c3af9cbfa304416012c", bytes: 243),
        File(path: "cohere_encoder_v3.mlmodelc/coremldata.bin", sha256: "94d1cebd1d887379d03cb9cbae599ffb08c2d198d13e7c9ce2b051c91838587f", bytes: 758),
        File(path: "cohere_encoder_v3.mlmodelc/metadata.json", sha256: "6df011c3f6b833bb6ae49fc9e53ba23132d7cab23f97790d8c3485f57eea945a", bytes: 3_539),
        File(path: "cohere_encoder_v3.mlmodelc/model.mil", sha256: "9f14e5ebfe4c13275b27b0a7a14cfe401a6eb768221fa51f8b05e22c021f805f", bytes: 1_155_951),
        File(path: "cohere_encoder_v3.mlmodelc/weights/weight.bin", sha256: "88d469357911f49f30aa93c8cb59515a050823a28b735433aaf465b432f7ce41", bytes: 717_348_480),
    ]

    static func files(for variant: ModelVariant) -> [File] {
        switch variant {
        case .nanoQ8: [vocab] + encoderQ8 + decoder
        case .nanoF16: [vocab] + encoderF16 + decoder
        }
    }

    static func totalBytes(for variant: ModelVariant) -> Int64 {
        files(for: variant).reduce(0) { $0 + $1.bytes }
    }

    static func directory(for variant: ModelVariant) -> URL? {
        AppGroup.container?.appendingPathComponent("Models/\(variant.rawValue)", isDirectory: true)
    }

    static func remoteURL(for file: File, variant: ModelVariant) -> URL? {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(variant.rawValue)/\(file.path)")
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
