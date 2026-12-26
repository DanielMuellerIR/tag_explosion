import Foundation
import ZIPFoundation

struct FourDWriteProInspector: InspectorProvider {
    static let formatID = "fourDWritePro"
    private static let xhtmlLimit = FourDWriteProXHTML.byteLimit
    private static let probeByteLimit = 64 * 1024
    private static let probeCompressedLimit = 512 * 1024

    static func recognizes(_ source: InspectorSource, matchingExtension: Bool = false) -> Bool {
        (try? InspectorZip.withArchive(source) { archive in
            let entryLimit = matchingExtension ? InspectorZip.openEntryLimit : InspectorZip.probeEntryLimit
            let compressionLimit = matchingExtension ? xhtmlLimit : probeCompressedLimit
            let entries = Array(archive.prefix(entryLimit + 1))
            guard entries.count <= entryLimit else { return false }
            return mainDocument(in: archive, entries: entries, compressedLimit: compressionLimit) != nil
        }) ?? false
    }

    func supports(_ format: DetectedFormat) -> Bool {
        format.kind == .inspector && format.subformat == Self.formatID
    }

    func open(_ source: InspectorSource, format: DetectedFormat,
              cancellation: ExternalToolRunner.Cancellation?) throws -> InspectorContents {
        if format.writeProTransport == .xhtml {
            let xhtml = try source.bytes(upTo: Self.xhtmlLimit, cancellation: cancellation)
            var result = try FourDWriteProXHTML.inspect(xhtml, cancellation: cancellation, requiresNamespace: true)
            result.pagePreview = { cancellation in
                let bytes = try source.bytes(upTo: Self.xhtmlLimit, cancellation: cancellation)
                return try FourDWriteProXHTML.pagePreview(bytes, cancellation: cancellation, requiresNamespace: true)
            }
            return result
        }
        return try InspectorZip.withArchive(source) { archive in
            let entries = try InspectorZip.verifiedEntries(in: archive, source: source, cancellation: cancellation)
            var seen = Set<String>()
            let files = try entries.filter { entry in
                if entry.type == .directory { return false }
                guard entry.type == .file, InspectorZip.safePath(entry.path),
                      seen.insert(entry.path).inserted else {
                    throw InspectorError.unsafeArchiveMember
                }
                return true
            }
            guard let entry = Self.mainDocument(in: archive, entries: files, compressedLimit: Self.xhtmlLimit) else {
                throw InspectorError.unsupportedFormat
            }
            guard entry.uncompressedSize <= Self.xhtmlLimit else { throw InspectorError.limitExceeded }
            let xhtml = try ZipContainer.data(of: entry, in: archive, maximumSize: Self.xhtmlLimit,
                                             cancellation: cancellation)
            var result = try FourDWriteProXHTML.inspect(xhtml, cancellation: cancellation)
            let mainPath = entry.path
            result.pagePreview = { cancellation in
                let bytes = try Self.memberBytes(mainPath, from: source, limit: Self.xhtmlLimit, cancellation: cancellation)
                return try FourDWriteProXHTML.pagePreview(bytes, cancellation: cancellation)
            }
            var images: [[String]] = []
            var remainingImageProbes = 32
            for file in files where file.path != entry.path {
                try cancellation?.check()
                let mime = Self.imageType(for: file.path)
                let size = Int(exactly: file.uncompressedSize) ?? Int.max
                let item = InspectorEmbeddedItem(memberID: file.path, displayName: file.path,
                                                 formatID: mime.map { String($0.dropFirst(6)) }, byteSize: size,
                                                 mimeType: mime, canDrillDown: mime != nil)
                let imageFormat = mime.map { kind in
                    DetectedFormat(kind: .image, subformat: String(kind.dropFirst(6)),
                                   detectionSource: .contentSniff, hasExtensionMismatch: false)
                }
                result.members.append(Self.member(item, from: source, format: imageFormat))
                guard let mime else { continue }
                var dimensions: (width: Int, height: Int)?
                if remainingImageProbes > 0, mime != "image/svg+xml" {
                    remainingImageProbes -= 1
                    if let prefix = try? InspectorZip.prefix(of: file, in: archive, byteLimit: 16 * 1024,
                                                              compressedLimit: 256 * 1024) {
                        dimensions = ImagePixelSize.read(from: prefix)
                    }
                }
                images.append([file.path, mime, String(size), dimensions.map { String($0.width) } ?? "",
                               dimensions.map { String($0.height) } ?? ""])
            }
            if !images.isEmpty {
                result.tables.append(InspectorTable(id: "images", title: "Bilder",
                    columns: ["Pfad", "MIME-Typ", "Größe (Byte)", "Breite (px)", "Höhe (px)"], rows: images))
            }
            return result
        }
    }

    private static func mainDocument(in archive: Archive, entries: [Entry], compressedLimit: Int) -> Entry? {
        let paths = Set(entries.map(\.path))
        guard !paths.contains("META-INF/container.xml"), !paths.contains("[Content_Types].xml"),
              !paths.contains("META-INF/manifest.xml"), !paths.contains("ComicInfo.xml") else { return nil }
        let candidates = entries.filter { entry in
            let ext = (entry.path as NSString).pathExtension.lowercased()
            return entry.type == .file && InspectorZip.safePath(entry.path) && (ext == "html" || ext == "xhtml")
        }
        let root = candidates.filter { !$0.path.contains("/") }
        let ordered = root + candidates.filter { $0.path.contains("/") }
        for candidate in ordered.prefix(4) {
            guard let prefix = try? InspectorZip.prefix(of: candidate, in: archive, byteLimit: probeByteLimit,
                                                        compressedLimit: compressedLimit),
                  FourDWriteProXHTML.hasSignature(prefix) else { continue }
            return candidate
        }
        return nil
    }

    private static func imageType(for path: String) -> String? {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": "image/jpeg"
        case "png": "image/png"
        case "webp": "image/webp"
        case "gif": "image/gif"
        case "bmp": "image/bmp"
        case "svg": "image/svg+xml"
        default: nil
        }
    }

    private static func member(_ item: InspectorEmbeddedItem, from source: InspectorSource,
                               format: DetectedFormat?) -> InspectorMember {
        InspectorMember(item: item, format: format) { limit, cancellation in
            try memberBytes(item.memberID, from: source, limit: limit, cancellation: cancellation)
        }
    }

    private static func memberBytes(_ path: String, from source: InspectorSource, limit: Int,
                                    cancellation: ExternalToolRunner.Cancellation?) throws -> Data {
        try cancellation?.check()
        return try InspectorZip.withArchive(source) { archive in
            guard let entry = archive.prefix(InspectorZip.openEntryLimit).first(where: {
                $0.path == path && $0.type == .file
            }) else { throw InspectorError.unavailableMember(path) }
            return try ZipContainer.data(of: entry, in: archive, maximumSize: limit, cancellation: cancellation)
        }
    }
}
