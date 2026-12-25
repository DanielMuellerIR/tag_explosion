// Einheitliches JSON-Ergebnismodell für Schreib- und Exportbefehle der CLI.
// Bestehende Lese-/Plan-JSON-Formate bleiben unverändert kompatibel.
import ArgumentParser
import Foundation
import TagExplosionCore

struct CLIWriteItem: Codable, Equatable {
    var file: String
    var target: String?
    var status: String
    var changedKeys: [String]?
    var backupCreated: Bool?
    var details: [String: String]?
    var error: String?
}

struct CLIWriteReport: Codable, Equatable {
    var schemaVersion: Int = 1
    var command: String
    var dryRun: Bool
    var results: [CLIWriteItem]
    var warnings: [String] = []
}

/// Beobachtet, ob `TrashBackup.shared` während eines Vorgangs tatsächlich eine
/// Sicherungskopie angelegt hat (nicht nur, ob die Option aktiviert war).
struct CLIBackupTracker {
    private let before: Int

    init() {
        self.before = TrashBackup.shared.backupCount
    }

    var created: Bool {
        TrashBackup.shared.backupCount > before
    }
}

/// ArgumentParsers `ValidationError` trägt seinen Text in `message`;
/// `localizedDescription` wäre dort nur ein generischer NSError-Text.
func describeCLIError(_ error: Error) -> String {
    if let validation = error as? ValidationError { return validation.message }
    return error.localizedDescription
}
