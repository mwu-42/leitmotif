import Foundation

/// A message's text from its `attributedBody`: since macOS 13 most text is there, not in `text`. The
/// blob is an `NSAttributedString` archived with `NSArchiver` (a "typedstream"). `NSUnarchiver` can
/// read it, but on a damaged blob it raises an Objective-C exception, which Swift can't catch and
/// which would take the app down; so this reads just the string, by hand, and gives nil when unsure.
///
/// The layout (checked against `NSArchiver`'s own output in the tests): the class name `NSString`,
/// its version, a back-reference, then `0x84 0x01 '+'` and the string's length (one byte; `0x81`
/// and a little-endian UInt16; or `0x82` and a UInt32), then that many bytes of UTF-8.
enum TypedStream {
    static func text(_ blob: Data) -> String? {
        let bytes = [UInt8](blob)
        let header = Array("streamtyped".utf8)
        guard bytes.count > 16, Array(bytes[2..<13]) == header else { return nil }
        let marker = Array("NSString".utf8)
        guard let found = find(marker, in: bytes) else { return nil }
        var at = found + marker.count
        // The '+' (a C string with its length) comes within a few bytes.
        let limit = min(bytes.count, at + 8)
        while at < limit, bytes[at] != 0x2B { at += 1 }
        guard at < limit else { return nil }
        at += 1
        guard at < bytes.count else { return nil }
        let length: Int
        switch bytes[at] {
        case 0x81:
            guard at + 2 < bytes.count else { return nil }
            length = Int(bytes[at + 1]) | Int(bytes[at + 2]) << 8
            at += 3
        case 0x82:
            guard at + 4 < bytes.count else { return nil }
            length = Int(bytes[at + 1]) | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3]) << 16 | Int(bytes[at + 4]) << 24
            at += 5
        case let byte where byte < 0x80:
            length = Int(byte)
            at += 1
        default:
            return nil
        }
        guard length >= 0, at + length <= bytes.count else { return nil }
        return String(bytes: bytes[at..<at + length], encoding: .utf8)
    }

    private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard haystack.count >= needle.count else { return nil }
        for start in 0...(haystack.count - needle.count) where haystack[start] == needle[0] {
            if haystack[start..<start + needle.count].elementsEqual(needle) { return start }
        }
        return nil
    }
}
