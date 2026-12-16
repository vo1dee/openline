// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Contacts
import OpenlineCore
import OpenlineKit

/// Reads names and phone numbers from the Mac's Contacts app. Nothing is
/// written back, stored or sent anywhere.
final class MacContactSource: SystemContactSource, @unchecked Sendable {
    /// Kept alive so the process receives `CNContactStoreDidChange`.
    /// CNContactStore is thread safe.
    private let store = CNContactStore()

    func access() -> SystemContactsAccess {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    func requestAccess() async -> Bool {
        (try? await store.requestAccess(for: .contacts)) ?? false
    }

    func fetch() async throws -> [SystemContact] {
        let store = self.store
        return try await Task.detached(priority: .utility) { try Self.readAll(store) }.value
    }

    private static func readAll(_ store: CNContactStore) throws -> [SystemContact] {
        let keys: [any CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                           CNContactOrganizationNameKey as NSString, CNContactPhoneNumbersKey as NSString]
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.unifyResults = true
        var found: [SystemContact] = []
        try store.enumerateContacts(with: request) { contact, _ in
            let numbers = contact.phoneNumbers.compactMap { labelled -> ContactNumber? in
                let value = labelled.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : ContactNumber(label: label(labelled.label), value: value)
            }
            let company = Optional(contact.organizationName).nonEmpty
            guard !numbers.isEmpty, let name = CNContactFormatter.string(from: contact, style: .fullName).nonEmpty ?? company else { return }
            found.append(SystemContact(id: contact.identifier, name: name, company: company, numbers: numbers))
        }
        return found
    }

    private static func label(_ label: String?) -> NumberLabel {
        switch label {
        case CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone: .mobile
        case CNLabelHome: .home
        case CNLabelWork: .work
        default: .other
        }
    }

    /// Privacy & Security › Contacts, where a denied app can be allowed again.
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
            NSWorkspace.shared.open(url)
        }
    }
}
