import SwiftUI
import UniformTypeIdentifiers
import InboxCore
import InboxUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section("General") {
                Picker("Check for mail every", selection: Binding(get: { model.pollInterval }, set: { model.pollInterval = $0 })) {
                    Text("15 seconds").tag(15.0)
                    Text("30 seconds").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("2 minutes").tag(120.0)
                    Text("5 minutes").tag(300.0)
                    Text("10 minutes").tag(600.0)
                }
                Toggle("Notify about new mail", isOn: Binding(get: { model.notificationsEnabled }, set: { model.notificationsEnabled = $0 }))
                Picker("Notification sound", selection: Binding(get: { model.soundName }, set: { model.setSound($0) })) {
                    Text("None").tag("None")
                    ForEach(AppModel.soundChoices, id: \.self) { Text($0).tag($0) }
                }
                Toggle("Show a spam section for each account", isOn: Binding(get: { model.showSpam }, set: { model.showSpam = $0 }))
                Picker("Emails per account in the window", selection: Binding(get: { model.inboxLimit }, set: { model.inboxLimit = $0 })) {
                    ForEach(AppModel.inboxLimitChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                Toggle("Show read mail in the window", isOn: Binding(get: { !model.mailState.unreadOnly }, set: { model.mailState.unreadOnly = !$0 }))
                Toggle("Open window at launch", isOn: Binding(get: { model.openWindowAtLaunch }, set: { model.openWindowAtLaunch = $0 }))
                Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                if let error = model.loginItemError { Text(error).font(.caption).foregroundStyle(.red) }
            }
            Section("Accounts") {
                if model.accounts.isEmpty { Text("No accounts yet.").foregroundStyle(.secondary) }
                ForEach(Array(model.accounts.enumerated()), id: \.element.id) { index, account in
                    AccountRow(model: model, account: account, isFirst: index == 0, isLast: index == model.accounts.count - 1)
                }
                Button(model.hasClient ? "Add account…" : "Set up Google access…") {
                    if model.hasClient { model.startSignIn(clientJSON: nil) } else { model.showImporter = true }
                }
                .disabled(model.isSigningIn)
                if !model.accounts.isEmpty && model.hasClient {
                    Button("Sign in again to all accounts") { model.reauthenticateAll() }
                        .disabled(!model.reauthenticating.isEmpty)
                    Text("Opens one browser tab per account. Google ends sign-ins after 7 days while the app is in testing.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !model.reauthenticating.isEmpty {
                    HStack {
                        Text("Waiting for Google in your browser (\(model.reauthenticating.count))…").foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { model.cancelReauth() }
                    }
                }
                if !model.hasClient {
                    Text("One-time setup: choose the Google OAuth client JSON you downloaded from Google Cloud. InboxBadge keeps it in the Keychain and uses it for every account.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.isSigningIn {
                    HStack {
                        Text("Waiting for Google in your browser…").foregroundStyle(.secondary)
                        Spacer()
                        Button("Cancel") { model.cancelSignIn() }
                    }
                }
                if let error = model.signInError { Text(error).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 560)
        .fileImporter(isPresented: Binding(get: { model.showImporter }, set: { model.showImporter = $0 }),
                      allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            model.startSignIn(clientJSON: data)
        }
    }
}

private struct AccountRow: View {
    let model: AppModel
    let account: AccountView
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                TextField("Label", text: Binding(get: { account.label }, set: { model.setLabel($0, for: account.email) }),
                          prompt: Text("Add a label"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                Text(account.email).font(.caption).foregroundStyle(.secondary)
            }
            Button { model.move(account.email, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(isFirst).help("Move up")
            Button { model.move(account.email, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(isLast).help("Move down")
            Button { model.reauthenticate(account.email) } label: {
                Image(systemName: "arrow.clockwise")
                    .foregroundStyle(account.status == .reauthRequired ? Color.orange : Color.secondary)
            }
            .disabled(model.reauthenticating.contains(account.email) || !model.hasClient)
            .help("Sign in again without removing the account")
            Button(role: .destructive) { Task { await model.removeAccount(account.email) } } label: { Image(systemName: "trash") }
                .help("Remove this account")
        }
        .buttonStyle(.borderless)
    }
}
