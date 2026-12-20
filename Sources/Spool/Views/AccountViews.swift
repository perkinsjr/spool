import SwiftUI

struct UnlockView: View {
    let lock: AppLock
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            BrandMark().frame(width: 54, height: 54)
            Text("Spool is locked").font(.system(size: 26, weight: .bold))
            Text(lock.problem ?? "Use Touch ID or your Mac password to open Spool.")
                .foregroundStyle(Color.soft).multilineTextAlignment(.center).frame(maxWidth: 365)
            HStack(spacing: 12) {
                Button("Quit") { NSApp.terminate(nil) }.buttonStyle(ActionStyle(.secondary))
                Button(action: retry) {
                    if lock.verifying { ProgressView().controlSize(.small).frame(width: 105) }
                    else { Label("Unlock Spool", systemImage: "lock.open") }
                }.buttonStyle(ActionStyle(.primary)).disabled(lock.verifying).keyboardShortcut(.defaultAction)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.ink.ignoresSafeArea())
    }
}

struct PanelHeading: View {
    @Environment(\.dismiss) private var dismiss
    var title: String
    var locked = false

    var body: some View {
        HStack {
            Text(title).font(.system(size: 23, weight: .bold)).tracking(-0.45)
            Spacer()
            GlyphButton(symbol: "xmark", help: "Close", size: 28, tint: .soft, solid: true) { dismiss() }
                .disabled(locked).keyboardShortcut(.cancelAction)
        }
    }
}

struct ConnectPanel: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 21) {
            PanelHeading(title: "Connect TorBox")
            SignInView()
        }
        .padding(27).frame(width: 465)
        .background(Color.rail)
        .onChange(of: model.profile) { _, profile in
            if profile != nil { model.panel = nil; model.toast("Connected to TorBox") }
        }
    }
}

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var usingKey = false
    @State private var remember = false
    @State private var token = ""
    @State private var problem: String?
    @State private var grant: DeviceGrant?
    @State private var signingIn = false
    @State private var expires = Date.now
    @State private var login: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let issue = model.connectionIssue, problem == nil {
                InlineError(message: issue) {
                    Task { await model.restore() }
                }
            }
            if let grant, let url = grant.url {
                Text("Approve Spool in your browser. If TorBox asks for a code, enter this one.")
                    .font(.system(size: 14)).foregroundStyle(Color.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(grant.code).font(.system(size: 27, weight: .bold, design: .monospaced))
                        .tracking(4).textSelection(.enabled)
                    Spacer()
                    Text(expires, style: .timer).monospacedDigit().foregroundStyle(Color.soft)
                }.plate(padding: 14)
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Waiting for approval").foregroundStyle(Color.soft)
                    Spacer()
                    Button("Open TorBox ↗") { NSWorkspace.shared.open(url) }.buttonStyle(ActionStyle(.secondary, compact: true))
                    Button("Cancel") { reset() }.buttonStyle(ActionStyle(.plain, compact: true))
                }
            } else {
                Text("Send torrents and web links to your account, then save finished videos to this Mac.")
                    .font(.system(size: 14)).foregroundStyle(Color.soft).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                if usingKey {
                    HStack {
                        Text("API key").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Link("Find your key ↗", destination: URL(string: "https://torbox.app/settings#api")!)
                            .foregroundStyle(Color.orangeRed)
                    }
                    SecureField("Paste TorBox API key", text: $token)
                        .textFieldStyle(.plain).font(.system(size: 14)).padding(12)
                        .background(Color.ink, in: RoundedRectangle(cornerRadius: 9))
                        .onSubmit { if !signingIn && !token.trimmed.isEmpty { start() } }
                        .disabled(signingIn)
                }
                if model.canRememberLogin {
                    Toggle("Remember me on this Mac", isOn: $remember)
                        .toggleStyle(.checkbox).font(.system(size: 14, weight: .medium))
                        .disabled(signingIn || model.restoring)
                }
                if let problem { InlineError(message: problem) }
                Button { start() } label: {
                    HStack(spacing: 9) {
                        if signingIn || model.restoring { ProgressView().controlSize(.small) }
                        else { Image(systemName: usingKey ? "key" : "safari") }
                        Text(usingKey ? "Connect with API key" : "Sign in with TorBox")
                    }.frame(maxWidth: .infinity)
                }.buttonStyle(ActionStyle(.primary)).disabled(signingIn || model.restoring || (usingKey && token.trimmed.isEmpty))
                Button(usingKey ? "Sign in using your browser" : "Use an API key instead") {
                    reset()
                    usingKey.toggle()
                }.buttonStyle(ActionStyle(.plain, compact: true)).frame(maxWidth: .infinity).disabled(signingIn)
            }
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "lock.fill").font(.system(size: 11)).padding(.top, 1)
                Text(remember ? "Your key stays in the Data Protection Keychain on this Mac. Disconnect in Settings to remove it." :
                    model.state.hasLogin ? "Signing in for this session removes your saved login. You’ll sign in again after quitting Spool." :
                    "Session only. Spool forgets your key when you quit.")
                    .fixedSize(horizontal: false, vertical: true)
            }.font(.system(size: 12)).foregroundStyle(Color.muted)
        }.onDisappear { reset() }
    }

    private func reset() {
        login?.cancel()
        login = nil
        grant = nil
        signingIn = false
        token = ""
        problem = nil
    }

    private func start() {
        guard !signingIn else { return }
        signingIn = true
        problem = nil
        let manualKey = usingKey ? token : nil
        token = ""
        login = Task {
            do {
                if let manualKey { try await model.connect(manualKey, remember: remember) }
                else {
                    let device = try await model.service.startDevice()
                    try Task.checkCancellation()
                    guard let url = device.url else { throw SpoolError("TorBox didn’t return a valid sign-in URL. Try an API key.") }
                    expires = Date(timeIntervalSinceNow: TimeInterval(max(1, min(1800, device.expiresIn))))
                    grant = device
                    NSWorkspace.shared.open(url)
                    var approved = false
                    while Date.now < expires {
                        try await Task.sleep(for: .seconds(min(60, max(2, device.interval))))
                        guard Date.now < expires else { break }
                        if let key = try await model.service.redeemDevice(device) {
                            try await model.connect(key, remember: remember)
                            approved = true
                            break
                        }
                    }
                    if !approved { throw SpoolError("The sign-in code expired. Try signing in again.") }
                }
            } catch {
                guard !Task.isCancelled else { return }
                problem = HTTP.friendly(error)
            }
            signingIn = false
            grant = nil
            token = ""
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var disconnect = false
    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 23) {
                PageHeading(title: "Settings") { EmptyView() }
                HStack(spacing: 16) {
                    Image(systemName: "shippingbox").font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color.orangeRed).frame(width: 52, height: 52)
                        .background(Color.orangeRed.opacity(0.13), in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Color.orangeRed.opacity(0.18)))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(model.profile?.email ?? "TorBox account")
                            .font(.system(size: 17, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        if model.profile != nil {
                            HStack(spacing: 7) {
                                Circle().fill(Color.positive).frame(width: 7, height: 7)
                                Text("Connected to TorBox").foregroundStyle(Color.soft)
                            }
                        } else {
                            Text(model.restoring ? "Connecting…" : "Connect to download torrents and web links.")
                                .foregroundStyle(Color.soft)
                        }
                    }.font(.system(size: 13))
                    Spacer()
                    if model.profile != nil || model.state.hasLogin {
                        Button("Disconnect") { disconnect = true }.buttonStyle(ActionStyle(.danger, compact: true))
                            .fixedSize().disabled(model.restoring)
                    }
                    if model.profile == nil {
                        Button("Connect TorBox") { model.panel = .connect }.buttonStyle(ActionStyle(.primary, compact: true))
                            .fixedSize()
                    }
                }
                .padding(20)
                .background(LinearGradient(colors: [Color(red: 0.18, green: 0.13, blue: 0.13), .plate, .plate],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: SpoolLayout.tileRadius))
                .overlay(RoundedRectangle(cornerRadius: SpoolLayout.tileRadius).strokeBorder(Color.rule))
                SecuritySettings()
                VStack(alignment: .leading, spacing: 11) {
                    SettingsHeading(title: "Downloads", icon: "arrow.down.circle")
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(spacing: 13) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Download folder").font(.system(size: 14, weight: .semibold))
                                Text((model.state.folder.path as NSString).abbreviatingWithTildeInPath)
                                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.soft).textSelection(.enabled)
                            }
                            Spacer()
                            GlyphButton(symbol: "arrow.up.forward.square", help: "Show folder in Finder", tint: .soft) { model.showFolder() }
                            Button("Change…") { model.chooseFolder() }.buttonStyle(ActionStyle(.secondary, compact: true))
                        }
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Save to this Mac automatically").font(.system(size: 14, weight: .semibold))
                                Text("For new downloads. Spool asks you to choose when several videos match.")
                                    .foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("Save automatically", isOn: $model.state.saveAutomatically)
                                .toggleStyle(.switch).labelsHidden().onChange(of: model.state.saveAutomatically) { _,_ in model.save() }
                        }
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Delete from TorBox after download").font(.system(size: 14, weight: .semibold))
                                Text(model.profile == nil ? "Connect TorBox to set this for your account." :
                                    "Once every main video is saved on this Mac, Spool permanently deletes the entire TorBox item, including extras and subtitles.")
                                    .foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("Delete from TorBox after download", isOn: $model.autoDeleteFromTorBox)
                                .toggleStyle(.switch).labelsHidden().disabled(model.profile == nil)
                        }
                    }.plate()
                }
                VStack(alignment: .leading, spacing: 11) {
                    SettingsHeading(title: "About Spool", icon: "info.circle")
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 9) {
                            BrandMark().frame(width: 22, height: 22)
                            Text("Spool 1.5.0").font(.headline)
                        }
                        Text("Search uses Cinemeta and Internet Archive. Opening a title looks up torrent sources on Torrentio using its public ID. TorBox handles cloud downloads. Local playback uses mpv.")
                        Text("Only download media you’re authorized to use. Spool keeps your watchlist, playback history, and queue on this Mac.")
                        HStack(spacing: 18) {
                            Link("TorBox ↗", destination: URL(string:"https://torbox.app")!)
                            Link("Internet Archive ↗", destination: URL(string:"https://archive.org")!)
                            if let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") {
                                Button("Acknowledgements") { NSWorkspace.shared.open(url) }.buttonStyle(.plain)
                            }
                        }.foregroundStyle(Color.orangeRed)
                    }.font(.system(size: 13)).foregroundStyle(Color.soft).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading).plate()
                }
            }.padding(.horizontal, SpoolLayout.inset).padding(.bottom, 36)
        }
        .alert("Disconnect TorBox?", isPresented: $disconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { model.disconnect() }
        } message: {
            Text("This removes the saved key and pauses transfers from TorBox. Your videos and cloud files stay where they are.")
        }
    }
}

private struct SettingsHeading: View {
    let title: String
    let icon: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.soft)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 17, weight: .semibold)).tracking(-0.3)
        }.accessibilityAddTraits(.isHeader)
    }
}

struct SecuritySettings: View {
    @Environment(AppModel.self) private var model
    private var lock: AppLock { model.appLock }

    private var storageDescription: String {
        if model.state.hasLogin {
            return model.state.protectedLogin == true ?
                "Your key stays in the Data Protection Keychain on this Mac." :
                "Your previous login is in the Mac login Keychain."
        }
        return "Session only. Spool forgets your key when you quit."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            SettingsHeading(title: "Security", icon: "lock.shield")
            VStack(alignment: .leading, spacing: 17) {
                if model.profile != nil {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Remember me on this Mac").font(.system(size: 14, weight: .semibold))
                            Text(storageDescription).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if model.canRememberLogin || model.state.hasLogin {
                            Toggle("Remember me on this Mac", isOn: Binding(
                                get: { model.state.hasLogin }, set: { model.setRememberLogin($0) }))
                                .toggleStyle(.switch).labelsHidden()
                        }
                    }
                    Divider()
                }
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Lock Spool on launch").font(.system(size: 14, weight: .semibold))
                        Text("Use Touch ID or your Mac password before opening your library or restoring TorBox.")
                            .foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if lock.verifying { ProgressView().controlSize(.small) }
                    Toggle("Lock Spool on launch", isOn: Binding(
                        get: { lock.enabled }, set: { value in Task { await lock.setEnabled(value) } }))
                        .toggleStyle(.switch).labelsHidden().disabled(lock.verifying)
                }
                if let problem = lock.problem { InlineError(message: problem) }
            }.plate()
        }
    }
}
