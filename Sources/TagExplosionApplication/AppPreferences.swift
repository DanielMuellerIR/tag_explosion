import Foundation
import TagExplosionCore

public struct AppPreferences {
    enum Setting: String, CaseIterable {
        case safeMode = "trashBackupBeforeSave"
        case automaticBackup = "autoBackupBeforeBatchSave"
        case imageSidecar = "writeImageSidecar"
        case id3v23 = "writeID3v23"
        case onlineServicesAllowed
        case privacyAcknowledged

        var defaultValue: Bool { self == .safeMode || self == .automaticBackup }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func enabled(_ setting: Setting) -> Bool {
        if defaults.object(forKey: setting.rawValue) == nil { return setting.defaultValue }
        return defaults.bool(forKey: setting.rawValue)
    }

    var mediaInfoExecutablePath: String {
        defaults.string(forKey: MediaInfoReader.executablePathDefaultsKey) ?? ""
    }

    func apply(settings: [(Setting, Bool)], mediaInfoExecutablePath: String?) throws {
        if let path = mediaInfoExecutablePath, !path.isEmpty {
            _ = try MediaInfoReader.locateExecutable(configuredPath: path)
        }
        guard !settings.isEmpty || mediaInfoExecutablePath != nil else { return }
        let pathKey = MediaInfoReader.executablePathDefaultsKey
        #if os(Linux) || os(Windows)
        var previous: [String: Any?] = [:]
        for (setting, _) in settings where previous[setting.rawValue] == nil {
            previous[setting.rawValue] = defaults.object(forKey: setting.rawValue)
        }
        if mediaInfoExecutablePath != nil {
            previous[pathKey] = defaults.object(forKey: pathKey)
        }
        #endif
        for (setting, enabled) in settings {
            defaults.set(enabled, forKey: setting.rawValue)
        }
        if let path = mediaInfoExecutablePath {
            defaults.set(path, forKey: pathKey)
        }
        #if os(Linux) || os(Windows)
        // Die Engine kann direkt nach dem Speichern beendet werden. Ohne
        // Synchronisierung bleiben geänderte Schlüssel eventuell nur im Speicher.
        if !defaults.synchronize() {
            for (key, value) in previous {
                if let value { defaults.set(value, forKey: key) }
                else { defaults.removeObject(forKey: key) }
            }
            _ = defaults.synchronize()
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
    }

    var onlineLookupEnabled: Bool { enabled(.onlineServicesAllowed) && enabled(.privacyAcknowledged) }
    public var preferredID3Version: ID3Version { enabled(.id3v23) ? .v23 : .v24 }
}
