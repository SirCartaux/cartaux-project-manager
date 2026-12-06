//
//  AssetInfoTooltipHost.swift
//  Cartaux Project Manager
//


import SwiftUI
import AppKit

// MARK: - Overlay
//
// GEÄNDERT (Info-Modus): Statt eines am Mauszeiger klebenden Popups gibt es
// jetzt EIN mittiges Overlay. Es liegt in `ProjectDetailView.body` als
// Geschwister der `HSplitView` (dort sitzt auch der Blur) – bewusst NICHT in
// der ScrollView und NICHT als `.overlay` an einer Kachel: in der ScrollView
// würde es abgeschnitten, an der Kachel vom Lift-Effekt verzerrt.
//
// Hit-Testing ist komplett aus: Die Maus muss weiter frei über die Assets
// fahren können, damit das Panel seinen Inhalt wechselt.

struct AssetInfoOverlay: View {

    @Environment(AssetInfoTooltipController.self) private var controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Treiben das ruhige „Schweben“ (siehe unten). Drei UNABHÄNGIGE
    /// Bewegungen, damit das Panel dauerhaft in Bewegung bleibt und nie
    /// sichtbar zwischen zwei Punkten pendelt – Details am `body`.
    @State private var driftA = false
    @State private var driftB = false
    @State private var driftC = false

    /// Feste Obergrenze für die Panelhöhe.
    ///
    /// GEÄNDERT (Bugfix-Versuch): Vorher wurde dafür die tatsächlich
    /// verfügbare Höhe über einen `GeometryReader` gemessen (siehe Doku im
    /// `body`). Der Wert ist bewusst so gewählt, dass das Panel in einem
    /// normalen Fenster vollständig sichtbar ist – in sehr flachen Fenstern
    /// greifen die Verzichtsstufen von `ViewThatFits` und zeigen weniger
    /// Abschnitte.
    private static let panelMaxHeight: CGFloat = 660

    var body: some View {
        // GEÄNDERT (Bugfix-Versuch "Inhalt rutscht beim Öffnen von ⌘I nach
        // oben"): Der `GeometryReader` ist hier ENTFERNT.
        //
        // Er wurde nur gebraucht, um die verfuegbare Hoehe zu messen und die
        // Panelhoehe darauf zu begrenzen. Ein `GeometryReader` ist aber eine
        // View, die jede Groessenvorgabe annimmt und die
        // Sicherheitsbereichs-Rechnung ("safe area", also der Bereich unter
        // Titelzeile/Toolbar) NICHT weiterreicht, sondern selbst aufloest.
        // Genau das steht im Verdacht, den Inhaltsbereich der Detail-Spalte
        // nach oben wachsen zu lassen – und weil das Panel im unteren Teil
        // verankert ist, blieben die Foto-Kacheln dabei stehen.
        //
        // Statt zu messen bekommt das Panel jetzt eine FESTE Obergrenze
        // (siehe `panelMaxHeight`). Innerhalb davon regelt
        // `AssetInfoTooltipView` selbst, wie viel es anzeigt – dort greift
        // `ViewThatFits(in: .vertical)` mit seinen Verzichtsstufen, das auf
        // die tatsaechlich angebotene Hoehe reagiert.
        ZStack {
            // NEU (2026-09-30): Das Plasma-Randglühen. Es liegt UNTER dem
            // Panel, damit dieses gut lesbar bleibt, und es hängt an
            // derselben Bedingung wie der Panel-Inhalt: an = ⌘I läuft.
            //
            // Es füllt von sich aus das ganze Overlay – und das Overlay
            // füllt das ganze Fenster (siehe `.frame` weiter unten).
            InfoModeEdgeGlow(isActive: controller.isActive)

            if controller.isActive {
                // NEU (2026-09-30): Zwei Gesichter, ein Modus. Steht die Maus
                // über einer Überschrift oder einer Listenzeile, zeigt das
                // Panel deren Zahlen; sonst wie bisher die Datei-Daten.
                Group {
                    if let summary = controller.summary {
                        InfoSummaryPanel(summary: summary)
                    } else {
                        AssetInfoTooltipView(
                            assetID: controller.displayedAssetID,
                            basic: controller.basicMetadata,
                            metadata: controller.metadata,
                            thumbnail: controller.thumbnail,
                            maxHeight: Self.panelMaxHeight
                        )
                    }
                }
                .padding(24)
                // Ruhiges Dauerschweben (Vorbild: FL-Studio-About-Fenster).
                //
                // WARUM DREI ÜBERLAGERTE BEWEGUNGEN?
                // Eine einzelne Hin-und-Her-Bewegung läuft immer von Punkt A
                // nach Punkt B und zurück. Weil sie an beiden Endlagen
                // weich abbremst, steht das Panel dort jedes Mal kurz still –
                // genau das wirkt wie ein mechanisches Pendel.
                //
                // Deshalb sind hier DREI Bewegungen mit unterschiedlichen
                // Perioden übereinandergelegt (Versatz X/Y und Drehung).
                // Entscheidend: Die Perioden sind nicht kommensurabel
                // (52 / 81 / 125 Zehntelsekunden, paarweise teilerfremd).
                // Eine gemeinsame Wiederholung gibt es daher erst nach
                // 52 * 81 * 125 * 0,1 s ≈ 14,6 Stunden – und vor allem ist
                // fast immer mindestens eine der drei gerade mitten in der
                // Bewegung. Die Summe bleibt dadurch praktisch ständig in
                // Fahrt, ohne je dasselbe Muster zu zeigen.
                //
                // Warum keine Zufallswerte in einer Schleife: Springt man
                // nacheinander zufällige Zielpunkte an, wird jede Einzel-
                // bewegung wieder zu einer A-nach-B-Fahrt mit Stillstand am
                // Ende. Die Summe aus festen, aber ungleich getakteten
                // Schwingungen ergibt dieselbe organische Wirkung, bleibt
                // aber vollständig in Core Animation – SwiftUI rechnet
                // nichts pro Frame, das kostet also praktisch keine
                // Performance.
                //
                // `offset` und `rotationEffect` sind reine Render-Transforms
                // und lösen kein neues Layout aus – sie können den Inhalt
                // also nicht verschieben (das war das Problem bei ⌘I).
                //
                // Gesamt-Auslenkung: bis ±8 pt waagerecht, ±7 pt senkrecht,
                // ±0,7°. Die Extremwerte fallen aber nur selten zusammen,
                // typisch sind etwa 5–6 pt.
                .offset(x: driftA ? 5 : -5, y: driftA ? -3 : 3)
                .offset(x: driftB ? -3 : 3, y: driftB ? 4 : -4)
                .rotationEffect(.degrees(driftC ? 0.7 : -0.7))
                .transition(.assetInfoPop(reduceMotion: reduceMotion))
                // Drei EIGENE Tasks – nicht eine Schleife mit drei
                // Schritten. Mehrere `withAnimation`-Blöcke im selben
                // Durchlauf würden von SwiftUI zu EINER Animations-
                // Transaktion zusammengefasst, die drei Bewegungen liefen
                // dann im Gleichschritt statt versetzt. Die unterschiedlichen
                // Startverzögerungen stellen zugleich sicher, dass sie
                // dauerhaft phasenversetzt bleiben.
                //
                // Jeder Task schaltet seine Endlage um und wartet genau die
                // Dauer der Animation – am jeweiligen Umkehrpunkt ist die
                // Geschwindigkeit ohnehin null, der Anschluss ist also
                // nahtlos.
                .task {
                    // Erst kurz "einploppen" lassen, dann schweben – sonst
                    // würde das Schweben die Pop-in-Animation überlagern.
                    do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    while !Task.isCancelled {
                        withAnimation(.easeInOut(duration: 2.6)) { driftA.toggle() }
                        do { try await Task.sleep(for: .seconds(2.6)) } catch { break }
                    }
                }
                .task {
                    do { try await Task.sleep(for: .milliseconds(660)) } catch { return }
                    while !Task.isCancelled {
                        withAnimation(.easeInOut(duration: 4.05)) { driftB.toggle() }
                        do { try await Task.sleep(for: .seconds(4.05)) } catch { break }
                    }
                }
                .task {
                    do { try await Task.sleep(for: .milliseconds(720)) } catch { return }
                    while !Task.isCancelled {
                        withAnimation(.easeInOut(duration: 6.25)) { driftC.toggle() }
                        do { try await Task.sleep(for: .seconds(6.25)) } catch { break }
                    }
                }
                .onDisappear {
                    // Ohne Animations-Transaktion, damit das Panel beim
                    // Schließen nicht noch zurückwandert.
                    driftA = false
                    driftB = false
                    driftC = false
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // NEU: Meldet dem Controller, in WELCHEM Fenster dieses Overlay
        // liegt. Wird gebraucht, damit die „Fenster wird inaktiv“-
        // Benachrichtigung (die für ALLE Fenster der App feuert, siehe
        // `AssetInfoTooltipController.init`) nur auf das eigene Fenster
        // reagiert.
        .background(
            AssetInfoWindowProbe { window in
                controller.attach(window: window)
            }
        )
        // BUGFIX ("ProjectDetailView reagiert nicht mehr auf Klicks"):
        // `.allowsHitTesting(false)` stand VORHER VOR dem `.background(...)`
        // oben – und `.background` hängt seinen Inhalt als EIGENE Ebene
        // hinzu, die von einem davor gesetzten `allowsHitTesting` NICHT
        // erfasst wird. Die Sonde ist eine echte `NSView`, die die gesamte
        // Fläche ausfüllt, und dieses Overlay ist das LETZTE Geschwister im
        // `ZStack` von `ProjectDetailView.body` – also VOR der HSplitView.
        // Sie hat damit sämtliche Mausereignisse der Detailansicht
        // abgefangen: keine Auswahl, kein Klick, nichts.
        //
        // Der Modifier steht deshalb jetzt GANZ AUSSEN (nach dem
        // `.background`) und wirkt dadurch auf beide Ebenen. Zusätzlich
        // gibt `ProbeView.hitTest(_:)` unten grundsätzlich `nil` zurück –
        // doppelt abgesichert, weil die Reihenfolge hier leicht zu
        // übersehen ist.
        .allowsHitTesting(false)
        // NEU (Bugfix „⌘I geht nach einer Suche nicht mehr"): Die
        // ⌘I-/Esc-Überwachung hängt jetzt an der SICHTBARKEIT dieses
        // Overlays. Solange es sichtbar ist, gibt es genau einen Monitor
        // für dieses Fenster; ist es weg, gibt es auch keinen Monitor mehr,
        // der Tastendrücke schlucken könnte. Ausführliche Begründung siehe
        // `AssetInfoTooltipController.startHotkeyMonitoring()`.
        .onAppear { controller.startHotkeyMonitoring() }
        .onDisappear {
            // Beim Verlassen dieses Projekts darf kein Info-Modus
            // „stehen bleiben" – der Controller könnte in seltenen Fällen
            // noch kurz weiterleben (siehe `startHotkeyMonitoring`).
            controller.forceHide()
            controller.stopHotkeyMonitoring()
        }
    }
}

// MARK: - Fenster-Sonde

/// Minimale `NSView`, die ausschließlich ihr eigenes Fenster meldet –
/// SwiftUI hat dafür keinen direkten API-Zugriff.
///
/// Bewusst per `DispatchQueue.main.async`: Direkt im `layout()`/`onAppear`
/// zu melden würde den Aufruf mitten in eine laufende View-Aktualisierung
/// legen.
private struct AssetInfoWindowProbe: NSViewRepresentable {

    let onChange: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let probe = nsView as? ProbeView else { return }
        probe.onChange = onChange
        probe.report()
    }

    final class ProbeView: NSView {
        var onChange: ((NSWindow?) -> Void)?

        /// BUGFIX: Diese View existiert ausschließlich zum ABLESEN ihres
        /// Fensters. Ohne diese Überschreibung würde sie als echte `NSView`
        /// alle Mausereignisse annehmen, die durch sie hindurchgehen
        /// sollten – sie liegt als `.background` des Info-Overlays über der
        /// gesamten Detailansicht (siehe Kommentar an `AssetInfoOverlay`)
        /// und hat dadurch Asset-Klicks komplett geschluckt.
        ///
        /// `nil` = "für diesen Punkt bin ich nicht zuständig", das System
        /// sucht dann normal weiter in den darunterliegenden Views.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            report()
        }

        func report() {
            let currentWindow = window
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onChange?(currentWindow)
            }
        }
    }
}

// MARK: - Animation
//
// Pop-in: Scale 0.86 -> 1 mit Blur 16 -> 0 und 10 pt Versatz nach unten,
// federnd (response 0.46, damping 0.68) – der Beobachter sieht ein kurzes
// "Einploppen". Der Rest ist das ruhige Schweben im Overlay.
// Raus schneller und fast ohne Rückzug (easeIn 0.18 s), damit sich das
// Panel sofort "auflöst" statt zu zögern.

private struct TooltipPhaseModifier: ViewModifier {
    let scale: CGFloat
    let blur: CGFloat
    let opacity: Double
    let yOffset: CGFloat
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: anchor)
            .blur(radius: blur)
            .opacity(opacity)
            .offset(y: yOffset)
    }
}

extension AnyTransition {

    /// GEÄNDERT (Info-Modus): Anker ist jetzt immer die Mitte – das Panel
    /// kommt aus der Bildmitte heraus, nicht mehr aus einer Kachel.
    static func assetInfoPop(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(.easeInOut(duration: 0.18))
        }

        let identity = TooltipPhaseModifier(
            scale: 1, blur: 0, opacity: 1, yOffset: 0, anchor: .center
        )

        let insertion = AnyTransition.modifier(
            active: TooltipPhaseModifier(
                scale: 0.86, blur: 16, opacity: 0, yOffset: 10, anchor: .center
            ),
            identity: identity
        )
        .animation(.spring(response: 0.46, dampingFraction: 0.68))

        let removal = AnyTransition.modifier(
            active: TooltipPhaseModifier(
                scale: 0.96, blur: 8, opacity: 0, yOffset: 0, anchor: .center
            ),
            identity: identity
        )
        .animation(.easeIn(duration: 0.18))

        return .asymmetric(insertion: insertion, removal: removal)
    }
}
