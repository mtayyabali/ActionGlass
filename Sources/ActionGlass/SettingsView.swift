import ActionGlassCore
import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var settings: Settings
    let store: Store

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralTab(settings: settings) }
            Tab("Menu Bar", systemImage: "menubar.rectangle") { MenuBarTab(settings: settings) }
            Tab("List", systemImage: "list.bullet.rectangle") { ListTab(settings: settings) }
            Tab("Repositories", systemImage: "folder") { ReposTab(settings: settings, store: store) }
            Tab("Notifications", systemImage: "bell") { NotificationsTab(settings: settings) }
            Tab("Account", systemImage: "person.crop.circle") { AccountTab(settings: settings, store: store) }
        }
        .tabViewStyle(.sidebarAdaptable)
        .frame(minWidth: 680, minHeight: 460)
    }
}

private struct GeneralTab: View {
    @Bindable var settings: Settings
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: $atLogin)
                    .onChange(of: atLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch { loginError = error.localizedDescription }
                    }
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
            Section {
                Picker("While an action runs", selection: $settings.prefs.activeInterval) {
                    ForEach([3.0, 5, 10, 20], id: \.self) { Text("Every \(Int($0)) seconds").tag($0) }
                }
                Picker("When nothing runs", selection: $settings.prefs.idleInterval) {
                    ForEach([15.0, 30, 60, 120, 300], id: \.self) { Text("Every \(Format.duration($0))").tag($0) }
                }
            } header: { Text("Check GitHub") } footer: {
                Text("Unchanged replies do not count against GitHub’s hourly limit. Checking uses no Actions minutes.")
            }
            Button("Restore All Defaults") {
                var fresh = Preferences()
                fresh.authMode = settings.prefs.authMode
                settings.prefs = fresh
            }
        }
        .formStyle(.grouped)
    }
}

private struct MenuBarTab: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section("Preview") {
                HStack(spacing: 28) {
                    preview("Idle", .idle)
                    preview("Queued", .queued(count: 1))
                    preview("Running", .running(fraction: 0.65, count: 1))
                    preview("Several", .running(fraction: 0.4, count: 3))
                    preview("Succeeded", .success)
                    preview("Failed", .failure)
                }
                .frame(maxWidth: .infinity)
            }
            Section("Icon") {
                Picker("Style", selection: $settings.prefs.iconStyle) { ForEach(IconStyle.allCases) { Text($0.label).tag($0) } }
                Picker("Text while running", selection: $settings.prefs.iconText) { ForEach(IconText.allCases) { Text($0.label).tag($0) } }
                Picker("Show the last result", selection: $settings.prefs.hold) { ForEach(ResultHold.allCases) { Text($0.label).tag($0) } }
                Toggle("Animate while running", isOn: $settings.prefs.animateIcon)
                Toggle("Dot for failures I have not seen", isOn: $settings.prefs.failureBadge)
            }
            Section("Colors") {
                Toggle("Color the icon", isOn: $settings.prefs.colorIcon)
                color("Running", \.runningColor)
                color("Succeeded", \.successColor)
                color("Failed", \.failureColor)
            }
        }
        .formStyle(.grouped)
    }

    private func preview(_ name: String, _ state: IconState) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: StatusIcon.image(state, prefs: settings.prefs, phase: 0, badge: false))
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func color(_ name: String, _ path: WritableKeyPath<Preferences, String>) -> some View {
        ColorPicker(name, selection: Binding(
            get: { Color(hex: settings.prefs[keyPath: path]) },
            set: { settings.prefs[keyPath: path] = NSColor($0).hex }
        ), supportsOpacity: false)
    }
}

private struct ListTab: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section("Glass") {
                Picker("Material", selection: $settings.prefs.glass) { ForEach(GlassLook.allCases) { Text($0.label).tag($0) } }
                Toggle("Tint with the running color", isOn: $settings.prefs.tintGlass)
                Slider(value: $settings.prefs.panelWidth, in: 340...560, step: 20) { Text("Width") }
                Slider(value: $settings.prefs.panelMaxHeight, in: 360...900, step: 20) { Text("Maximum height") }
            }
            Section("Contents") {
                Picker("Group by", selection: $settings.prefs.grouping) { ForEach(Grouping.allCases) { Text($0.label).tag($0) } }
                Stepper("Finished runs: \(settings.prefs.maxFinished)", value: $settings.prefs.maxFinished, in: 5...60, step: 5)
                Picker("Go back", selection: $settings.prefs.historyDays) {
                    ForEach([1, 3, 7, 14, 30, 90], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
                }
                Toggle("Only runs I started", isOn: $settings.prefs.onlyMine)
            }
            Section("Details on each run") {
                Toggle("Start time", isOn: $settings.prefs.showStartTime)
                Toggle("Branch", isOn: $settings.prefs.showBranch)
                Toggle("Who started it", isOn: $settings.prefs.showActor)
                Toggle("Trigger", isOn: $settings.prefs.showEvent)
                Toggle("Commit", isOn: $settings.prefs.showCommit)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ReposTab: View {
    @Bindable var settings: Settings
    let store: Store
    @State private var search = ""

    var body: some View {
        Form {
            Section {
                Picker("Watch", selection: $settings.prefs.repoMode) { ForEach(RepoMode.allCases) { Text($0.label).tag($0) } }
                if settings.prefs.repoMode == .automatic {
                    Picker("How many", selection: $settings.prefs.automaticCount) {
                        ForEach([10, 20, 40, 80], id: \.self) { Text("\($0)").tag($0) }
                    }
                }
            }
            Section(settings.prefs.repoMode == .automatic ? "Turn off the ones you do not want" : "Repositories") {
                TextField("Search", text: $search)
                ForEach(store.repos.filter { search.isEmpty || $0.fullName.localizedCaseInsensitiveContains(search) }) { repo in
                    Toggle(isOn: binding(repo.fullName)) {
                        HStack {
                            Text(repo.fullName)
                            if repo.private { Image(systemName: "lock").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: store.watched) { store.refresh() }
    }

    private func binding(_ name: String) -> Binding<Bool> {
        Binding {
            settings.prefs.repoMode == .automatic ? !settings.prefs.hiddenRepos.contains(name) : settings.prefs.pickedRepos.contains(name)
        } set: { on in
            if settings.prefs.repoMode == .automatic {
                if on { settings.prefs.hiddenRepos.remove(name) } else { settings.prefs.hiddenRepos.insert(name) }
            } else {
                if on { settings.prefs.pickedRepos.insert(name) } else { settings.prefs.pickedRepos.remove(name) }
            }
        }
    }
}

private struct NotificationsTab: View {
    @Bindable var settings: Settings

    var body: some View {
        Form {
            Section {
                Toggle("When a run fails", isOn: $settings.prefs.notifyFailure)
                Toggle("When a run succeeds", isOn: $settings.prefs.notifySuccess)
                Toggle("When a run starts", isOn: $settings.prefs.notifyStart)
                Toggle("Play a sound", isOn: $settings.prefs.notifySound)
            } footer: { Text("Click a notification to open the run on GitHub.") }
            Button("Open Notification Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AccountTab: View {
    @Bindable var settings: Settings
    let store: Store
    @State private var token = ""
    @State private var saveFailed = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Signed in as", value: store.login ?? "Not connected")
                if let error = store.error { Text(error).foregroundStyle(.red) }
                if let left = store.remaining { LabeledContent("Requests left this hour", value: "\(left)") }
            }
            Section {
                Picker("Sign in with", selection: $settings.prefs.authMode) { ForEach(AuthMode.allCases) { Text($0.label).tag($0) } }
                    .onChange(of: settings.prefs.authMode) { store.reconnect() }
                if settings.prefs.authMode == .token {
                    SecureField("Token", text: $token)
                    Button("Save Token") {
                        saveFailed = !Auth.save(token: token.trimmingCharacters(in: .whitespacesAndNewlines))
                        if !saveFailed { token = ""; store.reconnect() }
                    }
                    .disabled(token.isEmpty)
                    if saveFailed { Text("The Keychain did not accept the token.").foregroundStyle(.red) }
                }
            } footer: {
                Text(settings.prefs.authMode == .cli
                     ? "Uses the login from “gh auth login”. The token is only held in memory."
                     : "Stored in your Keychain. A fine-grained token needs read access to Actions, or write access to cancel and re-run.")
            }
        }
        .formStyle(.grouped)
    }
}
