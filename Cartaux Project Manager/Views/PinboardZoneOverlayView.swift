//
//  PinboardZoneOverlayView.swift
//  Cartaux Project Manager
//


import SwiftUI

// MARK: - Zonen-Overlay (Erstellungs-/Übersichtsmodus)

/// NEU (Zonen-Feature): Gemeinsame Overlay-Komponente für die "alle Zonen
/// sichtbar machen"-Zustände der Pinnwand (Feature-Plan Abschnitt 5b):
/// Verdunkelung + kariertes Raster über der gesamten Leinwand, plus je
/// nach `mode` entweder ein Hinweistext während der Zonen-ERSTELLUNG
/// (`.creating`) oder die volle Darstellung ALLER bestehenden Zonen im
/// ÜBERSICHTSMODUS (`.overview`, ausgelöst durch Halten der Taste "Z",
/// siehe `ClientPinboardView.isZKeyHeld`).
///
/// GEÄNDERT (Feature-Plan Abschnitt 10, Schritt 5): Beide Zweige sind jetzt
/// vollständig verdrahtet. `.creating` zeigt zusätzlich zum Hinweistext
/// jetzt auch die Live-Vorschau (`previewRect`) des gerade per Maus
/// gezogenen Rechtecks – das eigentliche Ziehen (mouseDown/mouseDragged/
/// mouseUp) übernimmt die separate `PinboardZoneCreationInteractionView`,
/// ausgelöst über `PinboardDropInteractionRepresentable.onBeginZoneCreation`
/// (siehe `ClientPinboardView.zoneCreationState`/`zoneCreationDraftRect`).
struct PinboardZoneOverlayView: View {
    enum Mode {
        case creating(hintText: String)
        case overview
    }

    let mode: Mode
    /// Nur in `.overview` relevant – die bestehenden Zonen, die mit
    /// vollem Rand + Resize-Handles dargestellt werden.
    let allZones: [PinboardZone]
    /// Löst eine Projekt-ID live in einen Anzeigenamen auf (Feature-Plan:
    /// "Projektname live aus ProjectManager nachschlagen, nicht cachen") –
    /// `nil`, wenn das Projekt nicht mehr existiert (siehe Feature-Plan
    /// Abschnitt 7, "Projekt-Link zeigt auf gelöschtes Projekt").
    let resolveProjectName: (UUID) -> String?
    let scale: CGFloat
    // NEU (Schritt 5): Nur in `.creating` relevant – die Live-Vorschau des
    // gerade per Maus gezogenen Rechtecks (bereits im Canvas-
    // Koordinatenraum, siehe `PinboardZoneCreationInteractionView`).
    // `nil`, solange der Nutzer noch gar nicht zu ziehen begonnen hat
    // (dann wird stattdessen nur der Hinweistext gezeigt, siehe `body`
    // unten). Default `nil`, damit bestehende `.overview`-Aufrufstellen
    // (siehe `ClientPinboardView.zoneOverviewOverlay`) diesen Parameter
    // nicht mit angeben müssen.
    var previewRect: CGRect? = nil

    // Nur `.overview`:
    let onZoneMoved: (UUID, CGPoint) -> Void
    let onZoneResized: (UUID, CGRect) -> Void
    let onZoneDeleted: (UUID) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.45)

            gridTexture

            switch mode {
            case .creating(let hintText):
                // GEÄNDERT (Schritt 5): Solange der Nutzer noch gar nicht
                // zu ziehen begonnen hat (`previewRect == nil`, z.B. noch
                // während des ursprünglichen externen Drags VOR dem
                // Loslassen, oder direkt danach, bevor der neue
                // `mouseDown` kommt), bleibt es beim reinen Hinweistext.
                // Sobald `previewRect` gesetzt ist (Nutzer zieht gerade
                // das Rechteck, siehe
                // `PinboardZoneCreationInteractionView.onRectChanged`),
                // wird stattdessen die Live-Vorschau des Rechtecks selbst
                // gezeigt (Nutzerfluss A, Feature-Plan Abschnitt 1,
                // Schritt 3) – beides gleichzeitig anzuzeigen wäre
                // redundant und würde den Blick auf das gezogene Rechteck
                // unnötig verdecken.
                if let previewRect {
                    creationPreviewRect(previewRect)
                } else {
                    Text("Zone für \(hintText) auswählen…")
                        .font(.appFont(size: 22, weight: .regular))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

            case .overview:
                ForEach(allZones) { zone in
                    PinboardZoneOverviewItemView(
                        zone: zone,
                        scale: scale,
                        targetLabel: targetLabel(for: zone),
                        // NEU (Feature-Plan Abschnitt 7, "Projekt-Link zeigt
                        // auf gelöschtes Projekt"): Bislang war die einzige
                        // Kennzeichnung eines toten Projekt-Links der
                        // Hover-Label-Text ("Projekt nicht mehr vorhanden")
                        // – man musste also jede Zone einzeln abfahren, um
                        // eine defekte zu finden. Jetzt zusätzlich permanent
                        // sichtbar (grau statt Zonenfarbe, siehe
                        // `PinboardZoneOverviewItemView.zoneColor` unten),
                        // ohne dass dafür gehovert werden muss. Zone bleibt
                        // dabei unverändert bestehen (siehe dortiger
                        // Kommentar an `openPinboardZone` in
                        // ClientPinboardView.swift) – reine Anzeige, kein
                        // Auto-Löschen.
                        isMissingTarget: isTargetMissing(for: zone),
                        onMoved: { newOrigin in onZoneMoved(zone.id, newOrigin) },
                        onResized: { newRect in onZoneResized(zone.id, newRect) },
                        onDeleted: { onZoneDeleted(zone.id) }
                    )
                }
            }
        }
        .frame(width: Pinboard.canvasSize.width, height: Pinboard.canvasSize.height)
    }

    /// NEU (Schritt 5): Live-Vorschau des gerade gezogenen Rechtecks –
    /// derselbe `MarchingAntsRect` wie bei bestehenden Zonen im
    /// Übersichtsmodus, aber bewusst in einer neutralen Farbe (`.white`)
    /// statt einer der 16 `PinboardZoneColor`-Palettenfarben: Welchen
    /// `colorIndex` die neue Zone am Ende bekommt, steht erst NACH dem
    /// tatsächlichen Speichern fest (`ProjectManager.addPinboardZone`
    /// berechnet ihn aus der dann aktuellen `pinboard.zones.count`) – eine
    /// hier vorab geratene Farbe könnte beim endgültigen Speichern von der
    /// tatsächlich zugewiesenen abweichen und würde nur unnötig verwirren.
    /// Gleiches Koordinatenraum-Prinzip wie überall sonst auf der Pinnwand
    /// (unskalierte Canvas-Einheiten, kein manuelles Multiplizieren mit
    /// `scale` – siehe `PinboardZoneOverviewItemView` oben).
    @ViewBuilder
    private func creationPreviewRect(_ rect: CGRect) -> some View {
        MarchingAntsRect(color: .white, opacity: 1)
            .frame(width: max(rect.width, 1), height: max(rect.height, 1))
            .position(x: rect.midX, y: rect.midY)
    }

    private func targetLabel(for zone: PinboardZone) -> String {
        switch zone.link {
        case .url(let url):
            return url.host ?? url.absoluteString
        case .project(let projectId):
            return resolveProjectName(projectId) ?? "Projekt nicht mehr vorhanden"
        }
    }

    /// NEU (Feature-Plan Abschnitt 7): Ob `zone.link` gerade ins Leere
    /// zeigt – aktuell nur für `.project(...)` möglich (ein gelöschtes
    /// Projekt), eine `.url(...)`-Zone gilt hier bewusst NIE als "missing"
    /// (ob die URL selbst noch erreichbar ist, wird nicht geprüft – das
    /// wäre ein Netzwerk-Check und außerhalb des Feature-Plans; "Ziel
    /// existiert nicht mehr" bezieht sich hier explizit auf die im
    /// Kontext von Abschnitt 7 gemeinte Situation "verknüpftes Projekt
    /// wurde gelöscht").
    private func isTargetMissing(for zone: PinboardZone) -> Bool {
        switch zone.link {
        case .url:
            return false
        case .project(let projectId):
            return resolveProjectName(projectId) == nil
        }
    }

    /// NEU: Dünne, halbtransparente Linien in festem Abstand (Feature-Plan
    /// Abschnitt 5b) – bewusst eine eigene, kleine Zeichnung statt
    /// Wiederverwendung von `ClientPinboardView.defaultBackgroundTexture`:
    /// Jene Textur ist fix an den (austauschbaren) Standardhintergrund der
    /// Pinnwand gekoppelt, dieses Overlay-Raster soll dagegen unabhängig
    /// von einem etwaig gesetzten Kunden-Hintergrundbild IMMER exakt
    /// gleich aussehen.
    private var gridTexture: some View {
        Canvas { context, size in
            let spacing: CGFloat = 40
            let lineColor = GraphicsContext.Shading.color(.white.opacity(0.06))

            var x: CGFloat = 0
            while x <= size.width {
                var path = Path()
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: lineColor, lineWidth: 1)
                x += spacing
            }

            var y: CGFloat = 0
            while y <= size.height {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(path, with: lineColor, lineWidth: 1)
                y += spacing
            }
        }
    }
}

// MARK: - Einzelne Zone im Übersichtsmodus

/// NEU (Zonen-Feature, Übersichtsmodus): Darstellung + Interaktion EINER
/// bestehenden Zone, solange "Z" gehalten wird – voller marching-ants-Rand
/// in Zonenfarbe, vier kleine Resize-Handles an den Ecken, Hover-Label mit
/// dem Linkziel, sowie Verschieben/Resizen/Löschen über
/// `.pinboardZoneInteraction(...)` (siehe `PinboardZoneInteractionView.swift`).
///
/// Gleiches Koordinatenraum-Prinzip wie `PinboardZoneView`
/// (ClientPinboardView.swift, Normalmodus) bzw. `PinboardImageView`/
/// `PinboardTextView`: unskalierte Canvas-Einheiten, KEINE manuelle
/// Multiplikation mit `scale` – die äußere `.scaleEffect(scale)` auf der
/// gesamten Leinwand übernimmt das automatisch.
private struct PinboardZoneOverviewItemView: View {
    private struct HandleSpec: Identifiable {
        let id: PinboardZoneResizeHandle
        let point: CGPoint
    }

    let zone: PinboardZone
    let scale: CGFloat
    let targetLabel: String
    // NEU (Feature-Plan Abschnitt 7): Von `PinboardZoneOverlayView.
    // isTargetMissing(for:)` durchgereicht – steuert `zoneColor` (grau
    // statt Palettenfarbe) und die Durchstreichung des Hover-Labels
    // unten, siehe `body`.
    let isMissingTarget: Bool
    let onMoved: (CGPoint) -> Void
    let onResized: (CGRect) -> Void
    let onDeleted: () -> Void

    // NEU: Lokale Live-Vorschau während des Verschiebens, analog zu
    // `PinboardImageView.dragTranslation`/`PinboardTextView.dragTranslation`
    // – committet wird erst bei `onMoved` (mouseUp), damit nicht bei jedem
    // einzelnen Mausbewegungs-Event ein Save angestoßen wird (siehe
    // Feature-Plan Abschnitt 5e, "Committen jeweils erst bei mouseUp").
    @State private var dragTranslation: CGSize = .zero
    // GEÄNDERT (auf Wunsch, Live-Vorschau beim Resizen): Vorher gab es hier
    // bewusst KEINE Live-Vorschau während des Resizens (das Rechteck
    // änderte sich erst nach dem Loslassen). Jetzt wird während
    // `onResizeChanged` laufend das per `resizedRect(for:translation:)`
    // berechnete Zwischenergebnis hier zwischengespeichert und in `body`
    // (siehe `displayRect` unten) sofort angezeigt – committet an
    // `ProjectManager`/persistiert wird weiterhin erst bei `onResizeEnded`
    // (mouseUp), identisches Commit-Timing wie beim Verschieben, nur die
    // sichtbare Vorschau ist jetzt live statt erst am Ende sichtbar.
    @State private var resizePreviewRect: CGRect? = nil
    @State private var isHovering = false

    // NEU: Das aktuell anzuzeigende Rechteck – entweder die laufende
    // Resize-Vorschau (`resizePreviewRect`, falls gerade an einem Handle
    // gezogen wird) oder, falls nicht, die Zonenposition inkl. eines
    // eventuell laufenden Verschiebens (`dragTranslation`). Beide Gesten
    // schließen sich gegenseitig aus (siehe `pinboardZoneInteraction`-
    // Aufrufer: `PinboardZoneInteractionNSView` unterscheidet pro Geste
    // fest zwischen Resize an einem Handle ODER Verschieben im Inneren,
    // nie beides gleichzeitig), ein einfaches `??`-Fallback genügt daher.
    private var displayRect: CGRect {
        if let resizePreviewRect {
            return resizePreviewRect
        }
        return CGRect(
            x: zone.x + dragTranslation.width,
            y: zone.y + dragTranslation.height,
            width: zone.width,
            height: zone.height
        )
    }

    // GEÄNDERT (Feature-Plan Abschnitt 7): Zeigt für Zonen mit totem
    // Projekt-Link jetzt dauerhaft Grau statt der zugewiesenen
    // Palettenfarbe – vorher war das Ziel nur über den Hover-Label-Text
    // erkennbar. `colorIndex` selbst bleibt dabei unangetastet
    // (unverändert persistiert), falls das Projekt später wiederhergestellt
    // wird und die Zone wieder ihre ursprüngliche Farbe zeigen soll.
    private var zoneColor: Color {
        isMissingTarget ? .gray : PinboardZoneColor.color(for: zone.colorIndex)
    }

    var body: some View {
        ZStack {
            MarchingAntsRect(color: zoneColor, opacity: 1)

            ForEach(handleSpecs) { spec in
                Circle()
                    .fill(zoneColor)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1))
                    .frame(width: 10, height: 10)
                    .position(spec.point)
            }

            if isHovering {
                // GEÄNDERT (Feature-Plan Abschnitt 7): Zusätzlich zum
                // dauerhaften Grau (siehe `zoneColor` oben) beim Hover auch
                // noch den Label-Text selbst durchstreichen – "grau UND
                // durchgestrichen", exakt wie im Feature-Plan als Beispiel
                // genannt.
                Text(targetLabel)
                    .font(.appFont(size: 12, weight: .medium))
                    .lineLimit(1)
                    .strikethrough(isMissingTarget)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.75), in: Capsule())
                    .foregroundStyle(.white)
                    .position(x: displayRect.width / 2, y: -16)
            }
        }
        // GEÄNDERT (Live-Vorschau beim Resizen): `frame` folgt jetzt
        // `displayRect.width/height` statt fest `zone.width/height` – so
        // wächst/schrumpft die sichtbare Fläche (inkl. der vier
        // Eck-Handles, siehe `handleSpecs` unten) schon WÄHREND der Geste
        // mit, nicht erst nach dem Loslassen.
        .frame(width: displayRect.width, height: displayRect.height)
        .contentShape(Rectangle())
        .pinboardZoneInteraction(
            scale: scale,
            onMoveChanged: { translation in
                dragTranslation = translation
            },
            onMoveEnded: { translation in
                // Gleicher Bugfix wie bei `PinboardImageView`/
                // `PinboardTextView` ("Ruckeln beim Loslassen"):
                // `disablesAnimations = true` unterdrückt eine eventuell
                // noch im Flug befindliche Ease-Out-Animation robust,
                // damit der Sprung auf die finale (committete) Position
                // garantiert unanimiert passiert.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    let newOrigin = CGPoint(x: zone.x + translation.width, y: zone.y + translation.height)
                    dragTranslation = .zero
                    onMoved(newOrigin)
                }
            },
            onResizeChanged: { handle, translation in
                // GEÄNDERT (Live-Vorschau beim Resizen): Bei jedem
                // `mouseDragged` das Zwischenergebnis berechnen und in
                // `resizePreviewRect` ablegen – `displayRect` (und damit
                // `frame`/`position`/`handleSpecs`) zeigt es dadurch sofort
                // an. Committet an `ProjectManager` wird weiterhin erst bei
                // `onResizeEnded`.
                resizePreviewRect = resizedRect(for: handle, translation: translation)
            },
            onResizeEnded: { handle, translation in
                // Gleicher Bugfix wie bei `onMoveEnded` oben ("Ruckeln beim
                // Loslassen"): `disablesAnimations = true`, damit der
                // Sprung von der letzten Live-Vorschau auf die finale,
                // vom Aufrufer (ClientPinboardView -> ProjectManager)
                // normalisierte/geklemmte Zonengröße unanimiert passiert.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    let finalRect = resizedRect(for: handle, translation: translation)
                    resizePreviewRect = nil
                    onResized(finalRect)
                }
            },
            onDelete: onDeleted,
            // GEÄNDERT (Bugfix "Hover-Label funktioniert nicht
            // zuverlässig"): War vorher ein separates `.onHover { hovering
            // in isHovering = hovering }` auf dieser View – SwiftUIs
            // eigene Hover-Erkennung bekam die Mausbewegungen aber nicht
            // (mehr) zuverlässig mit, weil die per `.overlay(...)`
            // darüberliegende `PinboardZoneInteractionNSView` (siehe
            // `PinboardZoneResizeHandle.swift`) sie zuerst abfängt. Die
            // Hover-Erkennung läuft jetzt direkt in genau dieser NSView
            // (per `NSTrackingArea`) und wird von dort hierher gemeldet.
            onHoverChanged: { hovering in
                isHovering = hovering
            }
        )
        .position(
            x: displayRect.midX,
            y: displayRect.midY
        )
        .animation(dragTranslation == .zero ? nil : .easeOut(duration: 0.1), value: dragTranslation.width)
        .animation(dragTranslation == .zero ? nil : .easeOut(duration: 0.1), value: dragTranslation.height)
    }

    private var handleSpecs: [HandleSpec] {
        [
            HandleSpec(id: .topLeft, point: CGPoint(x: 0, y: 0)),
            HandleSpec(id: .topRight, point: CGPoint(x: displayRect.width, y: 0)),
            HandleSpec(id: .bottomLeft, point: CGPoint(x: 0, y: displayRect.height)),
            HandleSpec(id: .bottomRight, point: CGPoint(x: displayRect.width, y: displayRect.height)),
        ]
    }

    /// NEU: Berechnet das neue Rechteck für das gezogene `handle` –
    /// Standard-Eckenresize-Logik im top-down Canvas-Koordinatenraum
    /// (siehe Feature-Plan Abschnitt 5e sowie `PinboardZoneResizeHandle`-
    /// Dokumentation in PinboardZoneInteractionView.swift). Normalisierung
    /// (falls über eine gegenüberliegende Kante hinausgezogen wird) und
    /// Mindestgrößen-Klemmung übernimmt – wie beim Erstellen einer neuen
    /// Zone (`ProjectManager.addPinboardZone`) – erst der Aufrufer über
    /// `PinboardZone.normalized(_:)`/`PinboardZone.minimumSize`.
    private func resizedRect(for handle: PinboardZoneResizeHandle, translation: CGSize) -> CGRect {
        var rect = zone.rect
        switch handle {
        case .topLeft:
            rect.origin.x += translation.width
            rect.origin.y += translation.height
            rect.size.width -= translation.width
            rect.size.height -= translation.height
        case .topRight:
            rect.origin.y += translation.height
            rect.size.width += translation.width
            rect.size.height -= translation.height
        case .bottomLeft:
            rect.origin.x += translation.width
            rect.size.width -= translation.width
            rect.size.height += translation.height
        case .bottomRight:
            rect.size.width += translation.width
            rect.size.height += translation.height
        }
        return rect
    }
}
