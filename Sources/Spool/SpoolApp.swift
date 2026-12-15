import SwiftUI
import UniformTypeIdentifiers

private final class SpoolDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct SpoolApp: App {
    @NSApplicationDelegateAdaptor(SpoolDelegate.self) private var delegate
    @State private var pendingFile: URL?
    #if DEBUG
    @State private var model = WindowCheck.makeModel()
    #else
    @State private var model = AppModel()
    #endif
    var body: some Scene {
        Window("Spool", id: "main") {
            ZStack {
                if model.appLock.locked {
                    UnlockView(lock: model.appLock) { Task { await start() } }
                } else {
                    MainView().environment(model)
                }
            }
            .frame(minWidth: 965, minHeight: 640)
            .preferredColorScheme(.dark)
            .tint(.orangeRed)
            .onOpenURL { url in
                guard url.isFileURL else { return }
                if model.appLock.locked { pendingFile = url }
                else { model.openFiles([url]) }
            }
            .task { await start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1290, height: 848)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Video or Torrent…") { model.chooseMedia() }.keyboardShortcut("o").disabled(model.appLock.locked)
                Button("Add Link…") { model.panel = .add(nil) }.keyboardShortcut("l").disabled(model.appLock.locked)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.navigate(.settings) }.keyboardShortcut(",").disabled(model.appLock.locked)
            }
            CommandGroup(after: .textEditing) {
                Button("Find a Title") { model.focusSearch() }.keyboardShortcut("f").disabled(model.appLock.locked)
                Button("Search Movies and TV Shows") { model.focusSearch() }.keyboardShortcut("k").disabled(model.appLock.locked)
            }
            CommandMenu("Go") {
                Button("Back") { model.back() }.keyboardShortcut("[")
                    .disabled(model.appLock.locked || (model.detail == nil && model.query.isEmpty && model.playing == nil && model.libraryShowID == nil))
                Divider()
                ForEach(Array(Page.allCases.dropLast().enumerated()), id: \.element) { index, page in
                    Button(page.rawValue) { model.navigate(page) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }.disabled(model.appLock.locked)
            }
        }
    }

    private func start() async {
        await model.start()
        guard !model.appLock.locked, !Task.isCancelled else { return }
        if let url = pendingFile {
            pendingFile = nil
            model.openFiles([url])
        }
        #if DEBUG
        await WindowCheck.run(model)
        #endif
    }
}

extension AppModel {
    func chooseMedia(torrentOnly: Bool = false, videoOnly: Bool = false) {
        let open = NSOpenPanel()
        open.title = torrentOnly ? "Choose a torrent" : "Open media"
        open.allowsMultipleSelection = !torrentOnly
        open.canChooseDirectories = false
        var types = [UTType]()
        if !torrentOnly {
            types = [.movie, .video] + MediaFiles.videos.compactMap { UTType(filenameExtension: $0) }
        }
        if !videoOnly, let torrent = UTType(filenameExtension: "torrent") { types.append(torrent) }
        open.allowedContentTypes = types
        if open.runModal() == .OK { openFiles(open.urls) }
    }

    func chooseFolder() {
        let open = NSOpenPanel()
        open.title = "Save downloads to"
        open.canChooseFiles = false
        open.canChooseDirectories = true
        open.canCreateDirectories = true
        open.directoryURL = state.folder
        if open.runModal() == .OK, let folder = open.url {
            state.folder = folder
            save()
        }
    }

    func showFolder() {
        do {
            try FileManager.default.createDirectory(at: state.folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(state.folder)
        } catch { alert = HTTP.friendly(error) }
    }

    func focusSearch() {
        guard playing == nil, panel == nil else { return }
        detail = nil
        searchFocus = true
    }

    func back() {
        if playing != nil { playing = nil }
        else if detail != nil { detail = nil }
        else if query.isEmpty, libraryShowID != nil { libraryShowID = nil }
        else { query = ""; searchFocus = false }
    }
}
