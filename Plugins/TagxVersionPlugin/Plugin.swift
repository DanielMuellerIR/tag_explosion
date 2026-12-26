import Foundation
import PackagePlugin

/// Bettet die semver-Version aus der Repo-Datei `VERSION` direkt ins `tagx`-Binary ein.
/// So meldet `tagx --version` auch hinter Symlinks oder im AppImage nie „dev“.
@main
struct TagxVersionPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let versionFile = context.package.directoryURL.appending(path: "VERSION")
        let outputFile = context.pluginWorkDirectoryURL.appending(path: "GeneratedVersion.swift")
        let generator = try context.tool(named: "TagxVersionGenerator")
        return [
            .buildCommand(
                displayName: "Generate TagxBuildInfo.version from VERSION",
                executable: generator.url,
                arguments: [versionFile.path, outputFile.path],
                inputFiles: [versionFile],
                outputFiles: [outputFile]
            )
        ]
    }
}
