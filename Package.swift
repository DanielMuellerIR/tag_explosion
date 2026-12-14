// swift-tools-version:6.0
// Tag Explosion — Medien-Tag-Anzeige und -Editor.
// Aufbau: CTagLib (System-TagLib via pkg-config) → CTagShim (eigener C++-Shim
// mit C-Schnittstelle) → TagExplosionCore (portables Swift) → tagx (CLI).
// Die macOS-GUI liegt als eigenes Executable-Target in App/.
import PackageDescription

#if os(Linux)
let pdfDependencies: [Target.Dependency] = ["CPDFShim"]
let pdfTargets: [Target] = [
    .systemLibrary(name: "CQPDF", pkgConfig: "libqpdf", providers: [.apt(["libqpdf-dev"])]),
    .target(name: "CPDFShim", dependencies: ["CQPDF"]),
]
#else
let pdfDependencies: [Target.Dependency] = []
let pdfTargets: [Target] = []
#endif

let package = Package(
    name: "TagExplosion",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TagExplosionCore", targets: ["TagExplosionCore"]),
        .library(name: "TagExplosionApplication", targets: ["TagExplosionApplication"]),
        // Eigenständig nutzbar (kein TagLib nötig); die App bindet es direkt.
        .library(name: "EInvoiceCore", targets: ["EInvoiceCore"]),
        .executable(name: "tagx", targets: ["tagx"]),
        .executable(name: "tagx-engine", targets: ["TagExplosionDesktopEngine"]),
        // Gemeinsame Hilfen auch für das separate App-Testpaket; die App selbst
        // bindet dieses Produkt nicht ein.
        .library(name: "TagExplosionTestSupport", targets: ["TagExplosionTestSupport"]),
    ],
    dependencies: [
        // Apache-2.0, MIT-kompatibel
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
        // MIT — ZIP-Container-Zugriff für EPUB (läuft auch unter Linux)
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
    ],
    targets: [
        // System-TagLib (Homebrew: `brew install taglib`, Debian/Ubuntu: libtag-dev).
        // Liefert Include-/Linker-Flags über pkg-config an abhängige Targets.
        .systemLibrary(
            name: "CTagLib",
            pkgConfig: "taglib_c",
            providers: [.brew(["taglib"]), .apt(["libtag-dev", "libtag1-dev"])]
        ),
        // Eigener C++-Shim (MIT): einziger Berührungspunkt mit der TagLib-C++-API.
        .target(
            name: "CTagShim",
            dependencies: ["CTagLib"]
        ),
        // E-Rechnungs-Leser (nur Anzeige): ZUGFeRD/Factur-X/XRechnung/Peppol.
        // Bewusst ohne TagLib-/ZIP-Abhängigkeit; die PDF-Extraktion nutzt
        // CoreGraphics auf macOS und QPDF auf Linux.
        .target(
            name: "EInvoiceCore",
            dependencies: pdfDependencies
        ),
        .target(name: "CLookupHTTP", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "CXZShim", linkerSettings: [.linkedLibrary("lzma")]),
        // Portabler Kern: Datenmodell, Tag-IO, MediaInfo-Wrapper. Kein AppKit/SwiftUI.
        .target(
            name: "TagExplosionCore",
            dependencies: [
                "CTagShim",
                "CLookupHTTP",
                "CXZShim",
                "EInvoiceCore",
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
            ]
        ),
        .target(name: "TagExplosionApplication", dependencies: ["TagExplosionCore", "EInvoiceCore"]),
        .executableTarget(name: "TagExplosionDesktopEngine", dependencies: ["TagExplosionApplication"]),
        // CLI für Headless-Betrieb, Tests und Batch-Skripting.
        .executableTarget(
            name: "tagx",
            dependencies: [
                "TagExplosionCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            plugins: ["TagxVersionPlugin"]
        ),
        .plugin(
            name: "TagxVersionPlugin",
            capability: .buildTool(),
            path: "Plugins/TagxVersionPlugin"
        ),
        // Nur von Tests verwendet; nicht Bestandteil des App-Bundles.
        .target(name: "TagExplosionTestSupport", path: "Tests/Support",
                exclude: ["XRechnungRuntimeProbe.c", "inspector_fixtures.py"]),
        .testTarget(
            name: "TagExplosionCoreTests",
            dependencies: ["TagExplosionCore", "EInvoiceCore", "TagExplosionTestSupport", "tagx"],
            // Fixture-Generator liegt daneben; Tests rufen ihn bei Bedarf auf.
            exclude: ["Fixtures"]
        ),
        // Echte CLI-Regressionen prüfen ArgumentParser-Fehler und Exit-Codes.
        .testTarget(
            name: "TagxTests",
            dependencies: ["TagExplosionCore", "TagExplosionTestSupport", "tagx"]
        ),
    ] + pdfTargets,
    cxxLanguageStandard: .cxx17
)
