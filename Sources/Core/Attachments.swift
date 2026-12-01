import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Attachments: what kind each is, and file names and pictures made safe and small. (How they're served
/// to the PC's browser is in Sources/PC/AttachmentsWeb.swift.)
enum Attachments {
    static func kind(mime: String?, uti: String?) -> String {
        let mime = mime?.lowercased() ?? "", type = uti.flatMap { UTType($0) }
        if mime.hasPrefix("image/") || type?.conforms(to: .image) == true { return "image" }
        if mime.hasPrefix("video/") || type?.conforms(to: .movie) == true { return "video" }
        if mime.hasPrefix("audio/") || type?.conforms(to: .audio) == true { return "audio" }
        return "file"
    }

    /// An image's picture, turned upright, no bigger than `longest`.
    static func upright(_ source: CGImageSource, longest: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                        kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary)
    }

    /// An image as PNG, turned upright, no bigger than `longest` (a chosen photo).
    static func png(_ data: Data, longest: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = upright(source, longest: longest) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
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
