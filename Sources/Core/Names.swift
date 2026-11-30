import Foundation

/// People's names by their numbers and addresses (from Contacts, when the owner allows it), and what a
/// chat is called. Addresses match exactly. Numbers match by their digits, or by the number within its
/// country (Messages keeps "+15551234567"; Contacts may have "(555) 123-4567" or "020 7946 0018"):
/// a "+1" number's last ten digits, otherwise the digits after a two- or three-digit country code, and
/// a number without "+" less its trunk 0. Every lookup is a few dictionary lookups.
struct Names: Sendable, Equatable {
    private var byAddress: [String: String] = [:]
    /// By all of a number's digits, as written.
    private var byDigits: [String: String] = [:]
    /// By the number within its country: a "+1" number's ten digits, a number written without "+"
    /// less its trunk 0.
    private var byNational: [String: String] = [:]

    static let none = Names()

    init() {}

    /// From each person's name and their numbers and addresses.
    init(_ people: [(name: String, handles: [String])]) {
        for person in people where !person.name.isEmpty {
            for handle in person.handles { add(person.name, for: handle) }
        }
    }

    mutating func add(_ name: String, for handle: String) {
        let key = Self.key(handle)
        guard key.isPhone else {
            byAddress[key.value] = byAddress[key.value] ?? name
            return
        }
        guard !key.value.isEmpty else { return }
        let (international, digits) = Self.international(handle, key.value)
        byDigits[digits] = byDigits[digits] ?? name
        // Under the number within its country too, so a handle written without its country code finds it.
        let nationals = international ? Self.withoutCountry(digits) : [Self.withoutTrunk(digits)].compactMap { $0 }
        for national in nationals { byNational[national] = byNational[national] ?? name }
    }

    /// Someone's name by a handle (a number or an address), if known.
    func name(of handle: String) -> String? {
        let key = Self.key(handle)
        guard key.isPhone else { return byAddress[key.value] }
        guard !key.value.isEmpty else { return nil }
        let (international, digits) = Self.international(handle, key.value)
        if let exact = byDigits[digits] { return exact }
        var candidates: [String] = []
        if international {
            candidates = Self.withoutCountry(digits)
        } else {
            if let national = Self.withoutTrunk(digits) { candidates.append(national) }
            if let national = Self.northAmerican(digits) { candidates.append(national) }
        }
        for candidate in candidates { if let name = byNational[candidate] ?? byDigits[candidate] { return name } }
        return nil
    }

    /// Whether a number's written with its country code ("+44…", "0044…", "011 44…"), and its digits from
    /// the country code on.
    private static func international(_ handle: String, _ digits: String) -> (Bool, String) {
        if handle.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return (true, digits) }
        if digits.hasPrefix("011"), digits.count >= 11 { return (true, String(digits.dropFirst(3))) }
        if digits.hasPrefix("00"), digits.count >= 10 { return (true, String(digits.dropFirst(2))) }
        return (false, digits)
    }

    /// An international number without its country code: "1" (and exactly ten left) for North America,
    /// "7" for Russia and Kazakhstan, else two or three digits (no shorter than seven left).
    private static func withoutCountry(_ digits: String) -> [String] {
        if digits.hasPrefix("1") { return digits.count == 11 ? [String(digits.dropFirst())] : [] }
        var lengths = [2, 3]
        if digits.hasPrefix("7") { lengths = [1] }
        return lengths.filter { digits.count - $0 >= 7 }.map { String(digits.dropFirst($0)) }
    }

    /// A North American number's ten digits ("15551234567" or "5551234567"), else nil.
    private static func northAmerican(_ digits: String) -> String? {
        if digits.count == 11, digits.hasPrefix("1") { return String(digits.dropFirst()) }
        return digits.count == 10 ? digits : nil
    }

    /// A number without its trunk 0, if it's long enough to be one (not a short code).
    private static func withoutTrunk(_ digits: String) -> String? {
        let national = digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
        return national.count >= 7 ? national : nil
    }

    static func key(_ handle: String) -> (isPhone: Bool, value: String) {
        let trimmed = handle.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.contains("@") || trimmed.contains(where: \.isLetter) { return (false, trimmed) }
        return (true, trimmed.filter(\.isNumber))
    }

    /// A number as people write it: "+1 (555) 123-4567" for a North American one; anything else as it is.
    static func pretty(_ handle: String) -> String {
        guard !handle.contains("@") else { return handle }
        let digits = handle.filter(\.isNumber)
        let national: Substring
        if handle.hasPrefix("+1"), digits.count == 11 { national = digits.dropFirst() }
        else if !handle.hasPrefix("+"), digits.count == 10 { national = Substring(digits) }
        else { return handle }
        let a = national.prefix(3), b = national.dropFirst(3).prefix(3), c = national.suffix(4)
        return "+1 (\(a)) \(b)-\(c)"
    }

    /// What a chat's called: a group's own name, or its people's names ("Sam, Alex & 2 others"); a
    /// person's name, or their number.
    func chatName(_ chat: Chat) -> String {
        if let own = chat.displayName, !own.isEmpty { return own }
        // Only the first three are ever shown; the rest are just counted.
        let people = chat.handles.prefix(3).map { name(of: $0) ?? Self.pretty($0) }
        if !chat.isGroup { return people.first ?? Self.pretty(chat.identifier) }
        switch chat.handles.count {
        case 0: return "Group"
        case 1: return people[0]
        case 2: return people[0] + " & " + people[1]
        case 3: return people[0] + ", " + people[1] + " & " + people[2]
        default: return people[0] + ", " + people[1] + " & \(chat.handles.count - 2) others"
        }
    }
}
