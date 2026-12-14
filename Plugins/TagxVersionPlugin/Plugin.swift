import Foundation
import PackagePlugin

/// Bettet die semver-Version aus der Repo-Datei `VERSION` direkt ins `tagx`-Binary ein.
/// So meldet `tagx --version` auch hinter Symlinks oder im AppImage nie „dev“.
@main
struct TagxVersionPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let versionFile = context.package.directoryURL.appending(path: "VERSION")
        let outputFile = context.pluginWorkDirectoryURL.appending(path: "GeneratedVersion.swift")
        // Kein $(...) in buildCommand-Argumenten: SwiftBuild interpretiert $(...)
        // als Build-Setting-Platzhalter und ersetzt es durch den leeren String.
        let script = #"""
        version=""
        read -r version < "$1" || [ -n "$version" ]
        case "$version" in
            ""|*[!0-9A-Za-z.+-]*)
                echo "Ungültige VERSION-Datei: '$version'" >&2
                exit 1
                ;;
        esac
        printf 'enum TagxBuildInfo {\n    static let version = "%s"\n}\n' "$version" > "$2"
        """#
        return [
            .buildCommand(
                displayName: "Generate TagxBuildInfo.version from VERSION",
                executable: URL(fileURLWithPath: "/bin/sh"),
                arguments: ["-eu", "-c", script, "tagx-version", versionFile.path, outputFile.path],
                inputFiles: [versionFile],
                outputFiles: [outputFile]
            )
        ]
    }
}
