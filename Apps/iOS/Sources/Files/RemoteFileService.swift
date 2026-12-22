import Foundation
import ImageIO
import PDFKit
import RelayCore
import UIKit

struct MobilePreviewItem: Identifiable {
    let id = UUID()
    let path: String
    let filename: String
    let size: Int64
    let content: Content
    let exportURL: URL?

    enum Content {
        case image(UIImage)
        case web(Data, isSVG: Bool)
        case pdf(PDFDocument)
        case text(String)
        case binaryFallback
    }
}

enum RemoteFileServiceError: LocalizedError {
    case remoteError(String)
    case invalidProtocolResponse
    case previewUnsupported
    case fileTooLarge
    case unsafeFilename

    var errorDescription: String? {
        switch self {
        case .remoteError(let msg): return msg
        case .invalidProtocolResponse: return "Read interrupted. Check SSH, remote Python 3 and file permissions."
        case .previewUnsupported: return "Cannot preview this file. Download to view."
        case .fileTooLarge: return "File exceeds 32 MB preview limit. Download to view."
        case .unsafeFilename: return "Filename contains unsafe characters."
        }
    }
}

/// Bridges RelayCore's RemoteFileQuery Python 3 streaming protocol over Citadel SSH
/// (and seamlessly serves DemoWorkspaceEngine in Demo Mode).
enum RemoteFileService {
    static func browse(
        host: IOSHostProfile,
        session: RelaySession,
        cwd: String,
        path: String,
        filter: String = "",
        auth: ResolvedSSHAuth?,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> RemoteFileListing {
        if host.isDemo {
            let result = DemoWorkspaceEngine.listDirectory(path)
            let filtered = result.entries.filter {
                filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
            }
            let entries = filtered.map {
                RemoteFileEntry(
                    name: $0.name,
                    kind: $0.isFolder ? "folder" : "file",
                    size: $0.size,
                    modified: $0.modified
                )
            }
            return RemoteFileListing(path: result.resolvedPath, after: "", fallback: false, entries: entries)
        }

        guard let auth else { throw RelaySSHError.missingCredentials("No credentials configured for \(host.name).") }
        let query = RemoteFileQuery(session, cwd: cwd, path: path, action: "browse", filter: filter)
        let raw = try await RelaySSHEngine.execute(
            host: host,
            auth: auth,
            command: try query.command(),
            maxOutputBytes: 4 * 1024 * 1024,
            hostKeyEvaluator: hostKeyEvaluator
        )
        let (headerData, _) = try splitHeaderAndBody(raw)
        let header = try RelayFileProtocol.parseHeader(headerData)
        if let err = header.error {
            throw RemoteFileServiceError.remoteError(mapRemoteError(err))
        }
        return try RelayFileProtocol.parseListing(headerData)
    }

    static func preview(
        host: IOSHostProfile,
        session: RelaySession,
        cwd: String,
        path: String,
        auth: ResolvedSSHAuth?,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> MobilePreviewItem {
        if host.isDemo {
            return try demoPreview(path: path)
        }

        guard let auth else { throw RelaySSHError.missingCredentials("No credentials configured for \(host.name).") }
        let query = RemoteFileQuery(session, cwd: cwd, path: path, action: "preview")
        let raw = try await RelaySSHEngine.execute(
            host: host,
            auth: auth,
            command: try query.command(),
            maxOutputBytes: Int(RelayPreviewKind.maxPreviewBytes) + 1_048_576,
            hostKeyEvaluator: hostKeyEvaluator
        )
        let (headerData, body) = try splitHeaderAndBody(raw)
        let header = try RelayFileProtocol.parseHeader(headerData)
        if let err = header.error {
            throw RemoteFileServiceError.remoteError(mapRemoteError(err))
        }
        if header.file != nil {
            throw RemoteFileServiceError.previewUnsupported
        }
        guard body.count <= Int(RelayPreviewKind.maxPreviewBytes) else {
            throw RemoteFileServiceError.fileTooLarge
        }
        let filename = (path as NSString).lastPathComponent
        let tempURL = try writeTemporaryExport(data: body, filename: filename)
        return try decodePreview(data: body, path: path, filename: filename, exportURL: tempURL)
    }

    static func download(
        host: IOSHostProfile,
        session: RelaySession,
        cwd: String,
        path: String,
        auth: ResolvedSSHAuth?,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> URL {
        if host.isDemo {
            let item = try demoPreview(path: path)
            if let url = item.exportURL { return url }
            throw RemoteFileServiceError.previewUnsupported
        }

        guard let auth else { throw RelaySSHError.missingCredentials("No credentials configured for \(host.name).") }
        let query = RemoteFileQuery(session, cwd: cwd, path: path, action: "download")
        let raw = try await RelaySSHEngine.execute(
            host: host,
            auth: auth,
            command: try query.command(),
            maxOutputBytes: 64 * 1024 * 1024,
            hostKeyEvaluator: hostKeyEvaluator
        )
        let (headerData, body) = try splitHeaderAndBody(raw)
        let header = try RelayFileProtocol.parseHeader(headerData)
        if let err = header.error {
            throw RemoteFileServiceError.remoteError(mapRemoteError(err))
        }
        let filename = RelayFileProtocol.resolvedDownloadName(
            headerName: header.name,
            queryPath: path,
            isZip: header.zip == true
        )
        guard RelayFileProtocol.safeName(filename) else {
            throw RemoteFileServiceError.unsafeFilename
        }
        return try writeTemporaryExport(data: body, filename: filename)
    }

    /// Builds an exact-length Python 3 upload command that never blocks waiting for SSH channel stdin EOF
    /// (Citadel's `TTYStdinWriter` has no half-close EOF primitive, so reading `base64ByteCount` bytes explicitly prevents deadlock).
    static func buildUploadCommand(
        remoteName: String,
        marker: String,
        rawByteCount: Int,
        base64ByteCount: Int
    ) -> String {
        let pyScript = #"""
import sys,base64
need=int(sys.argv[2])
chunks=[]
got=0
while got<need:
    c=sys.stdin.buffer.read(min(65536,need-got))
    if not c:
        break
    chunks.append(c)
    got+=len(c)
if got!=need:
    sys.exit(1)
raw=base64.b64decode(b"".join(chunks))
with open(sys.argv[1],"wb") as f:
    f.write(raw)
"""#
        return """
        set -eu
        umask 077
        dir="$HOME/.local/share/relay/uploads"
        mkdir -p "$dir"
        file="$dir/\(remoteName)"
        trap 'rm -f "$file"' EXIT
        python3 -I -c \(RelaySSHCommands.shellQuote(pyScript)) "$file" \(base64ByteCount)
        [ "$(wc -c < "$file")" -eq \(rawByteCount) ]
        trap - EXIT
        printf '\\n\(marker)%s\\n' "$file"
        """
    }

    static func upload(
        host: IOSHostProfile,
        data: Data,
        filename: String,
        auth: ResolvedSSHAuth?,
        hostKeyEvaluator: @escaping @Sendable (String, Int, String, String) async -> Bool
    ) async throws -> String {
        guard Int64(data.count) <= RelaySSHCommands.maxUploadBytes else {
            throw RemoteFileServiceError.fileTooLarge
        }
        if host.isDemo {
            let suffix = RelaySSHCommands.uploadSuffix(for: filename)
            return "/srv/demo/uploads/upload-\(UUID().uuidString.prefix(8).lowercased())\(suffix)"
        }

        guard let auth else { throw RelaySSHError.missingCredentials("No credentials configured for \(host.name).") }
        let suffix = RelaySSHCommands.uploadSuffix(for: filename)
        let token = UUID().uuidString.lowercased()
        let remoteName = "upload-\(token)\(suffix)"
        let marker = "R_UPLOAD_\(token)\t"
        let base64Data = Data(data.base64EncodedString().utf8)
        let command = buildUploadCommand(
            remoteName: remoteName,
            marker: marker,
            rawByteCount: data.count,
            base64ByteCount: base64Data.count
        )
        let output = try await RelaySSHEngine.execute(
            host: host,
            auth: auth,
            command: command,
            stdin: base64Data,
            maxOutputBytes: 1_048_576,
            timeoutSeconds: 120,
            hostKeyEvaluator: hostKeyEvaluator
        )
        return try RelaySSHCommands.parseUploadPath(
            String(decoding: output, as: UTF8.self),
            marker: marker,
            expectedName: remoteName
        )
    }

    // MARK: - Helpers

    private static func splitHeaderAndBody(_ raw: Data) throws -> (Data, Data) {
        guard let newlineIndex = raw.firstIndex(of: 0x0A) else {
            throw RemoteFileServiceError.invalidProtocolResponse
        }
        let header = raw[..<newlineIndex]
        let bodyStart = raw.index(after: newlineIndex)
        let body = bodyStart < raw.endIndex ? Data(raw[bodyStart...]) : Data()
        return (Data(header), body)
    }

    private static func mapRemoteError(_ code: String) -> String {
        switch code {
        case "missing": return "File or folder not found."
        case "denied": return "You do not have permission to read this item."
        case "large": return "File exceeds 32 MB. Download to view."
        case "cwd": return "Current folder unavailable. Enter a full path."
        case "unsupported": return "Select a regular file or folder. Symbolic links are not followed."
        default: return "Read interrupted. Check SSH, remote Python 3 and file permissions."
        }
    }

    private static func demoPreview(path: String) throws -> MobilePreviewItem {
        guard let file = DemoWorkspaceEngine.findFile(at: path), let payload = file.payload else {
            throw RemoteFileServiceError.remoteError("File or folder not found.")
        }
        let data: Data
        switch payload {
        case .text(let s): data = Data(s.utf8)
        case .html(let s): data = Data(s.utf8)
        case .svg(let s): data = Data(s.utf8)
        case .generatedChartPNG: data = DemoWorkspaceEngine.renderDemoChartPNG()
        case .generatedReportPDF: data = DemoWorkspaceEngine.renderDemoReportPDF()
        }
        let exportURL = try writeTemporaryExport(data: data, filename: file.name)
        return try decodePreview(data: data, path: file.path, filename: file.name, exportURL: exportURL)
    }

    private static func decodePreview(data: Data, path: String, filename: String, exportURL: URL) throws -> MobilePreviewItem {
        let kind = RelayPreviewKind.detect(data.prefix(4096), path: path)
        switch kind {
        case .html:
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .web(data, isSVG: false), exportURL: exportURL)
        case .svg:
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .web(data, isSVG: true), exportURL: exportURL)
        case .image:
            // Enforce Relay's 64M pixel cap before decoding image into memory!
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  RelayPreviewKind.isAllowedImageDimensions(width: width, height: height) else {
                throw RemoteFileServiceError.previewUnsupported
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: RelayPreviewKind.maxImageThumbnailPixels
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw RemoteFileServiceError.previewUnsupported
            }
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .image(UIImage(cgImage: cgImage)), exportURL: exportURL)
        case .pdf:
            guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
                throw RemoteFileServiceError.previewUnsupported
            }
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .pdf(pdf), exportURL: exportURL)
        case .text:
            guard Int64(data.count) <= RelayPreviewKind.maxTextPreviewBytes,
                  !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else {
                throw RemoteFileServiceError.previewUnsupported
            }
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .text(text), exportURL: exportURL)
        case .quick, nil:
            return MobilePreviewItem(path: path, filename: filename, size: Int64(data.count), content: .binaryFallback, exportURL: exportURL)
        }
    }

    private static func writeTemporaryExport(data: Data, filename: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("RelayDownloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = RelayFileProtocol.safeName(filename) ? filename : "relay-download"
        let url = dir.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(safe)")
        try data.write(to: url, options: .atomic)
        return url
    }
}
