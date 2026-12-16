// Copyright (C) 2026 Openline contributors. SPDX-License-Identifier: GPL-3.0-or-later
import OpenlineCore
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var newAccount: SIPAccount?

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.section) {
                ForEach(AppSection.allCases, id: \.self) { section in
                    Label(section.title, systemImage: section.symbol)
                }
                Section("Accounts") {
                    ForEach(model.phone.accounts) { account in
                        AccountStatusRow(account: account)
                            .selectionDisabled()
                    }
                    Button { newAccount = SIPAccount() } label: {
                        Label("Add Account…", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                    .selectionDisabled()
                    .accessibilityIdentifier("main.addAccount")
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 260)
        } detail: {
            VStack(spacing: 0) {
                if let call = model.phone.activeCall, call.state.isLive {
                    CallBanner(call: call)
                }
                if let error = model.phone.lastCallError {
                    ErrorBanner(message: error.title) { model.phone.clearCallError() }
                }
                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .toolbar {
            ToolbarItem {
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .help("Settings")
                    .accessibilityIdentifier("main.settings")
            }
        }
        .sheet(isPresented: onboardingVisible) { OnboardingView().environment(model) }
        .sheet(item: $newAccount) { account in
            AccountForm(account: account, isNew: true) { newAccount = nil }
                .environment(model)
                .frame(width: 460, height: 460)
        }
        .task { model.reopenMainWindow = { openWindow(id: AppModel.mainWindowID) } }
    }

    @ViewBuilder private var detail: some View {
        switch model.section {
        case .keypad: KeypadView()
        case .recents: RecentsView()
        case .contacts: ContactsView()
        case .favorites: FavoritesView()
        }
    }

    private var onboardingVisible: Binding<Bool> {
        Binding(get: { !model.phone.settings.hasCompletedOnboarding && model.phone.isRunning },
                set: { _ in })
    }
}

struct AccountStatusRow: View {
    @Environment(AppModel.self) private var model
    let account: SIPAccount

    var body: some View {
        let state = model.phone.registration[account.id] ?? .offline
        HStack(spacing: 6) {
            StatusDot(color: state.color)
            VStack(alignment: .leading, spacing: 0) {
                Text(account.displayName).lineLimit(1)
                Text(state.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct CallBanner: View {
    @Environment(AppModel.self) private var model
    let call: SIPCall

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "phone.connection.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text(model.displayName(call)).fontWeight(.medium).lineLimit(1)
                Text(call.state.title).foregroundStyle(.secondary)
                Spacer()
                Button("Show Call") { model.showCallPanel() }
                Button("Hang Up", role: .destructive) { model.perform { try await model.phone.hangup() } }
            }
            if let waiting = model.phone.waitingCall {
                HStack {
                    Image(systemName: waiting.state == .incoming ? "phone.arrow.down.left.fill" : "pause.circle.fill")
                        .foregroundStyle(waiting.state == .incoming ? .green : .orange)
                        .accessibilityHidden(true)
                    Text(model.displayName(waiting)).lineLimit(1)
                    Text(waiting.state == .incoming ? "Call waiting" : waiting.state.title).foregroundStyle(.secondary)
                    Spacer()
                    if waiting.state == .incoming {
                        Button("Decline") { model.perform { try await model.phone.decline() } }
                        Button("Hold & Answer") { model.perform { try await model.phone.answer() } }
                    } else {
                        Button("Swap") { model.perform { try await model.phone.swapCalls() } }
                            .disabled(model.phone.isSwitchingCalls || waiting.state != .held)
                    }
                }
                .disabled(model.phone.isSwitchingCalls)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct ErrorBanner: View {
    let message: LocalizedStringKey
    let dismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            Text(message).lineLimit(2)
            Spacer()
            Button("Dismiss", action: dismiss)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Open Phone") { model.openMainWindow() }
        Divider()
        Text(summary)
        ForEach(model.phone.accounts) { account in
            let state = model.phone.registration[account.id] ?? .offline
            Text("\(account.displayName): \(Text(state.title))")
        }
        if let call = model.phone.activeCall, call.state.isLive {
            Divider()
            Text("\(model.displayName(call)) – \(Text(call.state.title))")
            Button("Show Call") { model.showCallPanel() }
            Button(call.isMuted ? "Unmute" : "Mute") {
                model.perform { try await model.phone.setMuted(!call.isMuted) }
            }
            .disabled(!call.state.isConnected)
            Button("Hang Up") { model.perform { try await model.phone.hangup() } }
        }
        if let waiting = model.phone.waitingCall {
            Divider()
            if waiting.state == .incoming {
                Text("Call waiting: \(model.displayName(waiting))")
                Group {
                    Button("Hold and Answer") { model.perform { try await model.phone.answer() } }
                    Button("End and Answer") { model.perform { try await model.phone.endAndAnswer() } }
                    Button("Decline") { model.perform { try await model.phone.decline() } }
                }
                .disabled(model.phone.isSwitchingCalls)
            } else {
                Text("On hold: \(model.displayName(waiting))")
                Button("Swap Calls") { model.perform { try await model.phone.swapCalls() } }
                    .disabled(model.phone.isSwitchingCalls || waiting.state != .held)
            }
        }
        let recent = Array(model.phone.history.prefix(5))
        if !recent.isEmpty {
            Divider()
            Menu("Recent Calls") {
                ForEach(recent) { entry in
                    Button(model.displayName(entry)) { model.callTarget(for: entry) }
                }
            }
        }
        Divider()
        Toggle("Do Not Disturb", isOn: Binding(get: { model.phone.settings.doNotDisturb },
                                               set: { value in try? model.phone.updateSettings { $0.doNotDisturb = value } }))
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit Openline") { NSApp.terminate(nil) }
    }

    private var summary: LocalizedStringKey {
        let total = model.phone.accounts.filter(\.isEnabled).count
        if total == 0 { return "No accounts enabled" }
        return "\(model.registeredAccountCount) of \(total) accounts registered"
    }
}
