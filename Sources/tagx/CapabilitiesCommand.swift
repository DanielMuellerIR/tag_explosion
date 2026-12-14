// tagx capabilities — maschinenlesbare Selbstbeschreibung für KI-Agenten und Skripte.
// Bewusst nebenwirkungsfrei: kein Netz, kein Schlüsselbund, kein Java-Start, keine Dateischreibzugriffe.
import ArgumentParser
import Foundation
import TagExplosionCore

struct Capabilities: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "capabilities",
        abstract: "Describe version, commands, exit codes, formats, validators and available tools (for scripts and AI agents)."
    )

    @Flag(name: .long, help: "Output as deterministic JSON") var json = false

    struct Report: Codable {
        var schemaVersion: Int = 1
        var version: String
        var platform: String
        var architecture: String
        var installation: InstallationInfo
        var validators: ValidatorCapabilities
        var externalTools: [ExternalToolStatus]
        var environmentVariables: [EnvironmentVariableSpec]
        var exitCodes: [String: String]
        var formats: FormatCapabilities
        var commands: [CommandSpec]
    }

    struct InstallationInfo: Codable {
        var origin: CLIRuntime.InstallOrigin
        var hasBundledResources: Bool
    }

    struct ValidatorCapabilities: Codable {
        var kositAvailable: Bool
        var kositSource: CLIRuntime.ValidatorSource
        var pdfAvailable: Bool
        var pdfSource: CLIRuntime.ValidatorSource
        var supportedValidationStandards: [String]
    }

    struct ExternalToolStatus: Codable {
        var name: String
        var available: Bool
        var source: String
        var purpose: String
    }

    struct EnvironmentVariableSpec: Codable {
        var name: String
        var purpose: String
        var secret: Bool
    }

    struct FormatCapabilities: Codable {
        var audio: [String]
        var audioTrackerLimitedKeys: [String]
        var audioDisplayOnly: [String]
        var video: [String]
        var image: [String]
        var imageSidecarOnly: [String]
        var ebook: [String]
        var document: [String]
        var playlist: [String]
        var sidecar: [String]
        var invoiceReadOnly: [String]
        var inspectorOnly: [String]
    }

    struct CommandSpec: Codable {
        var path: [String]
        var abstract: String
        var json: Bool
        var mutates: Bool
        var writesByDefault: Bool
        var previewFlag: String?
        var applyFlag: String?
        var backupBehavior: String
        var supportsStdin: Bool
        var requiresOnlineOptIn: Bool
        var exitCodes: [String: String]
    }

    func run() throws {
        let report = Self.buildReport()
        if json {
            try printJSON(report)
            return
        }
        print("tagx \(report.version) (\(report.platform)/\(report.architecture), \(report.installation.origin.rawValue))")
        print("Bundled validators: KoSIT=\(report.validators.kositAvailable ? "yes (\(report.validators.kositSource.rawValue))" : "no"), "
              + "PDF=\(report.validators.pdfAvailable ? "yes (\(report.validators.pdfSource.rawValue))" : "no")")
        print("External tools:")
        for tool in report.externalTools {
            print("  \(tool.name): \(tool.available ? "available (\(tool.source))" : "missing") — \(tool.purpose)")
        }
        print("Commands: \(report.commands.count) executable path(s), all support --json")
        print("Use `tagx capabilities --json` for the complete machine-readable contract.")
    }

    static func buildReport(environment: [String: String] = ProcessInfo.processInfo.environment) -> Report {
        let kositStatus: (available: Bool, source: CLIRuntime.ValidatorSource)
        let pdfStatus: (available: Bool, source: CLIRuntime.ValidatorSource)
        if let resolved = try? CLIRuntime.resolveValidatorBundles(
            bundleOption: nil, pdfBundleOption: nil, includePDF: true, environment: environment
        ) {
            kositStatus = (CLIRuntime.hasCompleteKoSITBundle(resolved.kosit), resolved.kositSource)
            if let pdfURL = resolved.pdf {
                pdfStatus = (CLIRuntime.hasCompletePDFBundle(pdfURL), resolved.pdfSource)
            } else {
                pdfStatus = (false, .unavailable)
            }
        } else {
            kositStatus = (false, .unavailable)
            pdfStatus = (false, .unavailable)
        }

        let tools = detectExternalTools()
        let sidecarOnly = MediaFormats.rawImage.union(MediaFormats.imageEmbeddedReadOnly).sorted()
        let formats = FormatCapabilities(
            audio: MediaFormats.audio.sorted(),
            audioTrackerLimitedKeys: MediaFormats.tracker.sorted(),
            audioDisplayOnly: MediaFormats.displayOnly.sorted(),
            video: MediaFormats.video.sorted(),
            image: MediaFormats.image.sorted(),
            imageSidecarOnly: sidecarOnly,
            ebook: MediaFormats.ebook.sorted(),
            document: MediaFormats.document.sorted(),
            playlist: MediaFormats.playlist.sorted(),
            sidecar: MediaFormats.sidecar.sorted(),
            invoiceReadOnly: MediaFormats.invoice.sorted(),
            inspectorOnly: ["4wp", "bamdoc", "wwwoerter"]
        )

        return Report(
            version: CLIRuntime.version,
            platform: CLIRuntime.platformName,
            architecture: CLIRuntime.architectureName,
            installation: InstallationInfo(
                origin: CLIRuntime.installOrigin,
                hasBundledResources: CLIRuntime.bundledResourcesURL != nil
            ),
            validators: ValidatorCapabilities(
                kositAvailable: kositStatus.available,
                kositSource: kositStatus.source,
                pdfAvailable: pdfStatus.available,
                pdfSource: pdfStatus.source,
                supportedValidationStandards: [
                    "XRechnung (CII & UBL)",
                    "ZUGFeRD / Factur-X (Minimum, Basic WL, Basic, EN 16931, Extended)",
                    "PDF/A-3 & attachment embedding (veraPDF via validate-invoice)",
                ]
            ),
            externalTools: tools,
            environmentVariables: [
                .init(name: "TAGX_NO_BACKUP", purpose: "Set to 1 or true to disable trash safety copies before writes.", secret: false),
                .init(name: "TAGX_MEDIAINFO", purpose: "Absolute path override for the mediainfo executable.", secret: false),
                .init(name: "TAGX_VALIDATOR_BUNDLE", purpose: "Directory override for the KoSIT validator bundle.", secret: false),
                .init(name: "TAGX_PDF_VALIDATOR_BUNDLE", purpose: "Directory override for the veraPDF validator bundle.", secret: false),
                .init(name: "TAGX_ONLINE", purpose: "Set to 1, true, or yes to authorize network requests in `tagx lookup`.", secret: false),
                .init(name: "TAGX_DISCOGS_TOKEN", purpose: "Optional Discogs API token for `tagx lookup --source discogs`.", secret: true),
                .init(name: "TAGX_ACOUSTID_KEY", purpose: "AcoustID client key for `tagx lookup --source acoustid`.", secret: true),
            ],
            exitCodes: [
                "0": "Success (including unchanged no-ops or informational warnings)",
                "1": "Runtime, IO, external tool, incomplete batch/import, or validation engine error",
                "2": "Rename conflict or unmatched parse pattern",
                "3": "Validation failed or strict check found issues",
                "4": "Unsupported invoice profile or `check --fail-on` threshold reached",
                "5": "No lookup matches found or partial invoice validation (XML only without PDF check)",
                "6": "Invoice source file changed during validation (stale input)",
                "64": "Usage, argument parsing, or invalid rule/input file error",
                "124": "Invoice validation process timed out",
                "130": "Invoice validation interrupted by SIGINT/SIGTERM",
            ],
            formats: formats,
            commands: commandCatalog()
        )
    }

    private static func detectExternalTools() -> [ExternalToolStatus] {
        var list: [ExternalToolStatus] = []

        if let resolved = try? MediaInfoReader.resolveExecutable() {
            list.append(.init(name: "mediainfo", available: true, source: resolved.source.rawValue,
                              purpose: "Technical stream reports (`info`, `inspect`)"))
        } else {
            list.append(.init(name: "mediainfo", available: false, source: "unavailable",
                              purpose: "Technical stream reports (`info`, `inspect`)"))
        }

        let exifAvailable = (try? ExifTool.locateExecutable()) != nil
        list.append(.init(name: "exiftool", available: exifAvailable, source: exifAvailable ? "auto" : "unavailable",
                          purpose: "Image EXIF/IPTC/XMP, camera RAW, and PDF metadata"))

        let calibreAvailable = (try? ExternalToolRunner.locateTool(
            candidates: ["ebook-meta", "/Applications/calibre.app/Contents/MacOS/ebook-meta",
                         "/opt/homebrew/bin/ebook-meta", "/usr/local/bin/ebook-meta", "/usr/bin/ebook-meta"],
            name: "ebook-meta")) != nil
        list.append(.init(name: "ebook-meta", available: calibreAvailable, source: calibreAvailable ? "auto" : "unavailable",
                          purpose: "Optional Calibre CLI for mobi, azw3 and fb2 e-books"))

        let fpcalcAvailable = (try? Fpcalc.locateExecutable()) != nil
        list.append(.init(name: "fpcalc", available: fpcalcAvailable, source: fpcalcAvailable ? "auto" : "unavailable",
                          purpose: "Optional Chromaprint audio fingerprinting (`lookup --source acoustid`)"))

        #if os(Linux)
        let magickAvailable = (try? ExternalToolRunner.locateTool(
            candidates: ["magick", "convert", "/usr/bin/magick", "/usr/bin/convert"],
            name: "magick")) != nil
        list.append(.init(name: "imagemagick", available: magickAvailable, source: magickAvailable ? "auto" : "unavailable",
                          purpose: "Cover decoding and conversion on Linux (`cover`)"))
        #endif

        return list
    }

    /// Vollständiger Befehlskatalog aller ausführbaren Pfade — wird im Unit-Test
    /// gegen `Tagx.configuration` geprüft, damit kein Befehl veraltet oder fehlt.
    static func commandCatalog() -> [CommandSpec] {
        let standardExits = ["0": "Success", "1": "Runtime or IO error", "64": "Invalid arguments or input"]
        func read(_ path: [String], _ abstract: String, exits: [String: String] = standardExits) -> CommandSpec {
            CommandSpec(path: path, abstract: abstract, json: true, mutates: false, writesByDefault: false,
                        previewFlag: nil, applyFlag: nil, backupBehavior: "none",
                        supportsStdin: false, requiresOnlineOptIn: false, exitCodes: exits)
        }
        func write(_ path: [String], _ abstract: String, preview: String? = nil,
                   backup: String = "trash-by-default", stdin: Bool = false,
                   exits: [String: String] = standardExits) -> CommandSpec {
            CommandSpec(path: path, abstract: abstract, json: true, mutates: true, writesByDefault: true,
                        previewFlag: preview, applyFlag: nil, backupBehavior: backup,
                        supportsStdin: stdin, requiresOnlineOptIn: false, exitCodes: exits)
        }
        func dryRunByDefault(_ path: [String], _ abstract: String, online: Bool = false,
                             backup: String = "trash-by-default",
                             exits: [String: String] = standardExits) -> CommandSpec {
            CommandSpec(path: path, abstract: abstract, json: true, mutates: true, writesByDefault: false,
                        previewFlag: nil, applyFlag: "--apply", backupBehavior: backup,
                        supportsStdin: false, requiresOnlineOptIn: online, exitCodes: exits)
        }

        return [
            read(["capabilities"], "Describe CLI version, commands, exit codes, formats, validators and external tools."),
            read(["show"], "Show audio tags, cover art metadata, chapters and audio properties."),
            read(["inspect"], "Universal read-only inspector for media, documents, invoices, archives, 4DWP, BAM and nested items."),
            write(["set"], "Set or delete audio tag fields (empty value deletes; supports --dry-run).", preview: "--dry-run"),
            read(["info"], "Show full MediaInfo technical report."),

            read(["cover", "info"], "Analyze embedded covers and check dimensions, format and color space.",
                 exits: standardExits.merging(["3": "Strict check failed (missing cover or cover issues)"]) { _, new in new }),
            write(["cover", "set"], "Embed cover art into an audio file."),
            write(["cover", "remove"], "Remove all embedded cover art from an audio file."),
            write(["cover", "export"], "Export embedded cover art to files without overwriting.", backup: "none"),
            write(["cover", "convert"], "Resize, re-encode or strip metadata from embedded cover art."),
            write(["cover", "from-folder"], "Embed folder.jpg/cover.jpg/front.jpg into files."),
            write(["cover", "to-folder"], "Export embedded cover art as folder.jpg/png beside the file.", backup: "trash-if-overwriting"),

            read(["chapters", "show"], "List chapters (MP3, MP4/M4A/M4B, Matroska)."),
            write(["chapters", "set"], "Replace all chapters from JSON/text file or piped stdin (--from -).", stdin: true),
            write(["chapters", "clear"], "Remove all chapters."),

            read(["lyrics", "show"], "Show plain and synchronized lyrics (USLT/SYLT or .lrc sidecar)."),
            write(["lyrics", "set"], "Set plain or synchronized lyrics from file, --text or piped stdin (--from -).", stdin: true),
            write(["lyrics", "export"], "Export lyrics to .lrc or .txt without overwriting.", backup: "none"),
            write(["lyrics", "clear"], "Remove embedded lyrics and .lrc sidecar."),

            read(["layers", "show"], "List tag layers (ID3v1, ID3v2, APE, RIFF INFO, Vorbis)."),
            write(["layers", "strip"], "Remove one or more specific tag layers."),

            read(["exif", "show"], "Show harmonized image metadata and optional raw groups."),
            write(["exif", "set"], "Set image metadata (or write to XMP sidecar; forced for camera RAW/BMP/SVG)."),

            read(["ebook", "show"], "Show e-book metadata (EPUB, PDF; mobi/azw3/fb2 via Calibre)."),
            write(["ebook", "set"], "Edit e-book metadata and optional cover."),

            read(["doc", "show"], "Show document metadata (Office, OpenDocument, CBZ, Markdown frontmatter)."),
            write(["doc", "set"], "Edit document metadata (unsupported format fields rejected)."),

            read(["invoice"], "Inspect e-invoices (ZUGFeRD/Factur-X, XRechnung, Peppol, Order-X) read-only with basic checks.",
                 exits: standardExits.merging(["3": "Strict mode failed due to basic validation warnings"]) { _, new in new }),
            read(["validate-xrechnung"], "Validate XRechnung XML locally with KoSIT (XML-only even for PDFs in --format common).",
                 exits: [
                    "0": "Passed", "1": "Tool/report error", "3": "Validation failed",
                    "4": "Unsupported profile", "5": "Partial (common format)", "6": "Stale input",
                    "64": "Invalid arguments", "124": "Timeout (common format)", "130": "Cancelled",
                 ]),
            read(["validate-invoice"], "Validate XRechnung and ZUGFeRD/Factur-X XML or PDF locally with KoSIT and veraPDF.",
                 exits: [
                    "0": "Passed", "1": "Tool/report error", "3": "Validation failed",
                    "4": "Unsupported profile", "5": "Partial validation", "6": "Stale input",
                    "64": "Invalid arguments", "124": "Timeout", "130": "Cancelled",
                 ]),

            write(["export"], "Export tags of files/folders into a JSON archive.", backup: "trash-if-overwriting"),
            write(["import"], "Restore tags from an export JSON archive (supports --dry-run).", preview: "--dry-run"),

            dryRunByDefault(["rename"], "Rename files from tag patterns (preview unless --apply).",
                            backup: "journal-update-only",
                            exits: standardExits.merging(["2": "Target collision or invalid rename"]) { _, new in new }),
            dryRunByDefault(["parse"], "Extract tags from file names via pattern (preview unless --apply).",
                            exits: standardExits.merging(["2": "Pattern did not match file name"]) { _, new in new }),
            dryRunByDefault(["apply"], "Apply ordered JSON tag rules to files/folders (preview unless --apply)."),

            read(["playlist", "show"], "Show playlist or cue sheet entries, missing files and total duration."),
            write(["playlist", "set"], "Edit playlist or cue sheet header and entry labels."),
            write(["playlist", "export"], "Write a playlist file (m3u, m3u8, pls, xspf).", backup: "trash-if-overwriting"),

            read(["cue", "show"], "Show cue sheet header, tracks, INDEX times and ISRC."),
            write(["cue", "set"], "Edit cue sheet header and track titles/performers."),
            dryRunByDefault(["cue", "apply"], "Copy cue sheet track metadata into referenced audio files (preview unless --apply)."),

            read(["nfo", "show"], "Show Kodi/Jellyfin .nfo sidecar metadata."),
            write(["nfo", "set"], "Edit Kodi/Jellyfin .nfo sidecar metadata (never writes the video)."),

            read(["subtitle", "show"], "Show .srt/.vtt cue count, span, encoding, language and WebVTT header."),
            write(["subtitle", "set"], "Edit WebVTT header title and language."),
            write(["subtitle", "shift"], "Shift all .srt/.vtt cue timestamps by an offset in seconds."),

            read(["check"], "Run album/folder consistency checks (covers, track gaps, artist/year mismatches).",
                 exits: standardExits.merging(["4": "Findings reached --fail-on threshold"]) { _, new in new }),

            read(["history", "list"], "List trash backup versions recorded for a file."),
            read(["history", "diff"], "Compare current file state against a recorded backup version."),
            dryRunByDefault(["history", "restore"], "Restore a recorded backup version (preview unless --apply)."),
            write(["history", "prune"], "Remove stale or older entries from the backup journal (never deletes trash files).", backup: "journal-only"),

            dryRunByDefault(["lookup"], "Look up releases via MusicBrainz, Discogs or AcoustID (requires TAGX_ONLINE=1; preview unless --apply).",
                            online: true,
                            exits: standardExits.merging(["5": "No matching release found"]) { _, new in new }),
        ]
    }
}
