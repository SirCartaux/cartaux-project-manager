//
//  ImageEditorWindowProbe.swift
//  Cartaux Project Manager
//
//  NEU (Bild-Werkstatt): Ermittelt das Fenster, in dem eine Ansicht liegt.
//
//  ⚠️ WARUM ES DAS BRAUCHT – und zwar zwingend:
//  Der Tastenbeobachter des Editors (`ImageEditorWindowView.installKeyMonitor`)
//  ist ein GLOBALER Beobachter: Er sieht JEDE Taste der App. Ohne eine
//  Zuordnung „gehört dieses Ereignis zu MEINEM Fenster?" würden bei zwei
//  offenen Editorfenstern beide Beobachter dasselbe Ereignis verarbeiten –
//  und die Rücknahme in Fenster B würde das Dokument in Fenster A verändern.
//  Genau das darf nicht passieren, und genau deshalb gibt es diesen Umweg:
//  SwiftUI stellt das umgebende `NSWindow` nicht bereit, eine AppKit-Ansicht
//  dagegen schon.
//
//  ⚠️ WARUM EINE BOX-KLASSE UND NICHT EIN EINFACHER `@State`-WERT:
//  Der Beobachter wird EINMAL eingerichtet und hält eine Kopie der Ansicht
//  fest. Ein einfacher `@State`-Wert wäre zu diesem Zeitpunkt noch leer und
//  bliebe in der Kopie für immer leer. Über eine Klasse (Referenztyp) liest
//  der Beobachter dagegen immer den AKTUELLEN Wert.
//

import SwiftUI
import AppKit

/// Hält das Fenster der Ansicht – als Referenz, damit spätere Setzungen auch
/// im bereits eingerichteten Tastenbeobachter ankommen.
@MainActor
final class ImageEditorWindowBox {
    weak var window: NSWindow?
}

/// Eine unsichtbare AppKit-Ansicht, die ihr Fenster meldet.
struct ImageEditorWindowProbe: NSViewRepresentable {

    let box: ImageEditorWindowBox

    func makeNSView(context: Context) -> NSView {
        ProbeView(box: box)
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ProbeView: NSView {
        private let box: ImageEditorWindowBox

        init(box: ImageEditorWindowBox) {
            self.box = box
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("nicht vorgesehen") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            box.window = window
        }
    }
}
