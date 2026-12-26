import Foundation

// Erzeugt GeneratedVersion.swift aus der Repo-Datei VERSION — plattformneutral
// ohne POSIX-Shell (funktioniert auf macOS, Linux und Windows identisch).
let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("Verwendung: TagxVersionGenerator <VERSION> <Ausgabe.swift>\n".utf8))
    exit(2)
}

let versionURL = URL(fileURLWithPath: arguments[1])
let outputURL = URL(fileURLWithPath: arguments[2])

do {
    let raw = try String(contentsOf: versionURL, encoding: .utf8)
    let firstLine = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
    let version = firstLine.trimmingCharacters(in: .whitespacesAndNewlines)
    let valid = !version.isEmpty && version.unicodeScalars.allSatisfy { scalar in
        (scalar >= "0" && scalar <= "9")
            || (scalar >= "A" && scalar <= "Z")
            || (scalar >= "a" && scalar <= "z")
            || scalar == "." || scalar == "+" || scalar == "-"
    }
    guard valid else {
        FileHandle.standardError.write(Data("Ungültige VERSION-Datei: '\(version)'\n".utf8))
        exit(1)
    }
    let generated = """
    enum TagxBuildInfo {
        static let version = "\(version)"
    }
    """
    try generated.write(to: outputURL, atomically: true, encoding: .utf8)
} catch {
    FileHandle.standardError.write(Data("TagxVersionGenerator fehlgeschlagen: \(error)\n".utf8))
    exit(1)
}
