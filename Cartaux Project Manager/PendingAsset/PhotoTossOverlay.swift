//
//  PhotoTossOverlay.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit
// NEU (Bugfix „Parallax kommt nach dem Fensterwechsel nicht wieder"):
// Wird für `NotificationCenter.publisher(for:)` in den `.onReceive`-Aufrufen
// unten gebraucht (Beobachtung des Fenster-Fokus).
import Combine

/// NEU (Foto-Wurf-Feature, Phase 3 – Choreografie/Animation): Rein
/// darstellende Overlay-View, die eine von außen (später `ProjectDetailView`,
/// Phase 4) nach und nach befüllte Liste bereits fertig geladener
/// Thumbnails entgegennimmt und diese wie zufällig auf einen Tisch
/// geworfene Fotos entlang der unteren Kante staffeln/animieren lässt.
///
/// Kennt bewusst NICHT, woher die Bilder kommen (kein `ProjectManager`,
/// kein `AssetThumbnailProvider`, kein Dateisystem) – exakt dieselbe
/// Trennung von Zuständigkeiten wie bei `PendingAssetTileView` (reine
/// Anzeige) vs. `PendingExportTracker`/`ProjectManager` (Logik).
///
/// Rein dekorativ: `.allowsHitTesting(false)`, blockiert also nie Klicks
/// NEU (Performance, 2026-10-12): Der Zustand des Foto-Stapels – bewusst ein
/// beobachtetes OBJEKT statt zweier `@State` in `ProjectDetailView`.
///
/// ⚠️ WARUM (im Messprotokoll nachgewiesen): `images` wird beim Öffnen eines
/// Projekts **5–8 mal** von außen befüllt (ein Eintrag je fertigem Thumbnail,
/// siehe `ProjectDetailView.loadTossThumbnails`) und `hasScrolled` einmal beim
/// ersten Scrollen. Stand das als `@State` in `ProjectDetailView` UND wurde
/// dort im `body` gelesen (es musste ja als Parameter an `PhotoTossOverlay`
/// gereicht werden), wertete JEDER dieser Eingänge den KOMPLETTEN Body dieser
/// sehr großen View neu aus – Zeilen-Packung, alle sichtbaren Kacheln, deren
/// Breiten- und Rechteck-Messungen inklusive. Im Protokoll waren das bis zu
/// **10 komplette Kachel-Aufbauten pro Sekunde** direkt nach dem Öffnen eines
/// Projekts: genau die Ruckler, die man beim Weiterklicken sieht (die
/// Buchstaben-Sprunganimation der Projektliste bleibt dann stehen).
///
/// Jetzt liest NUR noch `PhotoTossOverlay` diesen Wert – ein neues Thumbnail
/// zeichnet damit nur noch den Stapel neu, nicht mehr die Projektansicht.
/// Genau dasselbe Muster wie `PhotoPileState` und die Info-Modus-Hülle in
/// `ProjectDetailView` (dort steht die Begründung ausführlich).
@MainActor
@Observable
final class PhotoTossModel {
    /// Von außen sukzessive befüllt – JEDES neu angehängte Bild löst im
    /// `PhotoTossOverlay` eine eigene "Wurf"-Animation aus.
    var images: [NSImage] = []
    /// NEU: Sobald die Asset-Liste gescrollt wurde – Signal an
    /// `PhotoTossOverlay`, sofort auszublenden (siehe `coversRealContent`).
    var hasScrolled = false
}

/// auf echte Assets darunter/darüber.
struct PhotoTossOverlay: View {

    /// GEÄNDERT (Performance, 2026-10-12): Das Objekt statt der beiden
    /// Wert-Parameter `images`/`coversRealContent` – siehe `PhotoTossModel`
    /// für den Grund. Gelesen wird es hier DRIN, damit ein neues Thumbnail
    /// nicht den Body von `ProjectDetailView` neu auswertet.
    let model: PhotoTossModel

    /// NEU: Sobald die zuletzt gelandete Kachel diese Zeit lang die letzte
    /// bleibt (kein weiteres Bild kommt hinzu), blenden alle Kacheln
    /// gemeinsam aus – siehe `scheduleAutoFadeIfNeeded()`. `nil`
    /// deaktiviert das automatische Ausblenden (Kacheln bleiben liegen,
    /// bis z.B. ein Projektwechsel `images` von außen leert).
    /// GEÄNDERT (Phase 4/5 – Feinschliff): 10 Minuten statt der
    /// ursprünglichen 6 Sekunden – die Kacheln sollen als dekoratives
    /// "Foto-Häufchen" deutlich länger liegen bleiben. Das deutlich
    /// kürzere, SOFORTIGE Ausblenden bei tatsächlicher Überdeckung echter
    /// Assets läuft separat über `coversRealContent` (siehe unten).
    var autoFadeAfter: Duration? = .seconds(600)

    /// NEU (Phase 4/5 – Feinschliff): Von außen (`ProjectDetailView`)
    /// gemeldet, sobald die Kacheln GERADE echte Projekt-Assets verdecken
    /// könnten – konkret: sobald in der darunterliegenden Asset-Liste
    /// gescrollt wurde. Die Kacheln kleben fix am unteren Rand der
    /// SICHTBAREN Detail-Ansicht (nicht am Ende des scrollbaren Inhalts,
    /// siehe `ProjectDetailView`), Scrollen ist deshalb der zuverlässigste,
    /// einfach zu messende Anhaltspunkt dafür, dass jetzt echter
    /// Asset-Inhalt unter der (rein dekorativen, `.allowsHitTesting(false)`)
    /// Foto-Fläche liegen könnte. Ein `true` hier blendet SOFORT aus, ohne
    /// auf `autoFadeAfter` zu warten.
    ///
    /// GEÄNDERT (Performance, 2026-10-12): liegt jetzt im `model` – siehe
    /// `PhotoTossModel`.
    private var coversRealContent: Bool { model.hasScrolled }

    /// NEU ("hinter Assets wandern"): Einmalig aufgerufen, sobald DIESE
    /// View selbst entschieden hat, dass der Stapel jetzt dauerhaft hinter
    /// die echten Asset-Kacheln gehört – entweder weil er 3 Sekunden lang
    /// unverändert "rumlag" (`scheduleSinkIfNeeded`) oder weil die Maus
    /// GERADE über ihm steht (`updateMouseOffset`, sofort). `ProjectDetailView`
    /// nutzt das nur, um seinerseits den `.zIndex(...)` umzuschalten – die
    /// komplette Entscheidungslogik samt Fade-Übergang bleibt hier gekapselt,
    /// genau wie bei jedem anderen Callback in diesem Projekt (z.B.
    /// `ProjectFolderWatcher.onFileAppeared`).
    var onSinkBehindAssets: (() -> Void)? = nil

    /// Kantenlänge der quadratischen "Polaroid"-Kachel.
    // GEÄNDERT (Feinschliff): 150 statt 110 – größere Kacheln, besser
    // erkennbare Vorschaubilder.
    private let tileSize: CGFloat = 150

    @State private var tiles: [TossedTile] = []
    @State private var isFadedOut = false
    @State private var fadeTask: Task<Void, Never>?
    // NEU (Feinschliff, Überdeckungs-Vermeidung): Zuletzt gemessene Größe
    // des verfügbaren Bereichs – wird nur für die Positions-Wahl in
    // `pickNonOverlappingPosition(...)` gebraucht (siehe dort), NICHT für
    // das eigentliche Layout selbst (das läuft weiterhin direkt über den
    // `GeometryReader` in `body`). `appendAndAnimate` läuft außerhalb
    // dieses `GeometryReader`-Scopes (ausgelöst durch `.onChange`), daher
    // dieser kleine `@State`-Zwischenspeicher.
    @State private var containerSize: CGSize = .zero
    // MARK: - Maus-Parallax

    /// NEU (Maus-Parallax): Mausposition innerhalb des Fensters,
    /// normalisiert auf -1...1 je Achse (0/0 = Fenstermitte). Wird per
    /// `NSEvent`-Monitor aktualisiert (siehe `startMouseTrackingIfNeeded`)
    /// statt über SwiftUIs `.onContinuousHover`, weil Letzteres durch das
    /// weiter unten gesetzte `.allowsHitTesting(false)` auf dieser gesamten
    /// View NICHT feuern würde – ein `NSEvent`-Monitor ist davon
    /// unabhängig und blockiert dabei selbst (da er Events nur mitliest,
    /// nie konsumiert) auch keine Klicks auf darunterliegende Inhalte.
    @State private var mouseOffsetFraction: CGSize = .zero
    @State private var mouseMoveMonitor: Any?
    /// NEU ("hinter Assets wandern"): Referenz auf den unsichtbaren
    /// `WindowAccessor`-NSView – wird zusätzlich zum reinen
    /// Fenster-Zugriff gebraucht, um per `convert(_:to: nil)` die EIGENE
    /// Fläche in Fenster-Koordinaten zu bestimmen (siehe `updateMouseOffset`),
    /// um zu erkennen, ob die Maus gerade über dem Stapel steht.
    @State private var trackedNSView: NSView?
    /// NEU (Bugfix): Fenster, dem wir `acceptsMouseMovedEvents` angeschaltet
    /// haben, plus dessen VORHERIGER Wert. Ohne das Zurücksetzen blieb das
    /// Fenster nach dem Ausblenden des Stapels dauerhaft im "Mausbewegungen
    /// melden"-Modus – AppKit erzeugt dann FÜR JEDE Mausbewegung im ganzen
    /// Fenster ein `mouseMoved`-Event, das durch die komplette Responder-
    /// Kette läuft, obwohl der Effekt längst unsichtbar ist. Der vorherige
    /// Wert wird gemerkt, damit wir eine Einstellung, die jemand ANDERES
    /// gesetzt hat, nicht überschreiben.
    @State private var trackedWindow: NSWindow?
    @State private var previousAcceptsMouseMovedEvents: Bool?

    /// NEU (Bugfix „Parallax kommt nach dem Fensterwechsel nicht wieder"):
    /// Die beiden Benachrichtigungen, die ein Zurückkehren in die App
    /// ankündigen – bewusst als `static let` und nicht direkt im
    /// `.onReceive`-Aufruf erzeugt. `body` wird während des Parallax bei JEDER
    /// Mausbewegung neu ausgewertet (bis zu 40-mal pro Sekunde, siehe
    /// `applyMouseLocation`); dort erzeugte Publisher wären jedes Mal neue
    /// Objekte samt neuer Anmeldung bei der Benachrichtigungszentrale.
    ///
    /// WICHTIG: Beide dienen AUSSCHLIESSLICH dem sofortigen Ausrichten des
    /// Stapels auf die aktuelle Mausposition (siehe
    /// `alignTilesWithCurrentMousePosition`). Sie schalten das Tracking NICHT
    /// ein oder aus – ein Aus-Schalter wäre eine Stelle mehr, an der der
    /// Effekt hängen bleiben kann (siehe `armMouseTrackingIfPossible`).
    private static let windowBecameKeyPublisher = NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
    private static let appBecameActivePublisher = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    /// Kantenlänge, um die eine Kachel bei `parallaxStrength == 1`
    /// maximal von der Maus "angezogen" wird.
    private let maxParallaxOffset: CGFloat = 16

    // MARK: - "Hinter Assets wandern"

    /// NEU: Einweg-Schalter – sobald einmal `true`, bleibt es das für den
    /// Rest der Lebenszeit dieser View-Instanz (analog zu `isFadedOut`
    /// oben). Verhindert, dass `triggerSink()` mehrfach anläuft bzw.
    /// `onSinkBehindAssets` mehrfach feuert.
    ///
    /// GEÄNDERT (auf Wunsch): Steuert AUSSCHLIESSLICH die Ebene („liegt der
    /// Stapel hinter den Asset-Kacheln?") und hat mit dem Parallax-Effekt
    /// nichts mehr zu tun. Vorher beendete das Wandern auch die
    /// Mausverfolgung – der Effekt war dann für immer aus, obwohl die Fotos
    /// in den Lücken zwischen den Kacheln weiterhin zu sehen sind. Gewünscht
    /// ist aber: Hinter den Assets liegen ist in Ordnung, bewegen müssen sie
    /// sich trotzdem, solange das Fenster aktiv ist.
    @State private var isSunkBehindAssets = false
    /// NEU: Timer, der 3 Sekunden nach der zuletzt gelandeten Kachel
    /// `triggerSink()` auslöst, falls die Maus den Stapel bis dahin nicht
    /// schon selbst (sofort) ausgelöst hat. Analog zu `fadeTask` oben,
    /// nur deutlich kürzer und mit anderer Wirkung (hinter Assets wandern
    /// statt komplett ausblenden).
    @State private var sinkTask: Task<Void, Never>?
    private let sinkAfterIdle: Duration = .seconds(3)

    /// Eine einzelne, bereits "geworfene" Kachel samt ihrer beim Anhängen
    /// EINMALIG gewürfelten Ziel-Parameter (werden absichtlich `let`
    /// gehalten – nur `isLanded` darf sich später noch ändern).
    private struct TossedTile: Identifiable {
        let id = UUID()
        let image: NSImage
        /// 0...1, relativ zur verfügbaren Breite – horizontale Position.
        let horizontalOffsetFraction: CGFloat
        /// GEÄNDERT (Feinschliff, Überdeckungs-Vermeidung): Zufällige
        /// Streuung der Höhe – Bereich jetzt deutlich größer (±45 statt
        /// vorher ±12, siehe `pickNonOverlappingPosition`), damit die
        /// Kacheln nicht wie eine exakte Reihe wirken, sondern wie lose
        /// hingeworfen, UND damit beim Überdeckungs-Check genug vertikaler
        /// Spielraum zur Verfügung steht.
        let verticalJitter: CGFloat
        let rotationDegrees: Double
        /// NEU (Maus-Parallax): Einmalig gewürfelter Faktor, um wie stark
        /// GENAU DIESE Kachel der Maus folgt – 0.4...1.0, siehe
        /// `appendAndAnimate`. Sorgt dafür, dass sich nicht alle Kacheln im
        /// exakten Gleichschritt bewegen, sondern manche merklich mehr,
        /// manche kaum – das macht den Effekt lebendig statt wie eine
        /// einzige, starre Fläche.
        let parallaxStrength: CGFloat
        var isLanded: Bool = false
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                ForEach(tiles) { tile in
                    tileView(for: tile, containerWidth: geometry.size.width, containerHeight: geometry.size.height)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottomLeading)
            // NEU (Feinschliff, Überdeckungs-Vermeidung): Größe für
            // `pickNonOverlappingPosition(...)` festhalten (siehe
            // `containerSize` oben) – `appendAndAnimate` selbst hat
            // keinen direkten Zugriff auf `geometry`.
            .onAppear {
                containerSize = geometry.size
            }
            .onChange(of: geometry.size) { _, newSize in
                containerSize = newSize
            }
        }
        .opacity(isFadedOut ? 0 : 1)
        .animation(.easeOut(duration: 1.2), value: isFadedOut)
        .allowsHitTesting(false)
        .onChange(of: model.images.count) { oldCount, newCount in
            guard newCount > oldCount else { return }
            for image in model.images[oldCount..<newCount] {
                appendAndAnimate(image: image)
            }
        }
        // NEU (Phase 4/5 – Feinschliff): Sobald `ProjectDetailView` meldet,
        // dass gerade gescrollt wurde (= echte Assets könnten jetzt unter
        // den Kacheln liegen), sofort ausblenden statt die vollen 10
        // Minuten aus `autoFadeAfter` abzuwarten. Reagiert bewusst nur auf
        // den Wechsel `false -> true` (nicht umgekehrt) – ist einmal
        // ausgeblendet, soll es dabei bleiben, bis der nächste
        // Projektwechsel `images` von außen leert und die Kacheln dadurch
        // ohnehin komplett neu aufgebaut werden.
        .onChange(of: coversRealContent) { _, newValue in
            guard newValue else { return }
            triggerImmediateFade()
        }
        .onDisappear {
            fadeTask?.cancel()
            sinkTask?.cancel()
            stopMouseTracking()
        }
        // NEU (Maus-Parallax / "hinter Assets wandern"): Unsichtbarer
        // Hilfs-View, um einmalig an `NSView` UND `NSWindow` zu kommen
        // (SwiftUI bietet dafür keinen direkten API-Zugriff) – siehe
        // `WindowAccessor` unten. Liegt bewusst als `.background(...)`
        // INNERHALB dieser View, damit er das weiter oben gesetzte
        // `.allowsHitTesting(false)` ganz normal mit-erbt und selbst
        // garantiert nie klickbar wird.
        .background(
            WindowAccessor { view, window in
                // GEÄNDERT: Nur schreiben, wenn sich wirklich etwas ändert.
                // `WindowAccessor.updateNSView` feuert bei JEDER
                // SwiftUI-Aktualisierung – während des Parallax also bis zu
                // 40-mal pro Sekunde. Eine Zuweisung desselben Werts an
                // einen `@State`-Wert löst hier eine weitere Runde aus.
                if trackedNSView !== view { trackedNSView = view }
                startMouseTrackingIfNeeded(window: window)
            }
        )
        // NEU (Bugfix „Parallax kommt nach dem Fensterwechsel nicht
        // wieder"): Kommt man in die App zurück, wird der Stapel einmalig
        // auf die AKTUELLE Mausposition ausgerichtet.
        //
        // WARUM DAS NÖTIG IST: Während die App nicht vorne war, gab es keine
        // `mouseMoved`-Events (AppKit liefert sie nur an das aktive Fenster) –
        // der Stapel steht also noch auf dem Stand von vor dem Wechsel und
        // würde sichtbar falsch liegen, bis die Maus das nächste Mal bewegt
        // wird. Danach läuft alles wieder von selbst, weil der Monitor die
        // ganze Zeit registriert bleibt.
        //
        // BEWUSST KEIN AUS-SCHALTER: Ein früherer Versuch hat beim Verlassen
        // der App das Tracking beendet und beim Zurückkehren wieder
        // angemeldet. Das war unnötig fehleranfällig – blieb die
        // „ich bin wieder da"-Meldung aus (sie kommt nicht in jeder
        // Rückkehr-Situation), blieb der Effekt dauerhaft aus. Der Monitor
        // darf deshalb einfach weiterlaufen: Solange die App nicht vorne ist,
        // liefert AppKit ohnehin keine einzige `mouseMoved`-Meldung, es wird
        // also nichts gerechnet. Die eingesparten Ressourcen sind damit genau
        // dieselben – nur ohne die Möglichkeit, hängen zu bleiben.
        .onReceive(Self.windowBecameKeyPublisher) { notification in
            guard let window = notification.object as? NSWindow else { return }
            guard window === trackedWindow else { return }
            resumeAfterReturningToApp()
        }
        // Zweiter Weg für dieselbe Sache: Beim Zurückkehren per ⌘-Tab oder
        // Dock-Klick wird nicht in jedem Fall das FENSTER neu zum Hauptfenster
        // – die App kann auch direkt wieder aktiv werden.
        .onReceive(Self.appBecameActivePublisher) { _ in
            resumeAfterReturningToApp()
        }
    }

    /// Bild + weißer Rahmen als wiederverwendbare "Polaroid"-Basis-Einheit.
    ///
    /// GEÄNDERT (Performance, "Ruckeln über den Thumbnails"): Die Optik
    /// wird nicht mehr aus mehreren Ebenen zusammengesetzt, sondern ist
    /// bereits FERTIG in `image` eingebrannt (siehe
    /// `makePolaroidImage(from:pointSize:)` in `appendAndAnimate`).
    ///
    /// Warum das zählt: Vorher bestand JEDE Foto-Kachel aus
    /// `Image` + `.clipShape(...)` + `.overlay(stroke)` + `.shadow(...)`.
    /// `clipShape` und `shadow` sind jeweils EIGENE Offscreen-Pässe – die
    /// Kachel lag damit pro Frame zweimal im Zwischenpuffer, und da sie
    /// während der ganzen Lande-Animation und beim Maus-Parallax in
    /// Bewegung ist, wurde das jeden Frame neu gerechnet. Zusammen mit den
    /// darüberliegenden Asset-Kacheln (die ebenfalls transformiert und mit
    /// Schatten versehen sind) war das der teure Teil genau dort, wo sich
    /// beide überlagern.
    ///
    /// Jetzt: ein einziges Bild + ein Schatten = EIN Offscreen-Pass.
    @ViewBuilder
    private func polaroidBase(image: NSImage) -> some View {
        Image(nsImage: image)
            .smoothlyScaled()
            .resizable()
            .frame(width: tileSize, height: tileSize)
    }

    /// NEU (Performance): Rendert die "Polaroid"-Optik EINMALIG in ein
    /// fertiges Bitmap: abgerundete Ecken (entspricht dem früheren
    /// `.clipShape`), formatfüllendes Bild (entspricht
    /// `.aspectRatio(.fill)`) und der weiße Rand (entspricht dem früheren
    /// `.overlay(stroke)`).
    ///
    /// Bewusst 2x-Auflösung, damit die Kachel auch auf Retina-Displays
    /// scharf bleibt – die Punktgröße bleibt trotzdem `pointSize`.
    ///
    /// Schlägt das Bitmap fehl (z. B. aus Speichergründen), wird das
    /// Originalbild unverändert zurückgegeben: dann fehlt lediglich der
    /// weiße Rand, es stürzt nichts ab.
    private static func makePolaroidImage(from image: NSImage, pointSize: CGFloat) -> NSImage {
        let cornerRadius: CGFloat = 4
        let borderWidth: CGFloat = 1.5
        let scale: CGFloat = 2
        let pixels = Int(pointSize * scale)

        guard pixels > 0,
              let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixels,
                pixelsHigh: pixels,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .calibratedRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ),
              let context = NSGraphicsContext(bitmapImageRep: bitmap)
        else { return image }

        // WICHTIG (BUGFIX "Vorschauen sind plötzlich viel kleiner"): Der
        // Grafikkontext eines `NSBitmapImageRep` rechnet in PIXELN, nicht in
        // Punkten – auch wenn man `size` vorher in Punkten setzt. Vorher
        // wurde hier mit `pointSize` (150) in ein 300x300-Pixel-Bitmap
        // gezeichnet: Das Bild landete dadurch nur im UNTEREN LINKEN VIERTEL
        // der Fläche, der Rest blieb transparent – die Vorschau wirkte
        // entsprechend viel kleiner, obwohl der Rahmen weiter 150pt maß.
        //
        // Deshalb wird jetzt durchgehend in PIXEL-Einheiten gezeichnet und
        // das Bitmap erst am ENDE als 2x-Bild deklariert (siehe unten).
        let canvas = pointSize * scale

        bitmap.size = NSSize(width: canvas, height: canvas)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context

        let fullRect = NSRect(x: 0, y: 0, width: canvas, height: canvas)
        let roundedPath = NSBezierPath(
            roundedRect: fullRect,
            xRadius: cornerRadius * scale,
            yRadius: cornerRadius * scale
        )
        roundedPath.addClip()

        let sourceSize = image.size
        if sourceSize.width > 0, sourceSize.height > 0 {
            // `.aspectRatio(contentMode: .fill)`: so weit vergrößern, bis
            // BEIDE Seiten die Zielgröße abdecken, und mittig zentrieren –
            // der Überstand wird vom Clip abgeschnitten.
            let fillScale = max(canvas / sourceSize.width, canvas / sourceSize.height)
            let drawnSize = NSSize(width: sourceSize.width * fillScale, height: sourceSize.height * fillScale)
            image.draw(in: NSRect(
                x: (canvas - drawnSize.width) / 2,
                y: (canvas - drawnSize.height) / 2,
                width: drawnSize.width,
                height: drawnSize.height
            ))
        }

        // Weißer Rand wie beim früheren `.overlay(RoundedRectangle().stroke(...))`.
        // `.inset(by:)` um die halbe Linienbreite, damit der Rand komplett
        // INNERHALB des Clips liegt und nicht zur Hälfte abgeschnitten wird.
        NSColor.white.setStroke()
        let borderPath = NSBezierPath(
            roundedRect: fullRect.insetBy(dx: borderWidth * scale / 2, dy: borderWidth * scale / 2),
            xRadius: cornerRadius * scale,
            yRadius: cornerRadius * scale
        )
        borderPath.lineWidth = borderWidth * scale
        borderPath.stroke()

        NSGraphicsContext.restoreGraphicsState()

        // Erst JETZT als 2x-Bild deklarieren: 300x300 Pixel für 150pt.
        bitmap.size = NSSize(width: pointSize, height: pointSize)

        let result = NSImage(size: NSSize(width: pointSize, height: pointSize))
        result.addRepresentation(bitmap)
        return result
    }

    @ViewBuilder
    private func tileView(for tile: TossedTile, containerWidth: CGFloat, containerHeight: CGFloat) -> some View {
        // "Von oben betrachtet" braucht keine 3D-Perspektive – die
        // zufällige Rotation + horizontale Streuung + die kleine
        // Höhen-Streuung reichen aus, um den "wie hingeworfen"-Eindruck zu
        // erzeugen (leichtes Überlappen der Kacheln ist dabei erwünscht,
        // keine Kollisionserkennung nötig).
        //
        // GEÄNDERT (Lesbarkeit über echten Buttons – vereinfacht): Es gibt
        // hier bewusst KEINEN Blur-/Dunkel-/Masken-Mechanismus mehr, der
        // versucht, pro Kachel zu erkennen, ob sie gerade einen echten
        // Asset-Button überdeckt. Die Lesbarkeit wird stattdessen auf der
        // ANDEREN Seite gelöst: `AssetItemView` (siehe ProjectDetailView)
        // legt selbst eine deckende, hintergrundfarbene Fläche hinter
        // seinen eigenen Inhalt, die exakt denselben Hover-/Lift-
        // Animationen folgt wie der Button. Diese Kachel-View hier muss
        // deshalb gar nichts mehr über echte Buttons wissen.
        let parallaxOffset = CGSize(
            width: mouseOffsetFraction.width * maxParallaxOffset * tile.parallaxStrength,
            height: mouseOffsetFraction.height * maxParallaxOffset * tile.parallaxStrength
        )

        polaroidBase(image: tile.image)
            .rotationEffect(.degrees(tile.rotationDegrees))
            .shadow(
                color: .black.opacity(tile.isLanded ? 0.25 : 0.35),
                radius: tile.isLanded ? 4 : 12,
                y: tile.isLanded ? 2 : 16
            )
            // NEU (Maus-Parallax): SwiftUIs eingebaute Offset-
            // Interpolation federt butterweich zur Maus, ohne dass `body`
            // dafür zwischenzeitlich neu aufgerufen werden muss.
            .offset(parallaxOffset)
            .animation(.spring(response: 0.5, dampingFraction: 0.7), value: mouseOffsetFraction)
            .offset(
                x: tile.horizontalOffsetFraction * max(containerWidth - tileSize, 0),
                // Start: weit unterhalb des sichtbaren Bereichs (fliegt von
                // unten rein). Ziel: knapp oberhalb der unteren Kante statt
                // exakt AUF ihr, damit die Kachel nicht am Bildrand
                // "abgeschnitten" wirkt.
                y: tile.isLanded ? -(20 + tile.verticalJitter) : containerHeight + tileSize + 40
            )
            // GEÄNDERT (Feinschliff, kein Bounce mehr): Reines,
            // bounce-freies Ease-out statt der vorherigen Federkurve –
            // "erst schnell, dann langsamer", aber ohne das Überschwingen
            // am Ende ("plumpst" nicht mehr sichtbar nach).
            .animation(.timingCurve(0.1, 0.85, 0.3, 1.0, duration: 0.7), value: tile.isLanded)
    }

    /// NEU: Fügt eine neue Kachel mit einmalig gewürfelten Positions-/
    /// Rotationswerten hinzu und startet nach einer kurzen, von der
    /// bisherigen Kachel-Anzahl abhängigen Verzögerung ihre Lande-Animation
    /// (`isLanded = true`).
    ///
    /// Diese künstliche Staffelung sorgt für das "nacheinander"-Gefühl auch
    /// dann, wenn mehrere Thumbnails praktisch gleichzeitig fertig werden
    /// (z.B. bei warmem `AssetThumbnailProvider`-Cache) – ohne sie würden
    /// in diesem Fall alle Kacheln gleichzeitig hereinfliegen.
    private func appendAndAnimate(image: NSImage) {
        let delayIndex = tiles.count
        // GEÄNDERT (Feinschliff, Überdeckungs-Vermeidung): Statt komplett
        // frei gewürfelter Position (die bei zufälligem Pech zwei Kacheln
        // fast deckungsgleich übereinander landen lassen konnte) wird jetzt
        // gezielt eine Position gesucht, die KEINE bereits platzierte
        // Kachel zu mehr als 15% überdeckt – siehe
        // `pickNonOverlappingPosition(...)` unten. Bleibt trotzdem
        // zufällig (kein Raster!), da innerhalb der erlaubten Positionen
        // weiterhin gewürfelt wird.
        let position = pickNonOverlappingPosition()
        let newTile = TossedTile(
            // NEU (Performance): Die komplette Polaroid-Optik wird HIER,
            // einmalig beim Anlegen der Kachel, in das Bild eingebrannt –
            // siehe `makePolaroidImage(from:pointSize:)` und die Doku an
            // `polaroidBase`.
            image: Self.makePolaroidImage(from: image, pointSize: tileSize),
            horizontalOffsetFraction: position.horizontalOffsetFraction,
            verticalJitter: position.verticalJitter,
            rotationDegrees: Double.random(in: -18...18),
            parallaxStrength: CGFloat.random(in: 0.4...1.0)
        )
        tiles.append(newTile)
        let tileID = newTile.id

        Task {
            let baseDelayMS = delayIndex * 180
            let jitterMS = Int.random(in: -40...40)
            let delayMS = max(baseDelayMS + jitterMS, 0)
            try? await Task.sleep(for: .milliseconds(delayMS))
            guard let tileIndex = tiles.firstIndex(where: { $0.id == tileID }) else { return }
            tiles[tileIndex].isLanded = true
            scheduleAutoFadeIfNeeded()
            scheduleSinkIfNeeded()
        }
    }

    /// NEU (Feinschliff, Überdeckungs-Vermeidung): Berechnet das finale
    /// Ruhe-Rechteck einer Kachel (in normalen Top-Down-Koordinaten,
    /// Ursprung oben links) aus ihren gewürfelten Positions-Parametern –
    /// exakt dieselbe Umrechnung wie das `.offset(...)` in `tileView(...)`
    /// unten (bottomLeading-Ausrichtung + Offset), nur eben als reines
    /// `CGRect` für den Überdeckungs-Check statt als tatsächliches Layout.
    private func restingRect(horizontalOffsetFraction: CGFloat, verticalJitter: CGFloat, in containerSize: CGSize) -> CGRect {
        let x = horizontalOffsetFraction * max(containerSize.width - tileSize, 0)
        let y = containerSize.height - tileSize - (20 + verticalJitter)
        return CGRect(x: x, y: y, width: tileSize, height: tileSize)
    }

    /// NEU (Feinschliff, Überdeckungs-Vermeidung): Würfelt bis zu 40
    /// Kandidaten-Positionen (weiterhin echt zufällig, KEIN Raster) und
    /// nimmt die erste, bei der KEINE bereits platzierte Kachel zu mehr als
    /// 15% ihrer eigenen Fläche überdeckt würde. Findet sich in 40
    /// Versuchen keine passende Position (z.B. weil der sichtbare Bereich
    /// schon sehr voll mit Kacheln ist), wird ersatzweise der Kandidat mit
    /// der geringsten schlimmsten Überdeckung verwendet – lieber ein
    /// kleiner Kompromiss als eine Endlosschleife oder ein Absturz.
    ///
    /// Der vertikale Streubereich ist bewusst deutlich größer als die
    /// horizontale Kachelbreite eng zulassen würde (±45 statt der
    /// ursprünglichen ±12) – das gibt dem Algorithmus genug Spielraum, auch
    /// bei mehreren Kacheln noch überdeckungsarme Positionen zu finden,
    /// UND lässt die Kacheln dadurch zusätzlich weniger wie eine exakte
    /// Reihe wirken.
    private func pickNonOverlappingPosition() -> (horizontalOffsetFraction: CGFloat, verticalJitter: CGFloat) {
        func randomCandidate() -> (horizontalOffsetFraction: CGFloat, verticalJitter: CGFloat) {
            (CGFloat.random(in: 0...1), CGFloat.random(in: -45...45))
        }

        // Layout-Größe noch nicht bekannt (z.B. die allererste Kachel,
        // bevor der GeometryReader in `body` überhaupt einmal gerendert
        // hat) -> ein Überdeckungs-Check ergäbe keinen Sinn, einfach rein
        // zufällig wie bisher.
        guard containerSize.width > tileSize, containerSize.height > 0 else {
            return randomCandidate()
        }

        let existingRects = tiles.map {
            restingRect(horizontalOffsetFraction: $0.horizontalOffsetFraction, verticalJitter: $0.verticalJitter, in: containerSize)
        }
        guard !existingRects.isEmpty else {
            return randomCandidate()
        }

        let maxAllowedOverlapFraction: CGFloat = 0.15
        let tileArea = tileSize * tileSize

        var bestCandidate = randomCandidate()
        var bestWorstOverlapFraction: CGFloat = .greatestFiniteMagnitude

        for _ in 0..<40 {
            let candidate = randomCandidate()
            let candidateRect = restingRect(horizontalOffsetFraction: candidate.horizontalOffsetFraction, verticalJitter: candidate.verticalJitter, in: containerSize)

            var worstOverlapFraction: CGFloat = 0
            for existingRect in existingRects {
                let intersection = candidateRect.intersection(existingRect)
                guard !intersection.isNull else { continue }
                let overlapFraction = (intersection.width * intersection.height) / tileArea
                worstOverlapFraction = max(worstOverlapFraction, overlapFraction)
            }

            if worstOverlapFraction <= maxAllowedOverlapFraction {
                return candidate
            }
            if worstOverlapFraction < bestWorstOverlapFraction {
                bestWorstOverlapFraction = worstOverlapFraction
                bestCandidate = candidate
            }
        }

        return bestCandidate
    }

    /// NEU: Startet (bzw. verschiebt) den Auto-Fade-Timer neu, sobald eine
    /// Kachel gelandet ist. Wird bewusst bei JEDER gelandeten Kachel neu
    /// aufgerufen (nicht nur einmal am Ende), damit eine später als
    /// erwartet eintreffende Kachel (z.B. ein langsam ladendes
    /// Video-Thumbnail) den Countdown zuverlässig neu startet, statt mitten
    /// in der eigenen Lande-Animation schon wieder auszublenden.
    private func scheduleAutoFadeIfNeeded() {
        guard let autoFadeAfter else { return }
        fadeTask?.cancel()
        fadeTask = Task {
            try? await Task.sleep(for: autoFadeAfter)
            guard !Task.isCancelled else { return }
            isFadedOut = true
            stopMouseTracking()
        }
    }

    /// NEU (Phase 4/5 – Feinschliff): Bricht einen eventuell noch
    /// laufenden Auto-Fade-Timer ab und blendet sofort aus – genutzt, wenn
    /// `coversRealContent` von außen `true` meldet (siehe `onChange` oben).
    /// Eigene, kleine Funktion statt die zwei Zeilen inline im `onChange`
    /// zu wiederholen, damit ein künftiger dritter Auslöser (z.B. ein
    /// manueller "Ausblenden"-Button) dieselbe Logik mitnutzen kann.
    private func triggerImmediateFade() {
        fadeTask?.cancel()
        fadeTask = nil
        isFadedOut = true
        // GEÄNDERT (Bugfix): Ausgeblendet = unsichtbar = Tracking sinnlos.
        // Beendet den `mouseMoved`-Monitor UND gibt
        // `acceptsMouseMovedEvents` am Fenster wieder frei.
        stopMouseTracking()
    }

    // MARK: - Maus-Parallax

    /// NEU: Registriert einen App-lokalen Event-Monitor für `mouseMoved`.
    /// Setzt zusätzlich `window.acceptsMouseMovedEvents`, da Fenster
    /// standardmäßig KEINE `mouseMoved`-Events erzeugen, solange nicht
    /// irgendeine Komponente das explizit anschaltet.
    ///
    /// GEÄNDERT (Bugfix „Parallax kommt nach dem Fensterwechsel nicht
    /// wieder"): Macht jetzt nur noch zweierlei – das Fenster merken und die
    /// eigentliche Anmeldung an `armMouseTrackingIfPossible()` übergeben.
    /// Vorher steckte beides in dieser einen Funktion; das Merken muss aber
    /// AUCH dann passieren, wenn gerade nicht angemeldet wird (der Stapel
    /// liegt hinter den Assets), damit beim späteren Wiederaufnehmen eine
    /// Fensterreferenz vorhanden ist.
    private func startMouseTrackingIfNeeded(window: NSWindow) {
        trackedWindow = window
        armMouseTrackingIfPossible()
    }

    /// NEU: Meldet den Monitor beim System an und schaltet dem Fenster die
    /// Mausbewegungs-Meldungen ein. No-Op, wenn bereits einer läuft oder wenn
    /// der Stapel ausgeblendet ist (dann ist er unsichtbar, Bewegung wäre
    /// reine Verschwendung).
    ///
    /// BEWUSST OHNE FOKUS-PRÜFUNG: Ein Zwischenstand prüfte hier zusätzlich
    /// `window.isKeyWindow` und meldete bei inaktivem Fenster gar nicht erst
    /// an. Das hat den Effekt in der Praxis vollständig lahmgelegt. Die
    /// Prüfung ist auch gar nicht nötig: Ist das Fenster nicht aktiv, liefert
    /// AppKit ohnehin keine `mouseMoved`-Events – eine angemeldete
    /// Überwachung, die nichts bekommt, kostet nichts.
    ///
    /// GEÄNDERT (auf Wunsch): `isSunkBehindAssets` spielt hier KEINE Rolle
    /// mehr – auch hinter den Asset-Kacheln soll sich der Stapel bewegen.
    private func armMouseTrackingIfPossible() {
        guard !isFadedOut else { return }
        guard let window = trackedWindow else { return }

        // GEÄNDERT (Bugfix „Parallax kommt nach dem Fensterwechsel nicht
        // wieder"): Diese Fenstereinstellung wird jetzt bei JEDEM Anlauf
        // geprüft und bei Bedarf gesetzt – vorher genau einmal beim ersten
        // Anmelden. Sie ist der Schalter, ohne den AppKit überhaupt keine
        // Mausbewegungen meldet; ein einmal gesetzter Wert ist nach einem
        // Fokuswechsel nicht mehr verlässlich.
        //
        // Der `if`-Guard hält das trotzdem billig: `armMouseTrackingIfPossible`
        // wird über `WindowAccessor` bei jeder SwiftUI-Aktualisierung
        // aufgerufen – während des Parallax also bis zu 40-mal pro Sekunde.
        // Geschrieben wird nur, wenn der Wert tatsächlich `false` ist.
        //
        // Der Ausgangswert wird beim ERSTEN Mal gemerkt – auf ihn stellt
        // `stopMouseTracking` am Ende wieder zurück, damit eine Einstellung,
        // die jemand anderes gesetzt hat, nicht überschrieben bleibt.
        if !window.acceptsMouseMovedEvents {
            if previousAcceptsMouseMovedEvents == nil {
                previousAcceptsMouseMovedEvents = window.acceptsMouseMovedEvents
            }
            window.acceptsMouseMovedEvents = true
        }

        guard mouseMoveMonitor == nil else { return }
        mouseMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            // Bewusst nur den eigenen `window`-Fall behandeln – bei
            // mehreren offenen Fenstern soll sich der Foto-Haufen NICHT
            // nach Mausbewegungen in einem ANDEREN Fenster ausrichten.
            if event.window === window {
                updateMouseOffset(with: event, in: window)
            }
            // Event unverändert zurückgeben: Wir lesen hier nur mit, wir
            // konsumieren nichts – Klicks/andere Handler laufen exakt wie
            // ohne diesen Monitor weiter.
            return event
        }
    }

    /// NEU (Bugfix „Parallax kommt nach dem Fensterwechsel nicht wieder"):
    /// Alles, was beim Zurückkehren in die App zu tun ist – anmelden (falls
    /// nötig) und sofort ausrichten. Gemeinsamer Pfad für die beiden
    /// Benachrichtigungen in `body`, damit sie nicht auseinanderlaufen
    /// können.
    private func resumeAfterReturningToApp() {
        armMouseTrackingIfPossible()
        alignTilesWithCurrentMousePosition()
    }

    // MARK: - Zurückkehren in die App

    /// NEU: Richtet den Stapel einmalig auf die AKTUELLE Mausposition aus.
    ///
    /// Wird aufgerufen, wenn das Fenster wieder das aktive wird oder die App
    /// wieder in den Vordergrund kommt (siehe die beiden `.onReceive`-Aufrufe
    /// in `body`).
    ///
    /// WARUM DAS NÖTIG IST: Während das Fenster inaktiv war, gab es keine
    /// `mouseMoved`-Events – der Stapel steht also noch auf dem Stand von vor
    /// dem Fensterwechsel. Ohne diesen Aufruf würde er sichtbar falsch liegen,
    /// bis die Maus das nächste Mal bewegt wird (und dann mit einem Sprung
    /// nachziehen).
    ///
    /// Der Aufruf ändert NICHTS am Ein-/Aus-Zustand des Trackings – er
    /// richtet nur aus. Damit kann er den Effekt unter keinen Umständen
    /// abschalten, egal in welcher Reihenfolge die Benachrichtigungen
    /// eintreffen.
    ///
    /// `NSEvent.mouseLocation` liefert bildschirmweite Koordinaten (Ursprung
    /// unten links); `convertPoint(fromScreen:)` rechnet sie in
    /// Fenster-Koordinaten um – dasselbe Bezugssystem wie
    /// `event.locationInWindow` in `updateMouseOffset`. Der Aufruf läuft
    /// durch dieselbe Funktion und damit durch dieselbe Rasterung wie eine
    /// echte Mausbewegung; es kann also kein zweiter Rechenweg entstehen, der
    /// vom normalen Verhalten abweicht.
    private func alignTilesWithCurrentMousePosition() {
        guard let window = trackedWindow else { return }
        guard !isFadedOut else { return }
        let windowLocation = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        applyMouseLocation(windowLocation, in: window)
    }

    /// GEÄNDERT (Bugfix): Baut das Tracking ab und gibt
    /// `acceptsMouseMovedEvents` am Fenster wieder auf seinen ursprünglichen
    /// Wert zurück (siehe `previousAcceptsMouseMovedEvents`).
    ///
    /// Wird NUR noch endgültig aufgerufen – beim Ausblenden des Stapels,
    /// wenn er hinter die Assets wandert und wenn die View verschwindet.
    /// Für den Fensterwechsel gibt es bewusst keinen eigenen Weg mehr: Der
    /// Monitor bleibt einfach angemeldet (siehe `armMouseTrackingIfPossible`).
    private func stopMouseTracking() {
        if let mouseMoveMonitor {
            NSEvent.removeMonitor(mouseMoveMonitor)
        }
        mouseMoveMonitor = nil

        if let previous = previousAcceptsMouseMovedEvents {
            trackedWindow?.acceptsMouseMovedEvents = previous
            previousAcceptsMouseMovedEvents = nil
        }
        trackedWindow = nil
    }

    /// Rechnet die fensterrelative Mausposition (`NSEvent.locationInWindow`,
    /// Ursprung unten links) in einen auf -1...1 normalisierten Wert um
    /// (0/0 = Fenstermitte) und schreibt ihn gefedert nach
    /// `mouseOffsetFraction`. Bewusst relativ zum GESAMTEN Fenster statt nur
    /// zur eigenen Kachel-Fläche – für den rein dekorativen "Mitzieh"-Effekt
    /// reicht die grobe Richtung/Nähe der Maus, eine exakte Verankerung an
    /// den eigenen `GeometryReader`-Bounds wäre hier unnötiger Aufwand.
    private func updateMouseOffset(with event: NSEvent, in window: NSWindow) {
        applyMouseLocation(event.locationInWindow, in: window)
    }

    /// NEU: Die eigentliche Rechnung – bewusst getrennt von
    /// `updateMouseOffset(with:in:)` oben, weil sie außerdem beim
    /// Wiederaktivieren des Fensters mit einer selbst ermittelten Position
    /// aufgerufen wird (siehe `alignTilesWithCurrentMousePosition`). So gibt
    /// es garantiert nur EINEN Rechenweg, und die sofortige Ausrichtung kann
    /// nicht vom normalen Verhalten abweichen.
    private func applyMouseLocation(_ location: CGPoint, in window: NSWindow) {
        // PERF: Der einzige verbliebene Grund, hier abzubrechen, ist der
        // AUSGEBLENDETE Stapel: Bei `opacity 0` ist Bewegung reine
        // Verschwendung.
        //
        // GEÄNDERT (auf Wunsch): `isSunkBehindAssets` steht hier bewusst
        // NICHT mehr. Ein Zwischenstand beendete den Effekt, sobald der
        // Stapel hinter die Asset-Kacheln gewandert war („sichtbar
        // bedeutungslos") – das war falsch gedacht: Die Fotos sind in den
        // Lücken zwischen den Kacheln weiterhin zu sehen, und ein Stapel,
        // der dort sichtbar stillsteht, wirkt wie ein Fehler. Gewünscht ist
        // ausdrücklich: Hinter den Assets liegen ist in Ordnung, bewegen
        // müssen sie sich trotzdem.
        //
        // Was das kostet: Bei jeder Mausbewegung wird die Position neu
        // gesetzt, SwiftUI wertet den `ForEach(tiles)`-Body neu aus und jede
        // Kachel bekommt eine neue Feder-Animation – plus
        // `pileBoundingRectInLocalCoordinates()` (map+reduce über alle
        // Kacheln) und ein `convert`. Das ist der Preis für den durchgehend
        // laufenden Effekt und wird durch die Rasterung unten (1/40) sowie
        // die Begrenzung auf ein Änderungsintervall reduziert.
        guard !isFadedOut else { return }

        let size = window.contentView?.bounds.size ?? window.frame.size
        guard size.width > 0, size.height > 0 else { return }

        let normalizedX = (location.x / size.width) * 2 - 1
        // Y in AppKit wächst nach OBEN, in unserem `offset(...)` oben (und
        // in SwiftUI allgemein) nach UNTEN -> hier invertieren, damit die
        // Kacheln sich zur Maus hin und nicht spiegelverkehrt bewegen.
        let normalizedY = -((location.y / size.height) * 2 - 1)

        // NEU (Performance): Die Werte werden auf ein Raster gerundet und
        // nur bei echter Änderung geschrieben.
        //
        // Warum: `mouseMoved` feuert bei JEDER Mausbewegung (bei einem
        // Trackpad mit 60–120 Hz, oft mit Werten, die sich nur in der
        // dritten Nachkommastelle unterscheiden). Jede Zuweisung an
        // `mouseOffsetFraction` wertet den Body dieser View neu aus und
        // startet die Feder-Animation JEDER Foto-Kachel neu – die Kacheln
        // sind bewegt UND mit einem Schatten versehen, also pro Frame
        // Offscreen-Arbeit. Das Raster (1/40 ≈ 0.025, entspricht ~0,4 pt
        // Auslenkung bei `maxParallaxOffset`) ist optisch nicht zu sehen,
        // weil die Federbewegung ohnehin weichzeichnet – eingespart wird
        // aber der Großteil der Zuweisungen.
        let step: CGFloat = 1.0 / 40
        let clampedX = min(max(normalizedX, -1), 1)
        let clampedY = min(max(normalizedY, -1), 1)
        let quantizedX = (clampedX / step).rounded() * step
        let quantizedY = (clampedY / step).rounded() * step

        if quantizedX != mouseOffsetFraction.width || quantizedY != mouseOffsetFraction.height {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) {
                mouseOffsetFraction = CGSize(width: quantizedX, height: quantizedY)
            }
        }

        // NEU ("hinter Assets wandern", sofort bei Hover): Bewusst NICHT
        // gegen `trackedNSView.bounds` prüfen – der unsichtbare Hilfs-View
        // liegt als `.background(...)` auf der GESAMTEN `PhotoTossOverlay`-
        // Fläche, und die füllt (via `GeometryReader`) den kompletten
        // verfügbaren Platz der ScrollView, nicht nur den Bereich, in dem
        // die Kacheln tatsächlich liegen (die sitzen ja nur unten, per
        // `.bottomLeading`-Ausrichtung). Ein Check gegen die vollen Bounds
        // würde also auf JEDE Mausbewegung irgendwo im Asset-Bereich
        // reagieren – genau der Bug, der vorher alles sofort dunkel/blurry
        // gemacht hat. Stattdessen: die reale Hüllfläche der aktuellen
        // Kacheln aus `pileBoundingRectInLocalCoordinates()` (siehe unten,
        // nutzt dieselben `restingRect(...)`-Positionen wie der
        // Überdeckungs-Check) in Fenster-Koordinaten umrechnen und NUR
        // gegen DIESE prüfen.
        guard !isSunkBehindAssets, let trackedNSView, let pileRect = pileBoundingRectInLocalCoordinates() else { return }
        // SwiftUI-Koordinaten (Ursprung oben links, Y wächst nach unten) ->
        // AppKit-View-Koordinaten (Ursprung unten links, Y wächst nach
        // oben) für `convert(_:to:)`: Y innerhalb der `trackedNSView`-
        // eigenen Höhe (== `containerSize.height`, siehe Kommentar an
        // `trackedNSView` oben) spiegeln.
        let flippedPileRect = CGRect(
            x: pileRect.minX,
            y: containerSize.height - pileRect.maxY,
            width: pileRect.width,
            height: pileRect.height
        )
        let frameInWindow = trackedNSView.convert(flippedPileRect, to: nil)
        if frameInWindow.contains(location) {
            triggerSink()
        }
    }

    /// NEU ("hinter Assets wandern", Hover-Erkennung): Hüllfläche (Union)
    /// aller aktuellen Kacheln in denselben lokalen Koordinaten wie
    /// `restingRect(...)` (Ursprung oben links, relativ zu `containerSize`).
    /// `nil`, solange `containerSize` noch nicht bekannt ist oder noch
    /// keine Kachel existiert – dann macht ein Hover-Check keinen Sinn.
    private func pileBoundingRectInLocalCoordinates() -> CGRect? {
        guard containerSize.width > 0, containerSize.height > 0, !tiles.isEmpty else { return nil }
        let rects = tiles.map {
            restingRect(horizontalOffsetFraction: $0.horizontalOffsetFraction, verticalJitter: $0.verticalJitter, in: containerSize)
        }
        return rects.dropFirst().reduce(rects[0]) { $0.union($1) }
    }

    /// NEU: Startet (bzw. verschiebt) den 3-Sekunden-Sink-Timer neu, sobald
    /// eine Kachel gelandet ist – exakt dasselbe "bei JEDER Landung neu
    /// aufrufen"-Muster wie `scheduleAutoFadeIfNeeded()` oben, nur mit viel
    /// kürzerer Verzögerung und anderer Wirkung.
    private func scheduleSinkIfNeeded() {
        guard !isSunkBehindAssets else { return }
        sinkTask?.cancel()
        sinkTask = Task {
            try? await Task.sleep(for: sinkAfterIdle)
            guard !Task.isCancelled else { return }
            triggerSink()
        }
    }

    /// NEU: Einmaliger, irreversibler Übergang "hinter die Assets". No-Op,
    /// falls bereits ausgelöst (egal ob durch den Idle-Timer oder durch
    /// Hover). GEÄNDERT (Lesbarkeit über echten Buttons – vereinfacht): Da
    /// die Lesbarkeit inzwischen komplett von `AssetItemView`s eigener,
    /// hintergrundfarbener Fläche übernommen wird (siehe Kommentar an
    /// `tileView`), braucht dieser Übergang keine eigene Blur-/Dunkel-
    /// Crossfade-Choreografie mehr – `ProjectDetailView` wird einfach
    /// direkt benachrichtigt, den Z-Index umzuschalten.
    private func triggerSink() {
        guard !isSunkBehindAssets else { return }
        isSunkBehindAssets = true
        sinkTask?.cancel()
        sinkTask = nil
        // GEÄNDERT (auf Wunsch): Hier wird NUR noch die Ebene umgeschaltet.
        // Vorher wurde an dieser Stelle zusätzlich die Mausverfolgung beendet
        // – mit der Begründung, der Effekt sei hinter den Assets ohnehin
        // „sichtbar bedeutungslos“. Das ist er nicht: Die Fotos bleiben in
        // den Lücken zwischen den Kacheln sichtbar, und genau dort fällt ein
        // eingefrorener Stapel auf. Der Parallax läuft deshalb weiter
        // (`applyMouseLocation` prüft `isSunkBehindAssets` nicht mehr).
        onSinkBehindAssets?()
    }
}

/// NEU (Maus-Parallax / "hinter Assets wandern"): Minimaler, unsichtbarer
/// Hilfs-View, um einmalig an `NSView` UND das umschließende `NSWindow` zu
/// kommen – SwiftUI hat dafür keinen direkten API-Zugriff. Ruft `onResolve`
/// auf, sobald der zugehörige `NSView` einem Fenster zugeordnet ist (kann
/// direkt beim ersten Layout der Fall sein, wird aber sicherheitshalber
/// auch bei jedem `updateNSView` erneut geprüft, z.B. falls die View
/// zwischenzeitlich in ein anderes Fenster verschoben wurde).
private struct WindowAccessor: NSViewRepresentable {
    let onResolve: (NSView, NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                onResolve(view, window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                onResolve(nsView, window)
            }
        }
    }
}

/// NEU (Bugfix, gleiche Fehlerklasse wie `AssetInfoWindowProbe`): Diese
/// View existiert nur zum ABLESEN von `NSView`/`NSWindow`. Als echte
/// `NSView` würde sie sonst Mausereignisse annehmen, die durch sie
/// hindurchgehen sollen – und sie hängt hier per `.background(...)`
/// NACH einem `.allowsHitTesting(false)`, wird von diesem also NICHT
/// erfasst.
///
/// Aktuell unkritisch, weil `PhotoTossOverlay` per `.zIndex(-1)` HINTER der
/// ScrollView liegt und die Klicks dort von `ClickCatcherView` bzw. den
/// Kacheln abgefangen werden. Diese Überschreibung macht das aber
/// unabhängig von der Z-Reihenfolge – dasselbe Muster hat im Info-Overlay
/// sonst dazu geführt, dass die gesamte Detailansicht nicht mehr auf
/// Klicks reagierte.
private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
