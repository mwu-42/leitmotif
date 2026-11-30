import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Attachments: what kind each is, and file names and pictures made safe and small. (How they're served
/// to the PC's browser is in Sources/PC/AttachmentsWeb.swift.)
enum Attachments {
    static func kind(mime: String?, uti: String?) -> String {
        let mime = mime?.lowercased() ?? ""
        if mime.hasPrefix("image/") || uti.map({ UTType($0)?.conforms(to: .image) ?? false }) == true { return "image" }
        if mime.hasPrefix("video/") || uti.map({ UTType($0)?.conforms(to: .movie) ?? false }) == true { return "video" }
        if mime.hasPrefix("audio/") || uti.map({ UTType($0)?.conforms(to: .audio) ?? false }) == true { return "audio" }
        return "file"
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

    /// A file name safe to put in a folder: no folders of its own, nothing hidden, not too long.
    static func safeName(_ name: String) -> String {
        var cleaned = (name as NSString).lastPathComponent.filter { !"/\\:\0".contains($0) && !$0.isNewline }
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 120 { cleaned = String(cleaned.suffix(120)) }
        return cleaned.isEmpty ? "attachment" : cleaned
    }
}
