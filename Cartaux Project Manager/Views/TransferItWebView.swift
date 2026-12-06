import SwiftUI
import WebKit

/// NEU (transfer.it-Upload-Feature): Bettet die SCHON EXISTIERENDE
/// `WKWebView` einer `TransferUploadSession` in den SwiftUI-Baum ein.
///
/// Der zentrale Punkt: `makeNSView` erzeugt KEINE neue WebView, sondern
/// hängt die vorhandene Instanz aus der Session in einen frischen Container
/// ein. Damit gilt:
/// - Das Panel auf-/zuklappen (oder das Projekt wechseln) baut zwar diesen
///   SwiftUI-Knoten neu auf, die WebView selbst bleibt aber exakt dieselbe
///   Instanz – Seite, JS-Kontext und laufende Netzwerk-Requests des Uploads
///   bleiben unangetastet.
/// - Es gibt bewusst KEIN `dismantleNSView`: Wird dieser Knoten entfernt,
///   soll die WebView NICHT abgeräumt werden. Sie gehört der Session,
///   nicht dieser View. Aufgeräumt wird ausschließlich in
///   `TransferUploadSession.teardown()` (also beim X-Button).
///
/// Der Container-`NSView` dazwischen ist Absicht: Er gibt SwiftUI eine
/// View, die es nach Belieben erzeugen und verwerfen darf, ohne dass dabei
/// jemals die WebView selbst zur Disposition steht.
struct TransferItWebView: NSViewRepresentable {

    let session: TransferUploadSession

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        attach(session.webView, to: container)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        // Beim Wechsel zwischen zwei Sessions (Projektwechsel bei offenem
        // Panel) kann in diesem Container noch die WebView der vorherigen
        // Session hängen – dann umhängen statt doppelt einbetten.
        guard session.webView.superview !== nsView else { return }
        nsView.subviews.forEach { $0.removeFromSuperview() }
        attach(session.webView, to: nsView)
    }

    private func attach(_ webView: WKWebView, to container: NSView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}
