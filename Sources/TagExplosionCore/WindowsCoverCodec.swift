#if os(Windows)
import Foundation

/// Cover-Umwandlung unter Windows: bevorzugt die eingebaute Windows Imaging
/// Component (WIC, null Drittabhängigkeiten), fällt bei fehlendem System-Codec
/// (etwa WebP ohne Store-Erweiterung) optional auf ein getrennt installiertes
/// `magick.exe` (ImageMagick) zurück.
enum WindowsCoverCodec {
    static var magickExecutable: String? {
        try? ExternalToolRunner.locateTool(
            candidates: ExternalToolRunner.windowsToolCandidates("magick"),
            name: "ImageMagick"
        )
    }

    static func convert(
        _ data: Data,
        maxPixelSize: Int?,
        format: CoverTools.OutputFormat,
        quality: Double,
        cancellation: ExternalToolRunner.Cancellation? = nil
    ) throws -> Data {
        try cancellation?.check()
        guard data.count <= 64 * 1024 * 1024,
              maxPixelSize.map({ $0 > 0 && $0 <= 32768 }) ?? true,
              quality.isFinite else {
            throw CoverToolError.unsupportedImage
        }
        do {
            return try WindowsPlatform.wicConvert(
                data,
                maxPixelSize: maxPixelSize,
                format: format,
                jpegQuality: quality
            )
        } catch CoverToolError.unsupportedImage {
            // Bewusste Sicherheitsablehnung (z. B. übergroße Dimensionen) darf
            // niemals durch den ImageMagick-Fallback umgangen werden.
            throw CoverToolError.unsupportedImage
        } catch let wicError {
            guard let magick = magickExecutable else {
                throw wicError
            }
            return try convertWithMagick(
                executable: magick,
                data: data,
                maxPixelSize: maxPixelSize,
                format: format,
                quality: quality,
                cancellation: cancellation
            )
        }
    }

    private static func convertWithMagick(
        executable: String,
        data: Data,
        maxPixelSize: Int?,
        format: CoverTools.OutputFormat,
        quality: Double,
        cancellation: ExternalToolRunner.Cancellation?
    ) throws -> Data {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tagx-cover-\(UUID().uuidString)", isDirectory: true)
        let created = try WindowsPlatform.createExclusiveDirectory(at: directory, restrictToOwner: true)
        guard created == .created else {
            throw CoverToolError.conversionFailed(reason: "cannot create temporary cover workspace")
        }
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source")
        try data.write(to: source)
        let nativeSource = WindowsPlatform.nativePath(from: source.path)
        var arguments = [
            "-limit", "width", "32768",
            "-limit", "height", "32768",
            "-limit", "area", "100MP",
            "-limit", "memory", "256MiB",
            "-limit", "map", "256MiB",
            "-limit", "disk", "256MiB",
            "-limit", "thread", "2",
            nativeSource + "[0]",
            "-auto-orient",
        ]
        if let maxPixelSize {
            arguments += ["-thumbnail", "\(maxPixelSize)x\(maxPixelSize)>"]
        }
        if format == .jpeg {
            arguments += ["-background", "white", "-alpha", "remove", "-alpha", "off"]
        }
        arguments += [
            "-colorspace", "sRGB",
            "-strip",
            "-quality", String(Int(min(max(quality, 0), 1) * 100)),
            format.rawValue + ":-",
        ]
        var environment = ExternalToolRunner.utf8Environment()
        environment["MAGICK_TEMPORARY_PATH"] = WindowsPlatform.nativePath(from: directory.path)
        return try ExternalToolRunner.run(
            executable,
            arguments,
            processTimeout: 30,
            outputLimit: 64 * 1024 * 1024,
            environment: environment,
            cancellation: cancellation
        )
    }
}
#endif
