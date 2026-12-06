import AppKit
import SwiftUI

/// A local event monitor is app-wide; its project search must not be.
@MainActor
final class ProjectSearchInputScope {
    weak var view: NSView?

    func accepts(_ event: NSEvent, keyWindow: NSWindow?) -> Bool {
        guard let view, !view.isHiddenOrHasHiddenAncestor,
              let window = view.window, window === keyWindow,
              event.window === window,
              window.sheetParent == nil, window.attachedSheet == nil else { return false }
        // AppKit field editors also cover SwiftUI TextField/SecureField and
        // TextEditor. Leave deletion, spaces and arrows to them as well.
        let responder = window.firstResponder
        return !(responder is NSTextView || responder is NSTextField || responder is NSTextInputClient)
    }
}

struct ProjectSearchInputProbe: NSViewRepresentable {
    let scope: ProjectSearchInputScope

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        scope.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
