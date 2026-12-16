// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Contacts
import Observation
import OpenlineCore
import OpenlineKit
import OpenlineSIP
import OpenlineStore
import ServiceManagement
import SwiftUI

enum AppSection: String, CaseIterable, Hashable {
    case keypad, recents, contacts, favorites

    var title: LocalizedStringKey {
        switch self {
        case .keypad: "Keypad"
        case .recents: "Recents"
        case .contacts: "Contacts"
        case .favorites: "Favorites"
        }
    }

    var symbol: String {
        switch self {
        case .keypad: "circle.grid.3x3.fill"
        case .recents: "clock"
        case .contacts: "person.crop.circle"
        case .favorites: "star"
        }
    }
}

/// Application shell state. The phone itself lives in `PhoneCoordinator`.
@MainActor @Observable final class AppModel: CallPresenting {
    static let mainWindowID = "main"
    static let shared = AppModel()

    let phone: PhoneCoordinator
    let systemContacts: SystemContactBook
    let diagnosticLog: DiagnosticLog
    let startupError: String?

    var section: AppSection = .keypad
    var dialText = ""
    var selectedAccount: UUID?
    var dialerFocusRequest = 0
    var searchFocusRequest = 0
    var isQuitting = false
    var reopenMainWindow: (() -> Void)?
    var contactDraftFromHistory: Contact?
    var audioTests = AudioTestBench()

    @ObservationIgnored private let callPanel = CallPanelController()
    @ObservationIgnored private let notifier = CallNotifier()
    @ObservationIgnored private let network = NetworkMonitor()
    @ObservationIgnored private let audioHardware = AudioHardwareMonitor()
    @ObservationIgnored private var started = false

    private init() {
        let log = DiagnosticLog()
        diagnosticLog = log
        var failure: String?
        let database: AppDatabase
        // UI tests run under a throwaway profile, away from the user's data.
        let profile = ProcessInfo.processInfo.environment["OPENLINE_TEST_PROFILE"]
        do {
            let url = try AppDatabase.defaultURL()
            let file = profile.map { url.deletingLastPathComponent().appending(path: "test-\($0).sqlite") } ?? url
            database = try AppDatabase(path: file.path)
        } catch {
            failure = error.localizedDescription
            database = try! AppDatabase()
        }
        let stored = try? database.settings()
        let logging = stored?.diagnosticLogging ?? false
        var logHandler: (@Sendable (String) -> Void)?
        if logging { logHandler = { log.append($0) } }
        let sip = PJSIPService(userAgent: "Openline/\(Bundle.main.shortVersion)", logLevel: logging ? 5 : 0, log: logHandler)
        phone = PhoneCoordinator(sip: sip, database: database, credentials: KeychainCredentialStore(service: profile.map { "org.openline.test.\($0)" } ?? "org.openline.sip"),
                                 ringer: ToneRinger(), microphone: SystemMicrophoneAccess())
        startupError = failure
        systemContacts = SystemContactBook(source: MacContactSource())
        useSystemContactsAtLaunch = stored?.useSystemContacts ?? false
        phone.presenter = self
        notifier.delegate = self
        systemContacts.onChange = { [phone] in phone.systemContacts = $0 }
    }

    @ObservationIgnored private let useSystemContactsAtLaunch: Bool

    func start() {
        guard !started else { return }
        started = true
        notifier.requestAuthorization()
        Task {
            await phone.start()
            // Stays up past the first save, so the form can show the real result.
            if !phone.accounts.isEmpty { try? phone.updateSettings { $0.hasCompletedOnboarding = true } }
        }
        network.onChange = { [weak self] in self?.phone.networkChanged() }
        network.start()
        audioHardware.onChange = { [weak self] in self?.phone.audioHardwareChanged() }
        audioHardware.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.phone.networkChanged() }
        }
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.systemContacts.reload() }
        }
        if useSystemContactsAtLaunch { Task { await systemContacts.enable() } }
    }

    // MARK: Navigation

    func show(_ target: AppSection) {
        openMainWindow()
        section = target
    }

    func openMainWindow() {
        reopenMainWindow?()
        NSApp.activate()
    }

    func focusDialer() {
        show(.keypad)
        dialerFocusRequest += 1
    }

    /// A `tel:`, `sip:` or `sips:` link only fills the dialer. It never dials,
    /// because any web page can open one. Malformed links are ignored.
    func openCallLink(_ url: URL) {
        guard let target = CallLink.dialTarget(for: url) else { return }
        dialText = target
        section = .keypad
        // A live call keeps the focus. The number waits in the Keypad.
        guard !phone.hasLiveCall else { return }
        openMainWindow()
        dialerFocusRequest += 1
    }

    func focusSearch() {
        if section == .keypad { dialerFocusRequest += 1 } else { searchFocusRequest += 1 }
    }

    func showCallPanel() {
        if let call = phone.activeCall { callPanel.show(for: call, model: self) }
    }

    // MARK: Calling

    func call(_ target: String, account: UUID? = nil) {
        Task {
            do {
                try await phone.dial(target, account: account ?? selectedAccount)
            } catch {
                presentCallError()
            }
        }
    }

    func perform(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch {
                presentCallError()
            }
        }
    }

    private func presentCallError() {
        if phone.lastCallError == .microphoneDenied { openMainWindow() }
    }

    func callTarget(for entry: CallHistoryEntry) { call(entry.dialTarget, account: entry.accountID) }

    func addToContacts(_ entry: CallHistoryEntry) {
        let known = match(for: entry)?.name
        contactDraftFromHistory = Contact(name: known ?? (entry.displayIdentity == entry.dialTarget ? "" : entry.displayIdentity),
                                          numbers: [ContactNumber(value: entry.dialTarget)])
        section = .contacts
    }

    // MARK: Mac contacts

    /// Asks for access when turned on. A refusal leaves the setting off.
    func setUseSystemContacts(_ enabled: Bool) {
        guard enabled else {
            systemContacts.disable()
            try? phone.updateSettings { $0.useSystemContacts = false }
            return
        }
        Task {
            if await systemContacts.enable() { try? phone.updateSettings { $0.useSystemContacts = true } }
        }
    }

    /// Picks up access granted or revoked in System Settings since launch.
    func refreshSystemContactsAccess() async {
        systemContacts.refreshAccess()
        if phone.settings.useSystemContacts, !systemContacts.isEnabled, systemContacts.access == .granted {
            await systemContacts.enable()
        }
    }

    /// Local contacts first, then the Mac's, without repeating a number a
    /// local suggestion already covers.
    func dialSuggestions(for query: String, limit: Int) -> [DialSuggestion] {
        let local = phone.contacts.filter { $0.primaryTarget != nil && $0.matches(search: query) }.prefix(limit)
        var found = local.map { DialSuggestion(id: $0.id.uuidString, name: $0.name, target: $0.primaryTarget ?? "", isSystem: false) }
        let system = phone.systemContacts.search(query, limit: limit - found.count) { contact in
            guard let target = contact.primaryTarget else { return false }
            return !local.contains { $0.dialTargets.contains { NumberMatcher.matches($0, target) } }
        }
        found += system.map { DialSuggestion(id: "system-" + $0.id, name: $0.name, target: $0.primaryTarget ?? "", isSystem: true) }
        return found
    }

    // MARK: CallPresenting

    func incomingCallBegan(_ call: SIPCall) {
        callPanel.show(for: call, model: self)
        notifier.notifyIncoming(call, title: displayName(call), account: accountName(call.accountID))
    }

    func incomingCallResolved(_ call: SIPCall, missed: Bool) {
        notifier.clearIncoming()
        if missed { notifier.notifyMissed(title: displayName(call)) }
    }

    func callChanged(_ call: SIPCall?) {
        if let call {
            if !callPanel.isVisible, call.state.isLive { callPanel.show(for: call, model: self) }
        } else {
            callPanel.close()
        }
    }

    // MARK: Display helpers

    func displayName(_ call: SIPCall) -> String { call.contactName ?? call.remote.label }

    func accountName(_ id: UUID) -> String {
        phone.accounts.first { $0.id == id }?.displayName ?? String(localized: "Removed account")
    }

    func match(for entry: CallHistoryEntry) -> ContactMatch? {
        ContactMatcher.resolve(entry, local: phone.contacts, system: phone.systemContacts)
    }

    /// The Openline contact for a past call, never one from the Mac's Contacts app.
    func contact(for entry: CallHistoryEntry) -> Contact? { match(for: entry)?.localContact }

    func displayName(_ entry: CallHistoryEntry) -> String { match(for: entry)?.name ?? entry.displayIdentity }

    var menuBarIconVisible: Binding<Bool> {
        // The label holds the only always-alive openWindow action, so it stays
        // inserted until it has handed that action over.
        Binding(get: { self.phone.settings.showMenuBarIcon || self.reopenMainWindow == nil },
                set: { value in try? self.phone.updateSettings { $0.showMenuBarIcon = value } })
    }

    var menuBarSymbol: String {
        if phone.hasLiveCall { return "phone.connection.fill" }
        if phone.settings.doNotDisturb { return "moon.fill" }
        return registeredAccountCount > 0 ? "phone.fill" : "phone.badge.waveform"
    }

    var registeredAccountCount: Int { phone.registration.values.filter(\.isRegistered).count }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            try phone.updateSettings { $0.launchAtLogin = enabled }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

struct DialSuggestion: Identifiable {
    let id: String
    let name: String
    let target: String
    /// From the Mac's Contacts app rather than Openline's own contacts.
    let isSystem: Bool
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0" }
}
