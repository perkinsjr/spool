import SwiftUI
import UniformTypeIdentifiers

@main
struct SpoolApp: App {
    #if DEBUG
    @State private var model = WindowCheck.makeModel()
    #else
    @State private var model = AppModel()
    #endif
    var body: some Scene {
        Window("Spool", id: "main") {
            MainView().environment(model)
                .frame(minWidth: 965, minHeight: 640)
                .preferredColorScheme(.dark)
                .tint(.orangeRed)
                .onOpenURL { url in if url.isFileURL { model.openFiles([url]) } }
                .task {
                    await model.start()
                    #if DEBUG
                    await WindowCheck.run(model)
                    #endif
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1290, height: 848)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Video or Torrent…") { model.chooseMedia() }.keyboardShortcut("o")
                Button("Add Link…") { model.panel = .add(nil) }.keyboardShortcut("l")
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { model.navigate(.settings) }.keyboardShortcut(",")
            }
            CommandGroup(after: .textEditing) {
                Button("Find a Title") { model.focusSearch() }.keyboardShortcut("f")
                Button("Search Movies and TV Shows") { model.focusSearch() }.keyboardShortcut("k")
            }
            CommandMenu("Go") {
                Button("Back") { model.back() }.keyboardShortcut("[")
                    .disabled(model.detail == nil && model.query.isEmpty && model.playing == nil && model.libraryShowID == nil)
                Divider()
                ForEach(Array(Page.allCases.dropLast().enumerated()), id: \.element) { index, page in
                    Button(page.rawValue) { model.navigate(page) }.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
            }
        }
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
