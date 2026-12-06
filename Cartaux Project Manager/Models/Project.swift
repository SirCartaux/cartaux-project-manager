import Foundation

struct Project: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var assets: [ProjectAsset] // Jedes Projekt hat eine Liste von Assets
    // NEU: Datum, nach dem Projekte innerhalb eines Kunden sortiert und
    // gruppiert werden (siehe ProjectListView.groupedProjects). Optional mit
    // Default `nil` – analog zu ProjectAsset.folderColor – damit das
    // Codable-Format abwärtskompatibel bleibt: alte gespeicherte Projekte
    // ohne diesen Schlüssel laden weiterhin (kein Decode-Fehler), sie
    // bekommen stattdessen beim Laden einmalig einen synthetischen
    // Zeitstempel zugewiesen (siehe ProjectManager.loadFromFile-Migration).
    var projectDate: Date? = nil
    // NEU: Markiert ein Projekt als "aktiv" (grüner Hintergrund in der
    // Projektliste). Optional mit Default `nil` – gleiches Muster wie
    // `projectDate`/`ProjectAsset.folderColor` für Codable-Abwärtskompatibilität.
    // Anders als bei `projectDate` ist hier KEINE einmalige Migration beim
    // Laden nötig: `effectiveIsActive` fängt `nil` einfach als `true` ab
    // (bestehende Projekte gelten also standardmäßig als aktiv, bis sie
    // manuell über das Kontextmenü deaktiviert werden). Neue Projekte
    // bekommen den Wert explizit gesetzt (siehe ProjectManager.addProject).
    var isActive: Bool? = nil
    
    // NEU: Abgeschlossene Zeitabschnitte ("Sets") des Projekt-Timers, siehe
    // ProjectTimerSet.swift. Default `[]` – alte gespeicherte Projekte ohne
    // diesen Schlüssel laden weiterhin klaglos (gleiches
    // Abwärtskompatibilitäts-Muster wie überall sonst in diesem Projekt),
    // ihr Timer startet einfach bei "00:00" statt bei einem migrierten Wert.
    var timerSets: [ProjectTimerSet] = []
    // NEU: Startzeitpunkt des GERADE laufenden Sets, falls der Timer aktuell
    // läuft. `nil` = Timer ist pausiert/gestoppt. Wird beim Pausieren (siehe
    // ProjectManager.pauseTimer) in ein fertiges ProjectTimerSet überführt
    // und danach wieder auf `nil` gesetzt. Bewusst NICHT Teil eines
    // ProjectTimerSet, weil ein laufendes Set noch kein Ende hat.
    var timerRunningSince: Date? = nil
    // NEU (2026-10-03): Ob die AUTOMATIK diesen Timer angehalten hat.
    //
    // ⚠️ WOFÜR (gemeldeter Fehler): Die Automatik hat nach längerer Untätigkeit
    // pausiert – und danach NIE wieder von selbst gestartet, weil es dafür kein
    // Gegenstück gab (der Timer lief erst wieder an, wenn man das Programm
    // wechselte). Jetzt nimmt die Leerlauf-Prüfung den Betrieb wieder auf,
    // sobald wieder Maus/Tastatur bewegt werden – aber NUR, wenn die Automatik
    // selbst angehalten hat. Ein vom Nutzer absichtlich pausierter Timer bleibt
    // pausiert, sonst würde ihn der nächste Mausschub wieder anwerfen.
    //
    // `nil` (alle vor diesem Datum gespeicherten Projekte) gilt als `false`.
    var timerPausedByAutomation: Bool? = nil
    // NEU: Ob die Automatik-Erkennung (Premiere Pro/After Effects/
    // Photoshop/Arc + Inaktivitäts-Erkennung, siehe Feature-Plan Phase 5)
    // für dieses Projekt aktiviert ist. Optional mit Default `nil` – analog
    // zu `isActive`/`effectiveIsActive`: `nil` gilt als "deaktiviert"
    // (false), damit die Automatik standardmäßig AUS ist und Nutzer sie
    // pro Projekt bewusst über das Kontextmenü einschalten müssen (siehe
    // `effectiveTimerAutomaticEnabled` unten – GEÄNDERT von ehemals `true`).
    var timerAutomaticEnabled: Bool? = nil
    // NEU (transfer.it-Upload-Feature): Ob das Upload-Panel (rechte Hälfte
    // von ProjectDetailView) für dieses Projekt zuletzt aufgeklappt war.
    // Optional mit Default `nil` – gleiches Abwärtskompatibilitäts-Muster
    // wie `isActive`/`timerAutomaticEnabled`, `nil` gilt als "zu" (siehe
    // `effectiveTransferPanelOpen` unten).
    //
    // WICHTIG zur Erwartungshaltung: Gespeichert wird hier NUR der
    // auf/zu-Zustand, NICHT die Upload-Session selbst. Die lebt
    // ausschließlich in `TransferUploadManager` (In-Memory) und kann einen
    // App-Neustart naturgemäß nicht überleben – die WKWebView samt
    // laufendem JS gibt es dann nicht mehr. Praktisch relevant ist das
    // Feld deshalb vor allem als "harte" Quelle des zuletzt gewählten
    // Zustands; wer das nicht braucht, kann dieses Feld ersatzlos
    // streichen und sich rein auf den In-Memory-Service verlassen.
    var transferPanelOpen: Bool? = nil
    
    init(id: UUID = UUID(), name: String, assets: [ProjectAsset] = [], projectDate: Date? = nil, isActive: Bool? = nil, timerSets: [ProjectTimerSet] = [], timerRunningSince: Date? = nil, timerAutomaticEnabled: Bool? = nil, transferPanelOpen: Bool? = nil, timerPausedByAutomation: Bool? = nil) {
        self.id = id
        self.name = name
        self.assets = assets
        self.projectDate = projectDate
        self.isActive = isActive
        self.timerSets = timerSets
        self.timerRunningSince = timerRunningSince
        self.timerAutomaticEnabled = timerAutomaticEnabled
        self.transferPanelOpen = transferPanelOpen
        self.timerPausedByAutomation = timerPausedByAutomation
    }
    
    // BUGFIX (Import alter Backups): Die synthetisierte `Decodable`-
    // Konformität ignoriert `= []`-Defaults bei NICHT-optionalen
    // Properties komplett – fehlt der Key im JSON (z.B. `timerSets` in
    // einem Backup von vor Phase 5), wirft `decode(from:)` einen
    // `keyNotFound`-Fehler, unabhängig vom Default-Wert im Initializer.
    // Nur echte `Optional`-Properties bekommen automatisch
    // `decodeIfPresent`. Deshalb hier ein manueller `init(from:)`, der für
    // JEDES Feld, das potenziell aus einer älteren App-Version fehlen
    // könnte, explizit `decodeIfPresent(...) ?? Default` nutzt. Die
    // `CodingKeys`-Enum wird dabei weiterhin automatisch synthetisiert
    // (wird für die separat synthetisierte `encode(to:)` gebraucht), muss
    // hier also nicht von Hand deklariert werden.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        assets = try container.decodeIfPresent([ProjectAsset].self, forKey: .assets) ?? []
        projectDate = try container.decodeIfPresent(Date.self, forKey: .projectDate)
        isActive = try container.decodeIfPresent(Bool.self, forKey: .isActive)
        timerSets = try container.decodeIfPresent([ProjectTimerSet].self, forKey: .timerSets) ?? []
        timerRunningSince = try container.decodeIfPresent(Date.self, forKey: .timerRunningSince)
        timerAutomaticEnabled = try container.decodeIfPresent(Bool.self, forKey: .timerAutomaticEnabled)
        // NEU (2026-10-03): Merker der Automatik – siehe Kommentar bei der
        // Property oben, reines Optional, `decodeIfPresent` reicht.
        timerPausedByAutomation = try container.decodeIfPresent(Bool.self, forKey: .timerPausedByAutomation)
        // NEU (transfer.it-Upload-Feature): siehe Kommentar bei der
        // Property oben – reines Optional, `decodeIfPresent` reicht.
        transferPanelOpen = try container.decodeIfPresent(Bool.self, forKey: .transferPanelOpen)
    }
    
    // NEU: Fallback für den (nach der Migration eigentlich nie mehr
    // auftretenden) Fall, dass projectDate doch `nil` ist – vermeidet, dass
    // sich `projectDate ?? irgendwas` in der View wiederholen muss.
    // `.distantPast` sorgt dafür, dass ein solches Projekt beim Sortieren
    // (neuestes zuerst) ganz ans Ende rutscht statt fälschlich ganz nach oben.
    var effectiveDate: Date {
        projectDate ?? .distantPast
    }
    
    // NEU: Fallback analog zu `effectiveDate` – `nil` (weder von neuen
    // noch von migrierten alten Projekten explizit gesetzt) gilt als
    // "aktiv" (true), damit kein bestehendes Projekt durch das neue Feld
    // unerwartet als inaktiv erscheint.
    var effectiveIsActive: Bool {
        isActive ?? true
    }
    
    // GEÄNDERT: `nil` gilt jetzt als "Automatik deaktiviert" (false) statt
    // vorher `true` – neue wie auch bereits bestehende Projekte ohne
    // explizit gesetzten Wert starten damit standardmäßig OHNE Automatik.
    // Wurde die Automatik für ein Projekt schon einmal bewusst über das
    // Kontextmenü ein-/ausgeschaltet, bleibt der dabei explizit gesetzte
    // `true`/`false`-Wert davon unberührt.
    var effectiveTimerAutomaticEnabled: Bool {
        timerAutomaticEnabled ?? false
    }
    
    // NEU (transfer.it-Upload-Feature): Fallback analog zu
    // `effectiveTimerAutomaticEnabled` – `nil` gilt als "Panel zu".
    var effectiveTransferPanelOpen: Bool {
        transferPanelOpen ?? false
    }
    
    // NEU: Ob der Timer gerade läuft (Kontextmenü zeigt dann "Pause" statt
    // "Start" als sinnvolle Aktion).
    var isTimerRunning: Bool {
        timerRunningSince != nil
    }
    
    // NEU: Gesamtdauer des Timers – Summe aller abgeschlossenen Sets, plus
    // (falls der Timer gerade läuft) die seit `timerRunningSince` verstrichene
    // Zeit bis jetzt. Wird von ProjectTimerView live neu berechnet (siehe
    // Feature-Plan Phase 3, TimelineView), NICHT separat als eigener
    // Zähler-Wert im Modell gepflegt – so kann nie ein gespeicherter
    // Gesamtwert vom tatsächlichen Set-Inhalt abweichen.
    var timerTotalDuration: TimeInterval {
        let completed = timerSets.reduce(0) { $0 + $1.duration }
        guard let runningSince = timerRunningSince else { return completed }
        return completed + Date().timeIntervalSince(runningSince)
    }
    
    // Manuelle Hashable-Konformität (verhindert den Synthesizer-Fehler bei rekursiven Modellen)
    static func == (lhs: Project, rhs: Project) -> Bool {
        lhs.id == rhs.id
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
