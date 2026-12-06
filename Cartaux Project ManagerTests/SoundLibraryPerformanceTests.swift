import Testing
import SwiftUI
import AppKit
@testable import Cartaux_Project_Manager

@Suite(.serialized)
@MainActor
struct SoundLibraryPerformanceTests {
    private struct LibraryHost: View {
        let category: SoundFileCategory
        @FocusState private var searchFocused: Bool

        var body: some View {
            NavigationSplitView {
                Text("Sidebar")
            } detail: {
                ProjectColumns(mode: .library, projectWidth: .constant(320)) {
                    Text("Library")
                } detail: {
                    SoundLibraryView(category: category, isSearchFieldFocused: $searchFocused)
                }
            }
        }
    }

    @Test(arguments: [SoundFileCategory.music, .soundEffect])
    func openingLibraryOnlyBuildsVisibleAudioRows(category: SoundFileCategory) async throws {
        // A fresh manager keeps persistence disabled; this fixture never
        // loads or writes the user's media database or decodes audio files.
        let manager = MediaLibraryManager()
        let files = (0..<300).map { index in
            SoundFile(title: "Track \(index)", fileName: "\(index).wav", category: category,
                      artist: index.isMultiple(of: 2) ? "Artist" : nil,
                      genres: ["Electronic", "Ambient"], moods: ["Calm"], key: "C", bpm: 120,
                      duration: 180, waveformPeaks: Array(repeating: 0.5, count: 200))
        }
        switch category {
        case .music: manager.library.musicFiles = files
        case .soundEffect: manager.library.soundEffectFiles = files
        }
        let controller = KeyboardActionController()
        let view = NSHostingView(rootView: LibraryHost(category: category)
            .environment(manager).environment(controller))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        let start = CFAbsoluteTimeGetCurrent()
        window.contentView = view
        window.orderFront(nil)
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(250))
        view.layoutSubtreeIfNeeded()
        func anchors(in view: NSView) -> Int {
            (view is FileDragAnchorView ? 1 : 0) + view.subviews.reduce(0) { $0 + anchors(in: $1) }
        }
        let count = anchors(in: view)
        print("SOUND_LIBRARY_OPEN seconds=\(CFAbsoluteTimeGetCurrent() - start) audioRows=\(count) total=300")
        #expect(count > 0)
        #expect(count < 60, "Opening a tab must not instantiate the entire audio library")
    }
}
