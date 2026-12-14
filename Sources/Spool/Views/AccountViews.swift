import SwiftUI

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
                Text("Spool stores your TorBox key in macOS Keychain. Disconnect in Settings to remove it.")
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
        login = Task {
            do {
                if usingKey { try await model.connect(token) }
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
                            try await model.connect(key)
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
                VStack(alignment: .leading, spacing: 11) {
                    Text("TorBox account").eyebrow()
                    HStack(spacing: 14) {
                        Image(systemName: "shippingbox").font(.system(size: 22)).frame(width: 44, height: 44)
                            .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(model.profile?.email ?? "TorBox").font(.headline).lineLimit(1)
                            Text(model.profile != nil ? "Connected" : "Connect to download torrents and web links.")
                                .font(.system(size: 13)).foregroundStyle(model.profile != nil ? Color.positive : Color.soft)
                        }
                        Spacer()
                        if model.profile != nil || model.state.hasLogin {
                            Button("Disconnect") { disconnect = true }.buttonStyle(ActionStyle(.danger, compact: true))
                        }
                        if model.profile == nil {
                            Button("Connect TorBox") { model.panel = .connect }.buttonStyle(ActionStyle(.primary, compact: true))
                        }
                    }.plate()
                }
                VStack(alignment: .leading, spacing: 11) {
                    Text("Downloads").eyebrow()
                    VStack(alignment: .leading, spacing: 17) {
                        HStack(spacing: 13) {
                            Image(systemName: "folder").foregroundStyle(Color.soft).font(.title2)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Download folder").font(.headline)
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
                                Text("Save to this Mac automatically").font(.headline)
                                Text("For new downloads. Spool asks you to choose when several videos match.")
                                    .foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("Save automatically", isOn: $model.state.saveAutomatically)
                                .toggleStyle(.switch).labelsHidden().onChange(of: model.state.saveAutomatically) { _,_ in model.save() }
                        }
                    }.plate()
                }
                VStack(alignment: .leading, spacing: 11) {
                    Text("About Spool").eyebrow()
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 9) {
                            BrandMark().frame(width: 22, height: 22)
                            Text("Spool 1.1.0").font(.headline)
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
            }.padding(.horizontal, 32).padding(.bottom, 36)
        }
        .alert("Disconnect TorBox?", isPresented: $disconnect) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { model.disconnect() }
        } message: {
            Text("This removes the saved key and pauses transfers from TorBox. Your videos and cloud files stay where they are.")
        }
    }
}
