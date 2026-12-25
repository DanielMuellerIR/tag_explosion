#if os(macOS)
import Foundation
import TagExplosionCore
import Testing

@Suite("macOS CLIInstallation")
struct CLIInstallationTests {

    private func makeFakeBundle(at bundleURL: URL, executableCLI: Bool = true) throws {
        let macOSDir = bundleURL.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        if executableCLI {
            let cli = macOSDir.appendingPathComponent("tagx")
            try "#!/bin/sh\necho 0.55.0\n".write(to: cli, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cli.path)
        }
    }

    @Test("System-Bundle verlinkt im ersten beschreibbaren Kandidaten und bleibt idempotent")
    func systemBundleInstallsAndIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        let brewBin = root.appendingPathComponent("brew-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: brewBin, withIntermediateDirectories: true)

        let bundle = apps.appendingPathComponent("TagExplosion.app")
        try makeFakeBundle(at: bundle)

        let config = CLIInstallation.Configuration(
            bundleURL: bundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path, brewBin.path]
        )

        let first = CLIInstallation.ensureInstalled(configuration: config)
        guard case .installed(let linkPath, let cliPath) = first else {
            Issue.record("Erwartet .installed, erhalten: \(first)")
            return
        }
        #expect(linkPath == sysBin.appendingPathComponent("tagx").path)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: linkPath) == cliPath)

        // Zweiter Lauf darf keinen zweiten Link im nächsten Kandidaten anlegen.
        let second = CLIInstallation.ensureInstalled(configuration: config)
        #expect(second == first)
        #expect(!FileManager.default.fileExists(atPath: brewBin.appendingPathComponent("tagx").path))
        #expect(!FileManager.default.fileExists(atPath: home.appendingPathComponent(".local/bin/tagx").path))

        // Uninstall entfernt den eigenen Link sauber.
        let afterRemove = CLIInstallation.uninstall(configuration: config)
        if case .notInstalled = afterRemove { } else {
            Issue.record("Erwartet .notInstalled nach uninstall, erhalten: \(afterRemove)")
        }
        #expect(!FileManager.default.fileExists(atPath: linkPath))
    }

    @Test("Benutzer-Bundle in ~/Applications verlinkt ausschließlich nach ~/.local/bin")
    func userApplicationsBundleUsesOnlyUserBin() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-user-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)

        let userBundle = home.appendingPathComponent("Applications/TagExplosion.app")
        try makeFakeBundle(at: userBundle)

        let config = CLIInstallation.Configuration(
            bundleURL: userBundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        guard case .installed(let linkPath, _) = status else {
            Issue.record("Erwartet .installed, erhalten: \(status)")
            return
        }
        #expect(linkPath == home.appendingPathComponent(".local/bin/tagx").path)
        #expect(!FileManager.default.fileExists(atPath: sysBin.appendingPathComponent("tagx").path))
    }

    @Test("Fremde Datei oder fremder Symlink wird nie überschrieben oder verdeckt")
    func foreignTagxCausesConflictAndStaysUntouched() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-conflict-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        let brewBin = root.appendingPathComponent("brew-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: brewBin, withIntermediateDirectories: true)

        let bundle = apps.appendingPathComponent("TagExplosion.app")
        try makeFakeBundle(at: bundle)

        // Fremde Datei im zweiten Kandidaten darf weder angetastet noch durch Kandidat 1 verdeckt werden.
        let foreign = brewBin.appendingPathComponent("tagx")
        try "foreign-binary".write(to: foreign, atomically: true, encoding: .utf8)

        let config = CLIInstallation.Configuration(
            bundleURL: bundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path, brewBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        guard case .conflict(let existingPath, _) = status else {
            Issue.record("Erwartet .conflict, erhalten: \(status)")
            return
        }
        #expect(existingPath == foreign.path)
        #expect(try String(contentsOf: foreign, encoding: .utf8) == "foreign-binary")
        #expect(!FileManager.default.fileExists(atPath: sysBin.appendingPathComponent("tagx").path))

        // Auch uninstall darf die fremde Datei niemals entfernen.
        _ = CLIInstallation.uninstall(configuration: config)
        #expect(try String(contentsOf: foreign, encoding: .utf8) == "foreign-binary")
    }

    @Test("Symlink unter /Applications wertet privates Bundle nicht zu System-Link auf")
    func symlinkedApplicationsBundleIsRejected() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-symlink-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)

        let userBundle = home.appendingPathComponent("Applications/TagExplosion.app")
        try makeFakeBundle(at: userBundle)
        let fakeSystemLink = apps.appendingPathComponent("TagExplosion.app")
        try FileManager.default.createSymbolicLink(at: fakeSystemLink, withDestinationURL: userBundle)

        let config = CLIInstallation.Configuration(
            bundleURL: fakeSystemLink,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        if case .ineligible = status { } else {
            Issue.record("Erwartet .ineligible für Symlink-Bundle, erhalten: \(status)")
        }
        #expect(!FileManager.default.fileExists(atPath: sysBin.appendingPathComponent("tagx").path))
    }

    @Test("Fremder Symlink mit gleicher Pfad-Endung wird als Konflikt belassen und nie entfernt")
    func foreignSymlinkWithSimilarSuffixIsNeverOverwrittenOrRemoved() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-suffix-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)

        let bundle = apps.appendingPathComponent("TagExplosion.app")
        try makeFakeBundle(at: bundle)

        let decoyTarget = "/tmp/other/TagExplosion.app/Contents/MacOS/tagx"
        let link = sysBin.appendingPathComponent("tagx")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: decoyTarget)

        let config = CLIInstallation.Configuration(
            bundleURL: bundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        guard case .conflict(let existingPath, _) = status else {
            Issue.record("Erwartet .conflict, erhalten: \(status)")
            return
        }
        #expect(existingPath == link.path)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == decoyTarget)

        _ = CLIInstallation.uninstall(configuration: config)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == decoyTarget)
    }

    @Test("Build- oder Temp-Bundles richten niemals einen PATH-Link ein")
    func nonApplicationsBundleIsIneligible() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-build-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let sysBin = root.appendingPathComponent("usr-local-bin")
        let buildBundle = root.appendingPathComponent("build/macos/TagExplosion.app")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sysBin, withIntermediateDirectories: true)
        try makeFakeBundle(at: buildBundle)

        let config = CLIInstallation.Configuration(
            bundleURL: buildBundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [sysBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        if case .ineligible = status { } else {
            Issue.record("Erwartet .ineligible, erhalten: \(status)")
        }
        #expect(!FileManager.default.fileExists(atPath: sysBin.appendingPathComponent("tagx").path))
    }

    @Test("Symlink-Kandidatenordner (~/.local, ~/.local/bin, System-Kandidat) werden bei inspect, ensureInstalled und uninstall abgelehnt")
    func symlinkedCandidateDirectoriesAreRejectedConsistently() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-symlink-cand-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let realTarget = root.appendingPathComponent("real-target")
        let symlinkSysBin = root.appendingPathComponent("sys-bin-link")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: realTarget, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkSysBin, withDestinationURL: realTarget)

        // Auch ~/.local als Symlink anlegen und einen passenden Link im Ziel platzieren.
        let decoyLocal = root.appendingPathComponent("decoy-local")
        try FileManager.default.createDirectory(at: decoyLocal.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".local"), withDestinationURL: decoyLocal)

        let bundle = apps.appendingPathComponent("TagExplosion.app")
        try makeFakeBundle(at: bundle)
        let cliPath = bundle.resolvingSymlinksInPath().appendingPathComponent("Contents/MacOS/tagx").path

        // Selbst wenn im Symlink-Ziel ein passender `tagx`-Link liegt, darf inspect ihn nicht akzeptieren
        // und uninstall darf ihn nicht entfernen.
        let linkInRealTarget = realTarget.appendingPathComponent("tagx")
        try FileManager.default.createSymbolicLink(atPath: linkInRealTarget.path, withDestinationPath: cliPath)
        let linkInDecoyBin = decoyLocal.appendingPathComponent("bin/tagx")
        try FileManager.default.createSymbolicLink(atPath: linkInDecoyBin.path, withDestinationPath: cliPath)

        let config = CLIInstallation.Configuration(
            bundleURL: bundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [symlinkSysBin.path]
        )

        let inspected = CLIInstallation.inspect(configuration: config)
        if case .notInstalled = inspected { } else {
            Issue.record("Erwartet .notInstalled bei Symlink-Kandidaten, erhalten: \(inspected)")
        }

        let ensured = CLIInstallation.ensureInstalled(configuration: config)
        if case .failed = ensured { } else {
            Issue.record("Erwartet .failed bei lauter Symlink-Kandidaten, erhalten: \(ensured)")
        }

        _ = CLIInstallation.uninstall(configuration: config)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: linkInRealTarget.path)) == cliPath)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: linkInDecoyBin.path)) == cliPath)
    }

    @Test("Weltbeschreibbares Zielverzeichnis wird auch mit Sticky-Bit als Link-Ziel abgelehnt")
    func stickyWorldWritableCandidateDirectoryIsRejected() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cli-sticky-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let apps = root.appendingPathComponent("Applications")
        let home = root.appendingPathComponent("Home")
        let stickyBin = root.appendingPathComponent("sticky-bin")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stickyBin, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o1777], ofItemAtPath: stickyBin.path)

        let bundle = apps.appendingPathComponent("TagExplosion.app")
        try makeFakeBundle(at: bundle)

        let config = CLIInstallation.Configuration(
            bundleURL: bundle,
            bundleIdentifier: CLIInstallation.expectedBundleIdentifier,
            homeDirectory: home,
            systemApplicationsDirectory: apps,
            systemCandidateDirectories: [stickyBin.path]
        )

        let status = CLIInstallation.ensureInstalled(configuration: config)
        guard case .installed(let linkPath, _) = status else {
            Issue.record("Erwartet Rückfall auf ~/.local/bin, erhalten: \(status)")
            return
        }
        #expect(linkPath == home.appendingPathComponent(".local/bin/tagx").path)
        #expect(!FileManager.default.fileExists(atPath: stickyBin.appendingPathComponent("tagx").path))
    }
}
#endif
