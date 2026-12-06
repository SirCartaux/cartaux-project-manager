import SwiftUI

/// NEU (Startup-Warmup, Bugfix "Delay beim allerersten Play"): Wird als
/// oberste `.overlay(...)`-Ebene über `ContentView` gelegt (siehe dort)
/// und deckt beim App-Start das komplette Fenster grau ab.
///
/// GEÄNDERT (asynchroner App-Start): Deckt jetzt nicht mehr nur den
/// Audio-Warmup ab, sondern auch das eigentliche LADEN DER DATEN
/// (Kunden/Projekte + Bibliothek). Vorher lief beides synchron in
/// `ProjectManager.init()`/`MediaLibraryManager.init()`, also VOR dem
/// ersten Frame – das Fenster erschien dadurch erst, wenn bereits alles
/// von der Platte gelesen und dekodiert war, und dieses Overlay konnte
/// erst danach überhaupt existieren. Jetzt ist es exakt umgekehrt:
/// Fenster + Overlay erscheinen sofort, das Laden passiert sichtbar
/// dahinter (siehe `ProjectManager.loadInitialData()`).
///
/// Die drei Startvorgänge (Kunden-Datenbank, Bibliothek, Audio-Warmup)
/// laufen bewusst PARALLEL in einer `TaskGroup` statt nacheinander – sie
/// sind komplett unabhängig voneinander, die Gesamtdauer entspricht damit
/// dem langsamsten statt der Summe.
///
/// Bewusst IMMER Teil des View-Baums (kein bedingtes `if isReady { }`):
/// Die eigene `opacity`/`allowsHitTesting`-Logik übernimmt das
/// Verschwinden inklusive sanfter Fade-Animation – ein bedingtes
/// Ein-/Ausblenden würde stattdessen abrupt springen.
///
/// NEU (Spielerei: springende Kunden-Icons): Zusätzlich zum Spinner zeigt
/// dieses Overlay bis zu 5 Icons von Kunden, die eines gesetzt haben (siehe
/// `ClientIconView`/`Client.iconPath`). Rein dekorativ, ohne jeden Einfluss
/// auf den Ladevorgang selbst.
///
/// BEWEGUNG (siehe `dwarfIconView` für die Berechnung): Sie wandern mit
/// KONSTANTER Geschwindigkeit im Uhrzeigersinn um den Spinner, neigen sich
/// dabei abwechselnd nach rechts und nach links und machen pro Neigung
/// zwei kleine Sprünge nach außen.
///
/// Beim finalen Ausblenden des gesamten Overlays verschwinden sie
/// automatisch mit, da ihre eigene Opacity sich mit der äußeren
/// `.opacity(opacity)` multipliziert – dafür ist kein separater
/// Ausblend-Code nötig.
///
/// GEÄNDERT (Bugfix "Icons sind nie zu sehen"): Weil `clients` je nach
/// Datenmenge erst ganz am Ende von `loadInitialData()` gefüllt wird,
/// erschienen die Icons früher im selben Moment, in dem das Overlay schon
/// ausblendete. Das Ausblenden wartet jetzt auf ihre tatsächliche
/// Sichtbarkeit – siehe `waitUntilDwarfsWereVisibleLongEnough()`.
///
/// GEÄNDERT ("Icons sollen NOCH früher erscheinen"): Die zuletzt benutzten
/// Icon-Pfade werden in `UserDefaults` gemerkt und beim nächsten Start
/// SOFORT gezeigt (siehe `showCachedDwarfIconsIfPossible`) – also noch
/// bevor die Datenbank gelesen ist und ohne dass dafür überhaupt Kunden
/// bekannt sein müssen. Sobald die echten Daten da sind, wird nur dann
/// neu gewürfelt, wenn der Zwischenspeicher nicht mehr gültig ist (siehe
/// `.onChange` unten); sonst würde die laufende Animation sichtbar
/// umspringen.
struct AppStartupOverlayView: View {
    // NEU (asynchroner App-Start): Beide Manager kommen aus dem
    // Environment (gesetzt in `CartauxProjectManagerApp`), damit dieses
    // Overlay ihre `loadInitialData()` anstoßen und das Ausblenden an
    // deren Abschluss koppeln kann.
    @Environment(ProjectManager.self) private var projectManager
    @Environment(MediaLibraryManager.self) private var mediaLibraryManager

    // Start bei voller Deckkraft: Das Overlay ist sichtbar, sobald das
    // Fenster zum allerersten Mal erscheint, noch bevor `.task` überhaupt
    // einmal ausgewertet wurde.
    //
    // GEÄNDERT (Einstellungen-Ausbau): Ist der Startbildschirm in den
    // Einstellungen abgeschaltet (siehe `GeneralSettings.showStartupAnimation`),
    // beginnt der Wert bereits bei 0. Bewusst HIER und nicht erst im
    // `.task` unten: `.task` läuft erst nach dem ersten Bild – das Overlay
    // wäre also für einen kurzen Moment zu sehen, obwohl der Nutzer es
    // gerade abgeschaltet hat. Das Laden der Daten läuft unabhängig davon
    // weiter (siehe `.task`), das Overlay ist dann nur unsichtbar – und
    // durch `allowsHitTesting(opacity > 0)` auch sofort bedienbar.
    @State private var opacity: Double = AppSettingsStore.shared.data.general.showStartupAnimation ? 1 : 0

    // NEU (Spielerei: hüpfende Kunden-Icons)

    private struct DwarfIcon: Identifiable {
        let id = UUID()
        let path: String
    }

    // Bis zu 5 Icons von Kunden, die überhaupt ein Icon gesetzt haben.
    // Bleibt leer, falls kein Kunde eines hat – die Sprung-Ebene rendert
    // dann einfach nichts, kein Sonderfall nötig.
    @State private var dwarfIcons: [DwarfIcon] = []

    // Eigene, von `opacity` UNABHÄNGIGE Deckkraft nur für die Icons. Das
    // äußere `.opacity(opacity)`-Modifier multipliziert sich mit diesem
    // Wert, wodurch die Icons beim finalen Ausblenden des ganzen Overlays
    // automatisch mit verschwinden, ohne dass hier zusätzlicher Code
    // nötig wäre.
    @State private var dwarfsOpacity: Double = 0

    // GEÄNDERT (auf Wunsch: gleichmäßige Bewegung statt Sprung-Raster):
    // Die Animation läuft jetzt vollständig ZEITBASIERT über eine
    // `TimelineView(.animation)` in `body` (siehe `dwarfIconView`).
    //
    // Vorher war es ein `hopStep`-Zähler, der alle 0,45 s per
    // Feder-Animation um 45° weitersprang: Die Bewegung war dadurch alles
    // andere als gleichmäßig (jeder Sprung beschleunigte und bremste
    // wieder ab) und die Winkelgeschwindigkeit hing an der Taktung des
    // Timers. Aus einer kontinuierlichen Zeit lassen sich dagegen ALLE
    // drei Bewegungen exakt und unabhängig voneinander berechnen:
    // gleichmäßige Kreisbahn, Neigung rechts/links, zwei Sprünge pro
    // Neigung.
    ///
    /// Startzeitpunkt der Animation. Alle Phasen werden daraus berechnet,
    /// damit die Neigung beim Erscheinen neutral beginnt und nicht
    /// mitten in einer Phase einsetzt.
    @State private var hopStartDate = Date()

    // MARK: - Parameter der Start-Animation
    //
    // Alle Werte bewusst hier oben an einer Stelle – zum Nachjustieren
    // des "Gefühls" genügt es, diese Zeilen anzupassen.

    /// Ob die Deko-Ebene gerade gerendert werden soll.
    ///
    /// WICHTIG (`TimelineView`): Diese Sperre ist NICHT optional. Eine
    /// `TimelineView(.animation)` fordert sonst bis zum Ende der
    /// App-Laufzeit jeden Bildschirm-Refresh an – auch wenn das Overlay
    /// längst auf `opacity 0` steht, denn Transparenz hält die View
    /// weiterhin im Baum. Deshalb wird sie erst NACH dem Ausblenden
    /// abgeschaltet.
    @State private var isHopping = false

    /// Ob die Icons bereits aus den GELADENEN Kundendaten gewählt wurden.
    /// Eigener Schalter statt `dwarfIcons.isEmpty`, weil die Icons jetzt
    /// schon vorher aus dem Zwischenspeicher erscheinen können.
    @State private var didPickDwarfIcons = false

    /// Dauer einer vollen Umrundung (konstante Winkelgeschwindigkeit).
    ///
    /// Vorher: 45° pro 0,45 s – rechnerisch ~3,6 s pro Umrundung, durch
    /// das Feder-Ein-/Ausschwingen pro Sprung gefühlt noch unruhiger.
    /// Jetzt bewusst ruhiger.
    private let hopRevolutionDuration: TimeInterval = 6.5
    /// Dauer EINER Neigungsphase – also wie lange sie nach rechts bzw.
    /// nach links geneigt sind.
    private let hopTiltPhaseDuration: TimeInterval = 0.95
    /// Maximale Neigung in Grad.
    private let hopTiltAngle: Double = 8
    /// Anteil einer Phase, über den die Neigung weich einfedert (statt
    /// hart von rechts nach links zu springen).
    private let hopTiltLeanInFraction: Double = 0.3
    /// Wie weit ein Icon beim Sprung nach AUSSEN wandert.
    private let hopLift: CGFloat = 3
    /// Zusätzlicher Skalierungs-Puls pro Sprung.
    private let hopScaleAmount: CGFloat = 0.12

    private let dwarfIconDiameter: CGFloat = 22
    private let dwarfOrbitRadius: CGFloat = 62

    @State private var loadAttempt = 0
    private var startupError: String? {
        projectManager.startupErrorMessage ?? mediaLibraryManager.startupErrorMessage
    }
    private var dataReady: Bool { projectManager.isDataReady && mediaLibraryManager.isDataReady }

    var body: some View {
        ZStack {
            // Volldeckendes Grau statt eines transparenten Overlays –
            // damit während des Ladens NICHTS vom eigentlichen UI
            // dahinter durchscheint (kein "Blitzen" von halb
            // initialisiertem Content).
            Color(NSColor.windowBackgroundColor)
                .ignoresSafeArea()

            if let startupError {
                VStack(spacing: 16) {
                    Text("Daten konnten nicht geladen werden").font(.headline)
                    Text(startupError).multilineTextAlignment(.center)
                    Text("Die gespeicherten Daten bleiben unverändert. Prüfe den Datenbankordner und versuche es erneut.")
                        .multilineTextAlignment(.center)
                    HStack {
                        Button("Datenbankordner öffnen") {
                            NSWorkspace.shared.open(AppStorageLocations.databaseRootURL)
                        }
                        Button("Erneut versuchen") { loadAttempt += 1 }
                    }
                }
                .padding(32)
                .frame(maxWidth: 560)
            } else {
                ProgressView().controlSize(.large)
            }

            // NEU (Spielerei): Die Kunden-Icons, im Kreis um den Spinner
            // herum angeordnet – siehe `dwarfIconView` für die eigentliche
            // Bewegung.
            //
            // GEÄNDERT: als `TimelineView(.animation)`. Sie liefert pro
            // Bild einen Zeitstempel, aus dem Position, Neigung und
            // Sprungphase berechnet werden. Nur so ist die Kreisbewegung
            // WIRKLICH gleichmäßig (siehe Doku an `hopStartDate`) und die
            // drei Bewegungen bleiben unabhängig voneinander.
            if startupError == nil, isHopping, !dwarfIcons.isEmpty {
                TimelineView(.animation) { context in
                    let elapsed = context.date.timeIntervalSince(hopStartDate)
                    ForEach(Array(dwarfIcons.enumerated()), id: \.element.id) { index, icon in
                        dwarfIconView(icon, index: index, elapsed: elapsed)
                    }
                }
                .opacity(dwarfsOpacity)
            }
        }
        .opacity(opacity)
        // `opacity > 0` statt eines festen `true`/`false`: verhindert,
        // dass während der Fade-Out-Animation selbst noch Klicks
        // durchkommen, ohne die App aber schon VOR Ende der Animation
        // bedienbar zu machen.
        .allowsHitTesting(opacity > 0)
        .task {
            // Läuft automatisch als strukturierte Nebenläufigkeit direkt
            // beim ersten Erscheinen dieser View – exakt einmal pro
            // App-Start, da `ContentView` (und damit dieses Overlay) nur
            // einmal erzeugt wird.
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await projectManager.loadInitialData() }
                group.addTask { await mediaLibraryManager.loadInitialData() }
                group.addTask { await AudioPlaybackService.shared.warmUpAudioEngine() }
            }
            // NEU (Bugfix "hüpfende Icons sind nie zu sehen"): erst
            // sicherstellen, dass die Icons überhaupt erschienen sind UND
            // lange genug zu sehen waren – siehe
            // `waitUntilDwarfsWereVisibleLongEnough()`.
            //
            // Ohne das wurde direkt nach dem Laden ausgeblendet. Die Icons
            // entstehen aber erst, wenn `projectManager.clients` das erste
            // Mal gefüllt ist (siehe `.onChange` unten) – und das passiert
            // beim Lesen der Datenbank oft erst GANZ am Ende von
            // `loadInitialData()`. Sie erschienen dadurch im selben Moment,
            // in dem das Overlay schon wieder ausblendete: Man sah sie
            // entweder gar nicht oder nur als kurzes Aufblitzen ohne einen
            // einzigen Sprung.
            //
            // GEÄNDERT (Einstellungen-Ausbau): Warten nur, wenn der
            // Startbildschirm überhaupt eingeschaltet ist – sonst würde
            // das Abschalten der Animation die App paradoxerweise
            // langsamer starten lassen (es würde weiterhin bis zu 1,3 s
            // gewartet, nur eben unsichtbar).
            // NEU (Startup-Preload, 2026-09-29): Jetzt liegen alle Kunden und
            // Projekte im Speicher (siehe `ProjectManager.loadInitialData`)
            // – hier beginnt das Vorladen. Bewusst VOR dem Warten auf die
            // hüpfenden Icons angestoßen: Dadurch läuft es parallel zur
            // restlichen Start-Animation und kostet in aller Regel gar keine
            // zusätzliche Zeit (siehe `waitUntilReady()` unten).
            guard dataReady, !Task.isCancelled else { return }
            StartupPreloader.shared.start(clients: projectManager.clients, projectManager: projectManager)

            let showsStartupAnimation = AppSettingsStore.shared.data.general.showStartupAnimation
            if showsStartupAnimation {
                await waitUntilDwarfsWereVisibleLongEnough()
            }

            // Keep the startup animation visible until the recent pinboards
            // and projects are prepared. A stalled external service has a
            // safety timeout; normal completion proceeds immediately.
            await StartupPreloader.shared.waitUntilReady()
            guard !Task.isCancelled else { return }

            // NEU: Die Deko-Ebene wird nicht mehr gebraucht – erst NACH
            // dem Ausblenden abschalten, damit die Icons noch normal
            // mit-ausblenden können (siehe `isHopping`).
            withAnimation(.easeOut(duration: 0.4)) {
                opacity = 0
            }
            try? await Task.sleep(for: .milliseconds(500))
            isHopping = false
            dwarfIcons = []
        }
        // NEU (Spielerei): Sobald `projectManager.clients` zum ersten Mal
        // befüllt ist, werden bis zu 5 zufällige Kunden-Icons ausgewählt.
        // `didPickDwarfIcons` als Guard sorgt dafür, dass das nur EINMAL
        // passiert, auch falls sich `clients` danach noch weiter ändert
        // (z.B. durch den Reconcile-Pass).
        //
        // WICHTIG: NICHT mehr über `dwarfIcons.isEmpty` als Guard – die
        // Icons können jetzt schon vorher aus dem Zwischenspeicher
        // erscheinen (siehe `onAppear` unten), dieser Guard würde das
        // Nachreichen der echten Daten dann blockieren.
        .onChange(of: projectManager.clients.count) { _, newCount in
            guard newCount > 0, !didPickDwarfIcons else { return }
            // GEÄNDERT (Einstellungen-Ausbau): Ohne Startbildschirm wird
            // auch keine Deko-Ebene aufgebaut – sonst liefe die
            // `TimelineView(.animation)` unsichtbar mit und würde
            // weiterhin jeden Bildschirm-Refresh anfordern.
            guard AppSettingsStore.shared.data.general.showStartupAnimation else { return }
            didPickDwarfIcons = true

            // Aus dem Zwischenspeicher geladene Icons sind gültig (alle
            // Dateien existieren noch) -> NICHT austauschen, sonst würden
            // die Icons mitten in der laufenden Animation sichtbar
            // wechseln.
            if hasUsableCachedDwarfIcons { return }

            let icons = pickRandomDwarfIcons()
            guard !icons.isEmpty else { return }
            dwarfIcons = icons
            storeDwarfIconPaths(icons)
            hopStartDate = Date()
            withAnimation(.easeIn(duration: 0.2)) {
                dwarfsOpacity = 1
            }
            isHopping = true
        }
        // NEU ("Icons sollen NOCH früher erscheinen"): Die zuletzt
        // benutzten Icon-Pfade werden in `UserDefaults` gemerkt und damit
        // SOFORT beim ersten Bild gezeigt – noch bevor die Datenbank
        // gelesen ist (bis dahin sind die Kunden-Icons unbekannt).
        .onAppear {
            guard AppSettingsStore.shared.data.general.showStartupAnimation else { return }
            showCachedDwarfIconsIfPossible()
        }
    }

    // MARK: - Zwischenspeicher der Icons ("früher erscheinen")

    /// Gemerkte Icon-Pfade der letzten Sitzung. Bewusst nur die Pfade –
    /// die Datenbank wird davon nicht berührt.
    private static let cachedDwarfIconPathsKey = "startupDwarfIconPaths"

    /// Ob die Icons AUS DEM ZWISCHENSPEICHER stammen und noch gültig sind.
    private var hasUsableCachedDwarfIcons: Bool {
        !cachedIconPaths.isEmpty && Set(cachedIconPaths) == Set(dwarfIcons.map(\.path))
    }

    /// Die zuletzt gemerkten Pfade (leer, wenn es keine gibt).
    private var cachedIconPaths: [String] {
        UserDefaults.standard.stringArray(forKey: Self.cachedDwarfIconPathsKey) ?? []
    }

    /// Zeigt die gemerkten Icons sofort an – aber nur, wenn es sie noch
    /// gibt. Ist auch nur eine Datei verschwunden (Kunde gelöscht, Icon
    /// entfernt), wird der Zwischenspeicher verworfen und stattdessen auf
    /// die echten Daten gewartet; sonst würde an dieser Stelle ein
    /// Platzhalter-Kreis auftauchen.
    private func showCachedDwarfIconsIfPossible() {
        let paths = cachedIconPaths
        guard !paths.isEmpty else { return }
        guard paths.allSatisfy({ FileManager.default.fileExists(atPath: $0) }) else {
            UserDefaults.standard.removeObject(forKey: Self.cachedDwarfIconPathsKey)
            return
        }

        dwarfIcons = paths.map { DwarfIcon(path: $0) }
        hopStartDate = Date()
        isHopping = true
        // Ohne Verzögerung – sie sollen ja SOFORT da sein.
        withAnimation(.easeIn(duration: 0.18)) {
            dwarfsOpacity = 1
        }
    }

    private func storeDwarfIconPaths(_ icons: [DwarfIcon]) {
        UserDefaults.standard.set(icons.map(\.path), forKey: Self.cachedDwarfIconPathsKey)
    }

    /// Wählt bis zu 5 zufällige, deduplizierte Icon-Pfade aus allen
    /// Kunden, die überhaupt ein Icon gesetzt haben (siehe
    /// `ProjectManager.setClientIcon`/`Client.iconPath`).
    private func pickRandomDwarfIcons() -> [DwarfIcon] {
        let iconPaths = projectManager.clients.compactMap(\.iconPath)
        guard !iconPaths.isEmpty else { return [] }
        return iconPaths.shuffled().prefix(5).map { DwarfIcon(path: $0) }
    }

    // MARK: - Sichtbarkeit der Start-Animation

    /// Höchstens so lange zusätzlich warten, bis die Icons überhaupt da
    /// sind.
    ///
    /// Nur noch ein Sicherheitsnetz für den Fall, dass die Icons NICHT aus
    /// dem Zwischenspeicher kamen (siehe `showCachedDwarfIconsIfPossible`)
    /// und die Kundendaten erst spät eintreffen. Sobald die Auswahl einmal
    /// gelaufen ist (`didPickDwarfIcons`) – auch wenn dabei nichts
    /// herauskam – wird nicht weiter gewartet.
    private let dwarfAppearGracePeriod: Duration = .milliseconds(900)

    /// Mindestzeit, die die Icons ab ihrem ERSCHEINEN zu sehen sein müssen,
    /// damit man die Bewegung tatsächlich wahrnimmt (ein Sprung dauert
    /// 0,475 s – kürzer als das wäre kein "Springen", sondern nur ein
    /// Zucken).
    ///
    /// GEÄNDERT: als Sekunden-Wert und gemessen ab `hopStartDate` (siehe
    /// `waitUntilDwarfsWereVisibleLongEnough`).
    private let dwarfMinimumVisibleSeconds: TimeInterval = 1.3

    /// NEU (Bugfix "hüpfende Icons sind nie zu sehen"): Stellt sicher, dass
    /// die Deko-Animation des Start-Overlays auch wirklich stattfindet.
    ///
    /// GEÄNDERT ("Icons sollen früher erscheinen"): Die Icons sind jetzt
    /// meist schon ab dem ersten Bild da (Zwischenspeicher, siehe
    /// `showCachedDwarfIconsIfPossible`) und hüpfen, während die Daten noch
    /// gelesen werden. Die Mindestzeit wird deshalb ab ihrem TATSÄCHLICHEN
    /// Erscheinungszeitpunkt gerechnet und nicht ab "jetzt" – sonst hätte
    /// der Zwischenspeicher den Start sogar VERLÄNGERT (Ladezeit + 1,3 s),
    /// obwohl die Icons längst zu sehen waren. In aller Regel ist die
    /// Wartezeit hier dadurch exakt 0.
    private func waitUntilDwarfsWereVisibleLongEnough() async {
        // Nur warten, wenn noch gar keine Icons da sind UND die Auswahl
        // noch nicht gelaufen ist (siehe Doku an `dwarfAppearGracePeriod`).
        if dwarfIcons.isEmpty, !didPickDwarfIcons {
            let deadline = ContinuousClock.now + dwarfAppearGracePeriod
            while dwarfIcons.isEmpty, !didPickDwarfIcons, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(40))
                if Task.isCancelled { return }
            }
        }

        // Keine Icons vorhanden (kein Kunde hat eines gesetzt) -> es gibt
        // nichts zu zeigen, also auch nicht künstlich warten.
        guard !dwarfIcons.isEmpty else { return }

        let alreadyVisibleFor = Date().timeIntervalSince(hopStartDate)
        let remaining = dwarfMinimumVisibleSeconds - alreadyVisibleFor
        guard remaining > 0 else { return }
        try? await Task.sleep(for: .seconds(remaining))
    }

    /// Baut EIN Icon in seiner aktuellen Position, Neigung und
    /// Sprungphase.
    ///
    /// Die komplette Bewegung wird aus `elapsed` (Sekunden seit
    /// `hopStartDate`) berechnet – es gibt bewusst KEINEN Zustand, der pro
    /// Bild fortgeschrieben wird. Drei voneinander unabhängige Anteile:
    ///
    /// 1. **Kreisbahn**: Winkel wächst linear mit der Zeit, also
    ///    konstante Geschwindigkeit im Uhrzeigersinn. Steigender Winkel
    ///    entspricht in SwiftUIs Koordinatensystem (y-Achse zeigt nach
    ///    unten) einer Drehung im Uhrzeigersinn.
    /// 2. **Neigung**: Eine Phase nach rechts, eine nach links, dann
    ///    wieder rechts … Mit einer kurzen Einfederung am Anfang jeder
    ///    Phase statt eines harten Umschlagens.
    /// 3. **Zwei Sprünge pro Neigungsphase**: Der Sprung hebt sie nach
    ///    AUSSEN (radial), damit er zur Kreisbahn passt, und pulst
    ///    zusätzlich leicht in der Größe.
    @ViewBuilder
    private func dwarfIconView(_ icon: DwarfIcon, index: Int, elapsed: TimeInterval) -> some View {
        let total = max(dwarfIcons.count, 1)

        // 1) Gleichmäßige Kreisbewegung.
        let baseAngle = 360.0 / Double(total) * Double(index)
        let angleDegrees = baseAngle + elapsed / hopRevolutionDuration * 360
        let radians = angleDegrees * .pi / 180

        // 2) Neigung: gerade Phasen nach rechts, ungerade nach links.
        let phaseProgress = elapsed / hopTiltPhaseDuration
        let phaseIndex = Int(floor(phaseProgress))
        let fractionInPhase = phaseProgress - floor(phaseProgress)
        let direction: Double = (phaseIndex % 2 == 0) ? 1 : -1
        let leanIn = min(1, fractionInPhase / hopTiltLeanInFraction)
        let tilt = hopTiltAngle * direction * leanIn

        // 3) Zwei Sprünge pro Phase (also einer pro halber Phase).
        let bounceDuration = hopTiltPhaseDuration / 2
        let bounceProgress = elapsed.truncatingRemainder(dividingBy: bounceDuration) / bounceDuration
        let bounceCurve = sin(.pi * bounceProgress)
        let lift = hopLift * bounceCurve
        let scale = 1 + hopScaleAmount * bounceCurve

        ClientIconView(path: icon.path, diameter: dwarfIconDiameter)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .scaleEffect(scale)
            .rotationEffect(.degrees(tilt))
            .offset(
                x: (dwarfOrbitRadius + lift) * cos(radians),
                y: (dwarfOrbitRadius + lift) * sin(radians)
            )
    }
}
