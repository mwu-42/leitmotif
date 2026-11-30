import Foundation

/// People's names by their numbers and addresses (from Contacts, when the owner allows it), and what a
/// chat is called. Matching follows BlueBubbles' rules: addresses exactly, phone numbers by their
/// digits, a number with its country code matching one without (the last 7 or more digits the same).
struct Names: Sendable, Equatable {
    private var byAddress: [String: String] = [:]
    private var byDigits: [String: String] = [:]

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
        if key.isPhone { byDigits[key.value] = byDigits[key.value] ?? name } else { byAddress[key.value] = byAddress[key.value] ?? name }
    }

    var isEmpty: Bool { byAddress.isEmpty && byDigits.isEmpty }

    /// Someone's name by a handle (a number or an address), if known.
    func name(of handle: String) -> String? {
        let key = Self.key(handle)
        guard key.isPhone else { return byAddress[key.value] }
        if let exact = byDigits[key.value] { return exact }
        // With or without a country code (1 to 3 digits), or a trunk 0.
        let national = key.value.hasPrefix("0") ? String(key.value.dropFirst()) : key.value
        guard national.count >= 7 else { return nil }
        for (digits, name) in byDigits {
            let other = digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
            let (longer, shorter) = other.count >= national.count ? (other, national) : (national, other)
            guard shorter.count >= 7, (1...3).contains(longer.count - shorter.count) else { continue }
            if longer.hasSuffix(shorter) { return name }
        }
        return nil
    }

    static func key(_ handle: String) -> (isPhone: Bool, value: String) {
        let trimmed = handle.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.contains("@") || trimmed.contains(where: \.isLetter) { return (false, trimmed) }
        return (true, trimmed.filter(\.isNumber))
    }

    /// A number as people write it: "+1 (555) 123-4567" for a North American one; anything else as it is.
    static func pretty(_ handle: String) -> String {
        let digits = handle.filter(\.isNumber)
        guard !handle.contains("@") else { return handle }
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
        let people = chat.handles.map { name(of: $0) ?? Self.pretty($0) }
        if !chat.isGroup { return people.first ?? Self.pretty(chat.identifier) }
        switch people.count {
        case 0: return "Group"
        case 1: return people[0]
        case 2: return people[0] + " & " + people[1]
        case 3: return people[0] + ", " + people[1] + " & " + people[2]
        default: return people[0] + ", " + people[1] + " & \(people.count - 2) others"
        }
    }
}
