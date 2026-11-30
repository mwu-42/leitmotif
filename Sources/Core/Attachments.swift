import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Attachments for the PC's browser: shown as images, video or sound where a browser on Windows can
/// play them (an iPhone's HEIC photos made JPEG, a voice message's CAF made M4A), else offered as files.
enum Attachments {
    static func kind(mime: String?, uti: String?) -> String {
        let mime = mime?.lowercased() ?? ""
        if mime.hasPrefix("image/") || uti.map({ UTType($0)?.conforms(to: .image) ?? false }) == true { return "image" }
        if mime.hasPrefix("video/") || uti.map({ UTType($0)?.conforms(to: .movie) ?? false }) == true { return "video" }
        if mime.hasPrefix("audio/") || uti.map({ UTType($0)?.conforms(to: .audio) ?? false }) == true { return "audio" }
        return "file"
    }

    /// Browsers on Windows can't show these images: they go as JPEG (PNG where they may be see-through).
    static func needsImageConversion(mime: String?, uti: String?) -> Bool {
        let mime = mime?.lowercased() ?? ""
        let uti = uti?.lowercased() ?? ""
        return mime.contains("heic") || mime.contains("heif") || mime == "image/tiff" || uti == "public.heic" || uti == "public.heif" || uti == "public.tiff"
    }

    static func isCAF(mime: String?, uti: String?) -> Bool {
        uti == "com.apple.coreaudio-format" || mime?.lowercased() == "audio/x-caf"
    }

    /// An image as JPEG (or PNG when it says it's see-through, as stickers are), turned upright, no
    /// bigger than `longest`.
    static func jpeg(_ data: Data, clear seeThrough: Bool = false, longest: Int = 2048) -> (data: Data, type: String)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        // HEIC's decoder hands back an alpha channel even for an opaque photo, so only what the file
        // (or its kind) says counts.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let clear = seeThrough || properties?[kCGImagePropertyHasAlpha] as? Bool == true
        let type = clear ? UTType.png : UTType.jpeg
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (out as Data, clear ? "image/png" : "image/jpeg")
    }

    /// An image as PNG, turned upright, no bigger than `longest` (a chosen photo).
    static func png(_ data: Data, longest: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// The response for an attachment's file: as it is (the part `range` asks for, at most 8 MB of it, so
    /// a video is never read whole), or converted for the browser. `audio` converts a CAF file to M4A
    /// (the app's is `afconvert`); nil leaves it as it is.
    static func response(for file: AttachmentFile, range: String? = nil, audio: ((URL) -> Data?)? = nil) -> WebResponse {
        var response = made(for: file, range: range, audio: audio)
        // Kept by the owner's browser once it's whole (it never changes under its id after that), so a
        // chat's photos aren't fetched again each time a message comes in.
        if response.status == 200 || response.status == 206 {
            response.headers["Cache-Control"] = file.complete ? "private, max-age=604800, immutable" : "no-store"
        }
        return response
    }

    static let chunk: UInt64 = 8 << 20

    private static func made(for file: AttachmentFile, range: String?, audio: ((URL) -> Data?)?) -> WebResponse {
        let missing = WebResponse.text(404, "Not on this Mac (not downloaded yet?)")
        if needsImageConversion(mime: file.mime, uti: file.uti) {
            guard let data = try? Data(contentsOf: file.url) else { return missing }
            if let converted = jpeg(data, clear: file.mime?.contains("sequence") == true || file.uti?.contains("sequence") == true) {
                return WebResponse(status: 200, type: converted.type, body: converted.data)
            }
        }
        if isCAF(mime: file.mime, uti: file.uti), let audio, let converted = audio(file.url) {
            return WebResponse(status: 200, type: "audio/mp4", body: converted)
        }
        let type = file.mime ?? file.uti.flatMap { UTType($0)?.preferredMIMEType } ?? "application/octet-stream"
        // Only kinds a page can't run as script go out as themselves.
        let safe = ["image/", "video/", "audio/"].contains { type.hasPrefix($0) } && !type.contains("svg")
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return missing }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return missing }
        var response = WebResponse(status: 200, type: safe ? type : "application/octet-stream")
        response.headers["Accept-Ranges"] = "bytes"
        guard let range else {
            try? handle.seek(toOffset: 0)
            response.body = (try? handle.readToEnd()) ?? Data()
            return response
        }
        guard let (start, end) = bytes(range, size: size) else {
            var refused = WebResponse.text(416, "Not in the file")
            refused.headers["Content-Range"] = "bytes */\(size)"
            return refused
        }
        let last = min(end, start + chunk - 1)
        try? handle.seek(toOffset: start)
        response.body = (try? handle.read(upToCount: Int(last - start + 1))) ?? Data()
        response.status = 206
        response.headers["Content-Range"] = "bytes \(start)-\(start + UInt64(response.body.count) - 1)/\(size)"
        return response
    }

    /// "bytes=0-", "bytes=100-199" or "bytes=-500" (the last 500), as first and last byte; nil if it's
    /// none of those or outside the file.
    static func bytes(_ range: String, size: UInt64) -> (UInt64, UInt64)? {
        guard size > 0, range.hasPrefix("bytes="), !range.contains(",") else { return nil }
        let parts = range.dropFirst(6).split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = UInt64(parts[1]), suffix > 0 else { return nil }
            return (size - min(suffix, size), size - 1)
        }
        guard let start = UInt64(parts[0]), start < size else { return nil }
        let end = parts[1].isEmpty ? size - 1 : min(UInt64(parts[1]) ?? .max, size - 1)
        return end >= start ? (start, end) : nil
    }

    /// A file name safe to put in a folder: no folders of its own, nothing hidden, not too long.
    static func safeName(_ name: String) -> String {
        var cleaned = (name as NSString).lastPathComponent.filter { !"/\\:\0".contains($0) && !$0.isNewline }
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 120 { cleaned = String(cleaned.suffix(120)) }
        return cleaned.isEmpty ? "attachment" : cleaned
    }
}
