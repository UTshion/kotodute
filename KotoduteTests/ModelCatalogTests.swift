import Foundation
import Testing
@testable import LocalVoiceKeyboard

@MainActor
@Suite("ModelCatalog")
struct ModelCatalogTests {
    private func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }

    @Test(arguments: ModelVariant.allCases)
    func everyFileIsPinned(_ variant: ModelVariant) {
        let files = ModelCatalog.files(for: variant)
        #expect(files.count == 11)
        #expect(Set(files.map(\.path)).count == files.count)
        #expect(files.allSatisfy { isSHA256($0.sha256) && $0.bytes > 0 })
    }

    @Test func totalSizesMatchTheREADME() {
        #expect(ModelCatalog.totalBytes(for: .nanoQ8) == 512_711_691)   // ~505 MB
        #expect(ModelCatalog.totalBytes(for: .nanoF16) == 887_016_061)  // ~885 MB
    }

    @Test func remoteURLIsPinnedToTheRevision() throws {
        let file = try #require(ModelCatalog.files(for: .nanoQ8).first)
        let url = ModelCatalog.remoteURL(for: file, variant: .nanoQ8)
        #expect(url?.absoluteString == "https://huggingface.co/\(ModelCatalog.repository)/resolve/\(ModelCatalog.revision)/q8/vocab.json")
    }

    @Test func hashesFiles() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        try Data("abc".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(try ModelCatalog.sha256(of: url) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func conversionModelIsPinned() {
        #expect(isSHA256(ConversionModel.sha256))
        #expect(ConversionModel.bytes > 0)
    }
}
