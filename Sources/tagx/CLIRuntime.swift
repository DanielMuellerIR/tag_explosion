// Laufzeit-, Ressourcen- und Eingabehelfer für die ausgelieferte `tagx`-CLI.
import ArgumentParser
import Foundation
import TagExplosionCore
#if canImport(Darwin)
import Darwin
import MachO
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
import ucrt
#endif

enum CLIRuntime {
    static let validatorBundleEnvironmentKey = "TAGX_VALIDATOR_BUNDLE"
    static let pdfValidatorBundleEnvironmentKey = "TAGX_PDF_VALIDATOR_BUNDLE"
    static let maxStdinBytes = 4 * 1024 * 1024

    enum InstallOrigin: String, Codable, Sendable {
        case appBundle = "app-bundle"
        case appImage = "appimage"
        case standalone
    }

    enum ValidatorSource: String, Codable, Sendable {
        case option
        case environment
        case bundled
        case sibling
        case unavailable
    }

    /// Eingebettete Release-Version aus `VERSION` (über `TagxVersionPlugin`).
    static var version: String { TagxBuildInfo.version }

    static var platformName: String {
        #if os(macOS)
        return "macos"
        #elseif os(Linux)
        return "linux"
        #elseif os(Windows)
        return "windows"
        #else
        return "unknown"
        #endif
    }

    static var architectureName: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    /// Kanonischer Pfad des laufenden `tagx`-Binaries — zuverlässig auch hinter
    /// mehrstufigen Symlinks oder im Linux-AppImage.
    static var executableURL: URL {
        #if os(macOS)
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        if size > 0 {
            var buffer = [CChar](repeating: 0, count: Int(size))
            if _NSGetExecutablePath(&buffer, &size) == 0 {
                let raw = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                return canonicalURL(raw)
            }
        }
        #elseif os(Linux)
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = readlink("/proc/self/exe", &buffer, buffer.count - 1)
        if length > 0 {
            buffer[length] = 0
            let raw = String(decoding: buffer.prefix(length).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return canonicalURL(raw)
        }
        #elseif os(Windows)
        if let raw = WindowsPlatform.executablePath() {
            return URL(fileURLWithPath: raw).standardizedFileURL
        }
        #endif
        return canonicalURL(CommandLine.arguments[0])
    }

    private static func canonicalURL(_ path: String) -> URL {
        #if os(Windows)
        return URL(fileURLWithPath: path).standardizedFileURL
        #else
        if let resolved = realpath(path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved))
        }
        return URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        #endif
    }

    /// Ressourcenverzeichnis ausschließlich relativ zur bekannten Paketstruktur,
    /// niemals aus dem Arbeitsverzeichnis oder ungeprüften Elternordnern.
    static var bundledResourcesURL: URL? {
        let binDir = executableURL.deletingLastPathComponent()
        let parent = binDir.deletingLastPathComponent()
        let fm = FileManager.default
        #if os(macOS)
        let plist = parent.appendingPathComponent("Info.plist")
        let resources = parent.appendingPathComponent("Resources")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: plist.path),
           fm.fileExists(atPath: resources.path, isDirectory: &isDir), isDir.boolValue {
            return resources
        }
        return nil
        #elseif os(Windows)
        // Windows-Installationslayout (docs/windows/packaging.md):
        // versions\<version>\tagx.exe liegt direkt neben validators\xrechnung und validators\pdf.
        let validators = binDir.appendingPathComponent("validators")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: validators.path, isDirectory: &isDir), isDir.boolValue {
            return validators
        }
        return nil
        #else
        let resources = parent.appendingPathComponent("share/tag-explosion")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: resources.path, isDirectory: &isDir), isDir.boolValue {
            return resources
        }
        return nil
        #endif
    }

    static var installOrigin: InstallOrigin {
        guard bundledResourcesURL != nil else { return .standalone }
        #if os(macOS)
        return .appBundle
        #else
        if ProcessInfo.processInfo.environment["APPIMAGE"] != nil {
            return .appImage
        }
        return .appBundle
        #endif
    }

    static var bundledKoSITValidatorURL: URL? {
        guard let resources = bundledResourcesURL else { return nil }
        #if os(Windows)
        let names = ["xrechnung", "XRechnungValidator"]
        #else
        let names = ["XRechnungValidator"]
        #endif
        for name in names {
            let candidate = resources.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
        }
        return nil
    }

    static var bundledPDFValidatorURL: URL? {
        guard let resources = bundledResourcesURL else { return nil }
        #if os(Windows)
        let names = ["pdf", "PDFValidator"]
        #else
        let names = ["PDFValidator"]
        #endif
        for name in names {
            let candidate = resources.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                return candidate
            }
        }
        return nil
    }

    /// Löst KoSIT- und optional veraPDF-Validatorenbündel nach fester Priorität auf:
    /// explizite Option > Umgebungsvariable > mitgeliefertes Bundle.
    /// Ein ungültiger expliziter Pfad fällt nie still auf das mitgelieferte Paket zurück.
    static func resolveValidatorBundles(
        bundleOption: String?,
        pdfBundleOption: String?,
        includePDF: Bool,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> (kosit: URL, kositSource: ValidatorSource, pdf: URL?, pdfSource: ValidatorSource) {
        let kositURL: URL
        let kositSource: ValidatorSource
        if let bundleOption {
            let trimmed = bundleOption.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ValidationError("--bundle must not be empty.")
            }
            kositURL = URL(fileURLWithPath: trimmed)
            kositSource = .option
        } else if let env = environment[validatorBundleEnvironmentKey], !env.isEmpty {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ValidationError("\(validatorBundleEnvironmentKey) must not be empty.")
            }
            kositURL = URL(fileURLWithPath: trimmed)
            kositSource = .environment
        } else if let bundled = bundledKoSITValidatorURL {
            kositURL = bundled
            kositSource = .bundled
        } else {
            throw ValidationError(
                "No KoSIT validator bundle found. Pass --bundle <dir>, set \(validatorBundleEnvironmentKey), "
                    + "or run tagx from an installed Tag Explosion package."
            )
        }

        guard includePDF else {
            return (kositURL, kositSource, nil, .unavailable)
        }

        if let pdfBundleOption {
            let trimmed = pdfBundleOption.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ValidationError("--pdf-bundle must not be empty.")
            }
            return (kositURL, kositSource, URL(fileURLWithPath: trimmed), .option)
        }
        if let envPDF = environment[pdfValidatorBundleEnvironmentKey], !envPDF.isEmpty {
            let trimmed = envPDF.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw ValidationError("\(pdfValidatorBundleEnvironmentKey) must not be empty.")
            }
            return (kositURL, kositSource, URL(fileURLWithPath: trimmed), .environment)
        }
        if kositSource == .bundled {
            guard let bundledPDF = bundledPDFValidatorURL else {
                return (kositURL, kositSource, nil, .unavailable)
            }
            return (kositURL, kositSource, bundledPDF, .bundled)
        }
        #if os(Windows)
        let siblingNames = ["pdf", "PDFValidator"]
        #else
        let siblingNames = ["PDFValidator"]
        #endif
        for siblingName in siblingNames {
            let sibling = kositURL.deletingLastPathComponent().appendingPathComponent(siblingName)
            var siblingIsDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: sibling.path, isDirectory: &siblingIsDir), siblingIsDir.boolValue {
                return (kositURL, kositSource, sibling, .sibling)
            }
        }
        return (kositURL, kositSource, nil, .unavailable)
    }

    static func hasCompleteKoSITBundle(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        let jar = url.appendingPathComponent("validator.jar").path
        let lock = url.appendingPathComponent("legal/components.lock.json").path
        let config = url.appendingPathComponent("configuration").path
        var configIsDir: ObjCBool = false
        return fm.fileExists(atPath: jar)
            && fm.fileExists(atPath: lock)
            && fm.fileExists(atPath: config, isDirectory: &configIsDir) && configIsDir.boolValue
    }

    static func hasCompletePDFBundle(_ url: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
        let jar = url.appendingPathComponent("validator.jar").path
        let lock = url.appendingPathComponent("legal/components.lock.json").path
        return fm.fileExists(atPath: jar) && fm.fileExists(atPath: lock)
    }

    /// Liest begrenztes UTF-8 von stdin. Interaktive Terminals werden sofort
    /// abgelehnt; bei offenen Pipes greift das Limit unmittelbar ab Byte `maxBytes + 1`.
    static func readBoundedStdin(maxBytes: Int = maxStdinBytes) throws -> Data {
        #if os(Windows)
        if _isatty(0) != 0 {
            throw ValidationError("Refusing to read from an interactive terminal; pipe input or pass a file path.")
        }
        _ = _setmode(0, _O_BINARY)
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remainingPlusOne = (maxBytes - collected.count) + 1
            let requestSize = UInt32(min(buffer.count, remainingPlusOne))
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                while true {
                    let result = _read(0, raw.baseAddress!, requestSize)
                    if result < 0 && errno == EINTR { continue }
                    return Int(result)
                }
            }
            if count < 0 {
                let reason = String(cString: strerror(errno))
                throw ValidationError("Failed to read stdin: \(reason)")
            }
            if count == 0 { break }
            if collected.count + count > maxBytes {
                throw ValidationError("stdin input exceeds maximum allowed size (\(maxBytes) bytes).")
            }
            collected.append(contentsOf: buffer.prefix(count))
        }
        return collected
        #else
        if isatty(STDIN_FILENO) != 0 {
            throw ValidationError("Refusing to read from an interactive terminal; pipe input or pass a file path.")
        }
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let remainingPlusOne = (maxBytes - collected.count) + 1
            let requestSize = min(buffer.count, remainingPlusOne)
            let count = buffer.withUnsafeMutableBytes { raw -> ssize_t in
                while true {
                    let result = read(STDIN_FILENO, raw.baseAddress!, requestSize)
                    if result < 0 && errno == EINTR { continue }
                    return result
                }
            }
            if count < 0 {
                let reason = String(cString: strerror(errno))
                throw ValidationError("Failed to read stdin: \(reason)")
            }
            if count == 0 { break }
            if collected.count + count > maxBytes {
                throw ValidationError("stdin input exceeds maximum allowed size (\(maxBytes) bytes).")
            }
            collected.append(contentsOf: buffer.prefix(count))
        }
        return collected
        #endif
    }
}
