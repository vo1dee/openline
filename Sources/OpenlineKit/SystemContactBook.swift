// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import OpenlineCore

public enum SystemContactsAccess: Equatable, Sendable {
    case notDetermined, granted, denied
}

/// Reads the Mac's address book. The app implements it over the Contacts
/// framework; tests use a fake.
public protocol SystemContactSource: Sendable {
    func access() -> SystemContactsAccess
    /// Shows the system prompt only while the user hasn't decided.
    func requestAccess() async -> Bool
    func fetch() async throws -> [SystemContact]
}

/// The Mac's contacts while the user has them turned on. They are only read,
/// stay in memory and are never written to Openline's database.
@MainActor @Observable public final class SystemContactBook {
    public private(set) var directory = SystemContactDirectory.empty
    public private(set) var access: SystemContactsAccess
    public private(set) var isEnabled = false
    /// Last read failure, cleared by the next successful read.
    public private(set) var failure: String?

    @ObservationIgnored public var onChange: (@MainActor (SystemContactDirectory) -> Void)?

    @ObservationIgnored private let source: any SystemContactSource
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingReload: Task<Void, Never>?

    public init(source: any SystemContactSource, debounce: Duration = .milliseconds(500)) {
        self.source = source
        self.debounce = debounce
        access = source.access()
    }

    /// Turns lookups on, asking for access if the user hasn't decided. Returns
    /// false and stays off when access is denied, leaving the app as it was.
    @discardableResult
    public func enable() async -> Bool {
        access = source.access()
        if access == .notDetermined {
            _ = await source.requestAccess()
            access = source.access()
        }
        guard access == .granted else {
            disable()
            return false
        }
        isEnabled = true
        await load()
        return true
    }

    public func disable() {
        generation += 1
        pendingReload?.cancel()
        isEnabled = false
        failure = nil
        publish(.empty)
    }

    /// Re-reads access, which the user can change in System Settings at any time.
    public func refreshAccess() {
        access = source.access()
    }

    /// The address book changed. Bursts of changes cause one read.
    public func reload() {
        guard isEnabled else { return }
        pendingReload?.cancel()
        let delay = debounce
        pendingReload = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    private func load() async {
        generation += 1
        let current = generation
        do {
            let contacts = try await source.fetch()
            guard current == generation, isEnabled else { return }
            failure = nil
            publish(SystemContactDirectory(contacts))
        } catch {
            guard current == generation else { return }
            failure = error.localizedDescription
        }
    }

    private func publish(_ new: SystemContactDirectory) {
        directory = new
        onChange?(new)
    }
}
