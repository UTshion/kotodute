// swift-tools-version: 6.1

import PackageDescription

// Wraps azooKey's converter for the keyboard extension. A local package because the converter's
// neural engine (Zenzai) is enabled through a package trait, which a project file can't set.
let package = Package(
    name: "KanaKanjiConversion",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "KanaKanjiConversion", targets: ["KanaKanjiConversion"]),
    ],
    dependencies: [
        // The revision and trait the azooKey keyboard itself ships in its iOS extension.
        .package(
            url: "https://github.com/azooKey/AzooKeyKanaKanjiConverter",
            revision: "5a9c4f672f627c8db48241a3abc22409257f92cb",
            traits: ["ZenzaiCPU"]
        ),
    ],
    targets: [
        .target(
            name: "KanaKanjiConversion",
            dependencies: [
                .product(name: "KanaKanjiConverterModuleWithDefaultDictionary", package: "AzooKeyKanaKanjiConverter"),
            ],
            swiftSettings: [.interoperabilityMode(.Cxx)]
        ),
    ]
)
