// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// A person from the Mac's Contacts app. A read-only copy, held in memory and
/// never written to Openline's database.
public struct SystemContact: Identifiable, Equatable, Sendable, Hashable {
    /// The Contacts framework's identifier.
    public let id: String
    public let name: String
    public let company: String?
    public let numbers: [ContactNumber]

    public init(id: String, name: String, company: String? = nil, numbers: [ContactNumber]) {
        self.id = id
        self.name = name
        self.company = company
        self.numbers = numbers
    }

    public var primaryTarget: String? { numbers.first?.value }
}

/// The Mac's contacts, indexed by number so that naming a call, or every row of
/// a Recents search, is a dictionary lookup rather than a scan of the address book.
public struct SystemContactDirectory: Sendable {
    public let contacts: [SystemContact]
    private let index: [String: [Int]]
    private let searchable: [Searchable]

    /// Lowercased text and number keys, computed once rather than per keystroke.
    private struct Searchable: Sendable {
        let name: String
        let company: String?
        let targets: [(text: String, key: String)]
    }

    public static let empty = SystemContactDirectory([])

    public init(_ contacts: [SystemContact]) {
        self.contacts = contacts
        var index: [String: [Int]] = [:]
        for (position, contact) in contacts.enumerated() {
            for bucket in Set(contact.numbers.compactMap { Self.bucket($0.value) }) {
                index[bucket, default: []].append(position)
            }
        }
        self.index = index
        searchable = contacts.map { contact in
            Searchable(name: contact.name.lowercased(), company: contact.company?.lowercased(),
                       targets: contact.numbers.map { ($0.value.lowercased(), NumberMatcher.key($0.value)) })
        }
    }

    public var isEmpty: Bool { contacts.isEmpty }

    /// Every system contact owning this identity, by the same number rule as
    /// `ContactMatcher`.
    public func candidates(_ identity: CallerIdentity) -> [SystemContact] {
        let probe = identity.user ?? identity.uri
        guard let bucket = Self.bucket(probe), let positions = index[bucket] else { return [] }
        return positions.map { contacts[$0] }.filter { contact in
            contact.numbers.contains { NumberMatcher.matches($0.value, probe) }
        }
    }

    /// The single system contact owning this identity. Ambiguous matches return nil.
    public func match(_ identity: CallerIdentity) -> SystemContact? {
        let matching = candidates(identity)
        return matching.count == 1 ? matching[0] : nil
    }

    /// Dialable contacts matching a search, in address book order.
    public func search(_ query: String, limit: Int, where include: (SystemContact) -> Bool = { _ in true }) -> [SystemContact] {
        let query = ContactQuery(query)
        guard limit > 0, !query.isEmpty else { return [] }
        var found: [SystemContact] = []
        for (contact, fields) in zip(contacts, searchable) where contact.primaryTarget != nil {
            let hit = query.contains(fields.name) || fields.company.map(query.contains) == true
                || fields.targets.contains { query.matches(target: $0.text, key: $0.key) }
            guard hit, include(contact) else { continue }
            found.append(contact)
            if found.count == limit { break }
        }
        return found
    }

    /// Two numbers `NumberMatcher` pairs always share the last seven characters
    /// of their keys: equal keys trivially, and a national number with a trunk 0
    /// shares at least seven subscriber digits with its international form. The
    /// bucket narrows the search; `NumberMatcher` still makes every decision.
    static func bucket(_ value: String) -> String? {
        let key = NumberMatcher.key(value)
        return key.isEmpty ? nil : String(key.suffix(7))
    }
}

/// Who a caller or past call belongs to. Local contacts are Openline's own,
/// editable ones; system contacts are read-only copies from the Mac.
public enum ContactMatch: Equatable, Sendable {
    case local(Contact)
    case system(SystemContact)

    public var name: String {
        switch self {
        case .local(let contact): contact.name
        case .system(let contact): contact.name
        }
    }

    public var localContact: Contact? {
        if case .local(let contact) = self { return contact }
        return nil
    }
}

extension ContactMatcher {
    /// Local contacts first. The Mac's contacts are consulted only when no local
    /// contact claims the identity at all, so an ambiguous local match stays
    /// unnamed rather than borrowing a name from the address book.
    public static func resolve(_ identity: CallerIdentity, local: [Contact], system: SystemContactDirectory) -> ContactMatch? {
        let owners = candidates(identity, in: local)
        if owners.count == 1 { return .local(owners[0]) }
        guard owners.isEmpty else { return nil }
        return system.match(identity).map(ContactMatch.system)
    }

    /// The contact for a past call: the local contact matched when it happened,
    /// if it still exists, otherwise whoever owns its number now.
    public static func resolve(_ entry: CallHistoryEntry, local: [Contact], system: SystemContactDirectory) -> ContactMatch? {
        if let id = entry.contactID, let stored = local.first(where: { $0.id == id }) { return .local(stored) }
        return resolve(CallerIdentity(parsing: entry.dialTarget), local: local, system: system)
    }
}

/// A search prepared once and applied to many contacts.
struct ContactQuery {
    let needle: String
    let numericNeedle: String

    init(_ query: String) {
        needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        numericNeedle = NumberMatcher.key(needle)
    }

    var isEmpty: Bool { needle.isEmpty }

    /// `text` must already be lowercased.
    func contains(_ text: String) -> Bool { text.contains(needle) }

    /// `target` must already be lowercased; `key` is its `NumberMatcher` key.
    func matches(target: String, key: @autoclosure () -> String) -> Bool {
        target.contains(needle) || (!numericNeedle.isEmpty && key().contains(numericNeedle))
    }
}
