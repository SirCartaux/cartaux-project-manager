import SwiftUI
import AppKit

// MARK: - Allgemein

/// NEU: Bereich „Allgemein" – Rückfragen vor dem Löschen, Verhalten beim
/// Start und der Signalton.
struct GeneralSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsToggleRow(
                    title: "Vor dem Löschen nachfragen (⌘⌫)",
                    isOn: $settings.data.general.confirmDeletions,
                    help: "Gilt für Kunden, Projekte, Rechnungen, Geldeintragungen und Stammassets. ⇧⌘⌫ löscht in jedem Fall sofort – unabhängig von dieser Einstellung."
                )
                SettingsInfoRow(
                    text: "Einzelne Projekt-Dateien sind jederzeit wieder hinzuzufügen und fragen deshalb nicht nach.",
                    icon: "info.circle"
                )
            } header: {
                Label("Löschen", systemImage: "trash")
            }

            Section {
                SettingsToggleRow(
                    title: "Projekte",
                    isOn: $settings.data.general.warnBeforeDeletingProjects,
                    help: "Der Projektordner wird dabei mitsamt allen Dateien von der Festplatte gelöscht.",
                    isEnabled: settings.data.general.confirmDeletions
                )
                SettingsToggleRow(
                    title: "Kunden",
                    isOn: $settings.data.general.warnBeforeDeletingClients,
                    help: "Löscht den kompletten Kundenordner samt aller Projekte, Rechnungen und der Pinnwand.",
                    isEnabled: settings.data.general.confirmDeletions
                )
                SettingsToggleRow(
                    title: "Rechnungen und Geldeintragungen",
                    isOn: $settings.data.general.warnBeforeDeletingInvoices,
                    help: "Rechnungen werden nur aus der App entfernt – es gibt keine Datei auf der Festplatte.",
                    isEnabled: settings.data.general.confirmDeletions
                )
                SettingsToggleRow(
                    title: "Einzelne Projekt-Dateien (Assets)",
                    isOn: $settings.data.general.warnBeforeDeletingAssets,
                    help: "Normalerweise aus: Eine Datei lässt sich jederzeit erneut in den Projektordner ziehen. Wer die Warnung als Sicherheitsnetz möchte, schaltet sie hier ein.",
                    isEnabled: settings.data.general.confirmDeletions
                )
                SettingsToggleRow(
                    title: "Nicht mehr fragen (endgültiges Löschen)",
                    isOn: $settings.data.general.skipPermanentDeletionWarning,
                    help: "Vorwarnung vor dem endgültigen Löschen von Dateien ab 10 GB. Der Haken „Nicht mehr fragen“ in dieser Warnung setzt genau diese Einstellung – hier lässt sie sich wieder abschalten.",
                    isEnabled: true
                )
            } header: {
                Label("Warnungen im Einzelnen", systemImage: "exclamationmark.triangle")
            }

            Section {
                SettingsToggleRow(
                    title: "Startbildschirm mit Ladebalken zeigen",
                    isOn: $settings.data.general.showStartupAnimation,
                    help: "Überdeckt den kurzen Moment, in dem Kunden und Projekte von der Platte gelesen werden. Ohne ihn startet die App sichtbar „hüpfend“ – dafür sofort."
                )
                SettingsToggleRow(
                    title: "Zuletzt geöffnete Auswahl wiederherstellen",
                    isOn: $settings.data.general.rememberLastSelection,
                    help: "Beim nächsten Start wieder den zuletzt ausgewählten Kunden bzw. das zuletzt geöffnete Projekt, die Rechnung oder die Geldeintragung anzeigen."
                )
            } header: {
                Label("Start", systemImage: "power")
            }

            Section {
                SettingsToggleRow(
                    title: "Signalton bei Fehlern",
                    isOn: $settings.data.general.beepOnError,
                    help: "Kurzer Ton, wenn eine Aktion nicht ausgeführt werden konnte – zum Beispiel „Im Finder zeigen“ für einen Ordner, den es nicht mehr gibt."
                )                // NEU (2026-10-02): Der Papierkorb-Klang von macOS beim Löschen.
                SettingsToggleRow(
                    title: "Papierkorb-Klang beim Löschen",
                    isOn: $settings.data.general.playDeletionSound,
                    help: "Derselbe Ton wie im Finder, wenn etwas in den Papierkorb wandert – beim Löschen von Dateien, Assets, Kunden, Projekten und Bibliothek-Einträgen. Mehrere Dateien auf einmal ergeben einen Ton, nicht ein Rattern."
                )            } header: {
                Label("Rückmeldung", systemImage: "speaker.wave.2")
            }
        }
    }
}

// MARK: - Darstellung

/// NEU: Bereich „Darstellung" – Erscheinungsbild, Akzentfarbe,
/// Schriftgröße, Bewegung und Karten-Optik.
struct AppearanceSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsSegmentedRow(
                    title: "Erscheinungsbild",
                    selection: $settings.data.appearance.theme,
                    options: AppTheme.allCases,
                    label: { $0.displayName },
                    help: "„Wie System“ folgt weiterhin den macOS-Einstellungen. Hell oder Dunkel erzwingt dauerhaft ein Erscheinungsbild – praktisch etwa auf einem zweiten, sehr hellen Monitor."
                )
                SettingsRow(title: "Akzentfarbe") {
                    HStack(spacing: 8) {
                        Picker("", selection: $settings.data.appearance.accent) {
                            ForEach(AppAccent.allCases) { accent in
                                Text(accent.displayName).tag(accent)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 200)

                        // NEU: Kleine Vorschau der gewählten Farbe. Ein
                        // Menüeintrag „Blau" zeigt die Farbe selbst nicht –
                        // ohne dieses Feld müsste man die Einstellung
                        // ausprobieren, um zu wissen, was einen erwartet.
                        Circle()
                            .fill(settings.data.appearance.accent.color ?? Color.accentColor)
                            .frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Color.gray.opacity(0.3)))
                    }
                }
            } header: {
                Label("Erscheinungsbild", systemImage: "paintpalette")
            } footer: {
                Text("Die Akzentfarbe färbt Knöpfe, Schalter und Auswahlmarkierungen in der gesamten App.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                SettingsSegmentedRow(
                    title: "Schriftgröße",
                    selection: $settings.data.appearance.fontScale,
                    options: AppFontScale.allCases,
                    label: { $0.displayName },
                    help: "Skaliert sämtliche Schriften der App gleichmäßig – die Abstufungen zwischen Überschrift und Fließtext bleiben dabei erhalten. Die Wirkung ist sofort sichtbar: Dieses Fenster selbst stellt sich mit um."
                )
            } header: {
                Label("Schrift", systemImage: "textformat.size")
            }

            Section {
                SettingsSegmentedRow(
                    title: "Zeilenhöhe",
                    selection: $settings.data.appearance.rowDensity,
                    options: RowDensity.allCases,
                    label: { $0.displayName },
                    help: "Bestimmt den vertikalen Innenabstand der Einträge in Kunden- und Projektliste. „Kompakt“ zeigt bei gleicher Fenstergröße deutlich mehr Einträge."
                )
                SettingsRow(title: "Ecken der Karten", help: "0 = eckig, 20 = stark abgerundet.") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.data.appearance.cardCornerRadius, in: 0...20, step: 1)
                            .frame(width: 180)
                        Text("\(Int(settings.data.appearance.cardCornerRadius)) pt")
                            .font(.appFont(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)
                        RoundedRectangle(cornerRadius: settings.data.appearance.cardCornerRadius)
                            .fill(Color.accentColor.opacity(0.18))
                            .overlay(
                                RoundedRectangle(cornerRadius: settings.data.appearance.cardCornerRadius)
                                    .strokeBorder(Color.accentColor.opacity(0.6))
                            )
                            .frame(width: 44, height: 26)
                    }
                }
            } header: {
                Label("Formen", systemImage: "square.on.circle")
            }

            Section {
                SettingsToggleRow(
                    title: "Animationen",
                    isOn: $settings.data.appearance.enableAnimations,
                    help: "Hauptschalter für alle dekorativen Bewegungen der App. Wirkt zusätzlich zu „Bewegung reduzieren“ in den macOS-Systemeinstellungen."
                )
                SettingsToggleRow(
                    title: "Karten heben sich beim Überfahren an",
                    isOn: $settings.data.appearance.enableHoverLift,
                    help: "Kunden- und Projektzeilen heben sich beim Überfahren leicht an und bekommen einen Schatten.",
                    isEnabled: settings.data.appearance.enableAnimations
                )
                SettingsToggleRow(
                    title: "Buchstaben springen beim Anklicken",
                    isOn: $settings.data.appearance.enableLetterWave,
                    help: "Beim Klick auf eine Kunden- oder Projektzeile hüpfen die Buchstaben des Namens kurz nacheinander.",
                    isEnabled: settings.data.appearance.enableAnimations
                )
            } header: {
                Label("Bewegung", systemImage: "sparkles")
            }
        }
    }
}

// MARK: - Kundenliste (Seitenleiste)

/// NEU: Bereich „Kundenliste" – Aufbau, Inhalt und Reihenfolge der linken
/// Spalte.
struct SidebarSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsPickerRow(
                    title: "Reihenfolge",
                    selection: $settings.data.sidebar.sortOrder,
                    options: ClientSortOrder.allCases,
                    label: { $0.displayName },
                    help: "„Eigene Reihenfolge“ ist das bisherige Verhalten: Kunden lassen sich in der Liste per Drag & Drop verschieben."
                )
                SettingsRow(title: "Breite der Seitenleiste", help: "Wird beim Ziehen des Randes automatisch nachgeführt und beim nächsten Start wiederhergestellt.") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.data.sidebar.width, in: 140...440, step: 4)
                            .frame(width: 180)
                        Text("\(Int(settings.data.sidebar.width)) pt")
                            .font(.appFont(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Label("Anordnung", systemImage: "arrow.up.arrow.down")
            }

            Section {
                SettingsToggleRow(
                    title: "Symbol links vor dem Namen",
                    isOn: $settings.data.sidebar.showClientIcons,
                    help: "Das pro Kunde gesetzte Bild bzw. – wenn keines gesetzt ist – der Kreis mit dem Anfangsbuchstaben. Abschalten schafft Platz für lange Namen in einer schmalen Seitenleiste."
                )
                SettingsToggleRow(
                    title: "Farb-Tags",
                    isOn: $settings.data.sidebar.showClientTags,
                    help: "Die kleinen Farbpunkte vor dem Kundennamen."
                )
                SettingsToggleRow(
                    title: "Grüner Aktiv-Punkt",
                    isOn: $settings.data.sidebar.showActiveIndicator,
                    help: "Erscheint automatisch, solange der Kunde mindestens ein aktives Projekt hat."
                )
            } header: {
                Label("Symbole", systemImage: "tag")
            }

            Section {
                SettingsToggleRow(
                    title: "Anzahl der Projekte",
                    isOn: $settings.data.sidebar.showProjectCount,
                    help: "Zeigt rechts in jeder Zeile, wie viele Projekte der Kunde hat."
                )
                SettingsToggleRow(
                    title: "Anzahl der Rechnungen",
                    isOn: $settings.data.sidebar.showInvoiceCount,
                    help: "Zeigt rechts in jeder Zeile, wie viele Rechnungen bereits für diesen Kunden geschrieben wurden."
                )
            } header: {
                Label("Zusatzangaben", systemImage: "number")
            }

            Section {
                SettingsToggleRow(
                    title: "„Bibliothek“-Eintrag anzeigen",
                    isOn: $settings.data.sidebar.showLibraryEntry,
                    help: "Der Umschalter für Musik, Soundeffekte und Medien. Ausblenden lohnt, wenn Sie die Bibliothek nicht nutzen – der Kundenbereich gewinnt dadurch sichtbar Platz."
                )
            } header: {
                Label("Bibliothek", systemImage: "music.note.list")
            }
        }
    }
}

// MARK: - Projektliste

/// NEU: Bereich „Projektliste" – Sortierung, Gruppierung und Zusatzangaben
/// in der mittleren Spalte.
struct ListSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsPickerRow(
                    title: "Sortierung",
                    selection: $settings.data.list.projectSortOrder,
                    options: ProjectSortOrder.allCases,
                    label: { $0.displayName },
                    help: "Innerhalb einer Tagesgruppe und für die Reihenfolge der Gruppen selbst."
                )
                SettingsToggleRow(
                    title: "Nach Kalendertag gruppieren",
                    isOn: $settings.data.list.groupProjectsByDate,
                    help: "Fasst Projekte desselben Tages unter einer Überschrift zusammen („Heute“, „Gestern“, dann das Datum). Ohne Gruppierung erscheint eine einzige, flache Liste."
                )
                SettingsToggleRow(
                    title: "Inaktive Projekte ausblenden",
                    isOn: $settings.data.list.hideInactiveProjects,
                    help: "Projekte, die per Kontextmenü auf „inaktiv“ gestellt wurden, verschwinden aus der Liste. Die Einstellung des Projekts bleibt erhalten – sie tauchen nach dem Ausschalten wieder auf."
                )
            } header: {
                Label("Sortierung und Gruppierung", systemImage: "arrow.up.arrow.down")
            }

            Section {
                SettingsRow(
                    title: "Breite der Projektliste",
                    help: "Die mittlere Spalte mit den Projekten. Wird beim Ziehen des Trennstegs automatisch nachgeführt und beim nächsten Start wiederhergestellt.") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.data.list.projectColumnWidth, in: 220...620, step: 4)
                            .frame(width: 180)
                        Text("\(Int(settings.data.list.projectColumnWidth)) pt")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .leading)
                    }
                }
            } header: {
                Label("Spaltenbreite", systemImage: "arrow.left.and.right")
            }

            Section {
                SettingsToggleRow(
                    title: "Anzahl der Dateien",
                    isOn: $settings.data.list.showAssetCount,
                    help: "Zeigt in jeder Projektzeile, wie viele Dateien, Ordner und Links es enthält."
                )
                SettingsToggleRow(
                    title: "Zeitangabe",
                    isOn: $settings.data.list.showTimerBadge,
                    help: "Zeigt die bisher gestoppte Zeit des Projekt-Timers in der Zeile."
                )
                SettingsToggleRow(
                    title: "Datumsangabe",
                    isOn: $settings.data.list.showProjectDate,
                    help: "Zeigt das Projektdatum in der Zeile – auch dann, wenn die Gruppierung nach Kalendertag ausgeschaltet ist."
                )
            } header: {
                Label("Angaben in der Zeile", systemImage: "text.alignleft")
            }

            Section {
                SettingsToggleRow(
                    title: "Symbole für Dateitypen",
                    isOn: $settings.data.list.showAssetIcons,
                    help: "Das kleine Vorschausymbol vor jedem Dateinamen im geöffneten Projekt."
                )
                SettingsToggleRow(
                    title: "Dateiendungen ausblenden",
                    isOn: $settings.data.list.hideFileExtensions,
                    help: "Zeigt „clip“ statt „clip.mp4“. Betrifft ausschließlich die Anzeige – Ordnername und Dateiname auf der Festplatte bleiben unverändert."
                )
            } header: {
                Label("Dateien", systemImage: "doc")
            }
        }
    }
}

// MARK: - Neue Projekte

/// NEU: Bereich „Neue Projekte" – Vorgaben, die beim Anlegen eines Projekts
/// automatisch gesetzt werden.
struct ProjectSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsToggleRow(
                    title: "Vorlage in den Projektordner kopieren",
                    isOn: $settings.data.projects.copyTemplateOnCreate,
                    help: "Kopiert die unter „Dateien & Ordner“ gewählte Premiere-Pro-Datei unter dem Projektnamen in den neuen Ordner. Ausgeschaltet entsteht ein leerer Projektordner."
                )
                SettingsToggleRow(
                    title: "Neues Projekt sofort öffnen",
                    isOn: $settings.data.projects.openNewProjectImmediately,
                    help: "Springt nach dem Anlegen direkt in das neue Projekt, statt in der Liste zu bleiben."
                )
                SettingsToggleRow(
                    title: "Ordner im Finder zeigen",
                    isOn: $settings.data.files.revealNewProjectInFinder,
                    help: "Öffnet nach dem Anlegen den frisch erstellten Projektordner im Finder."
                )
            } header: {
                Label("Beim Anlegen", systemImage: "folder.badge.plus")
            }

            Section {
                SettingsToggleRow(
                    title: "Als aktiv anlegen",
                    isOn: $settings.data.projects.newProjectIsActive,
                    help: "Aktive Projekte erscheinen in der Projektliste grün hinterlegt und zählen für den grünen Punkt in der Kundenliste. Deaktivieren lässt sich jedes Projekt jederzeit über sein Kontextmenü."
                )
                SettingsToggleRow(
                    title: "Timer-Automatik einschalten",
                    isOn: $settings.data.projects.newProjectTimerAutomatic,
                    help: "Startet und pausiert den Projekt-Timer automatisch, sobald eines der unter „Zeiterfassung“ gewählten Programme im Vordergrund ist."
                )
                SettingsToggleRow(
                    title: "Upload-Fenster geöffnet",
                    isOn: $settings.data.projects.newProjectTransferPanelOpen,
                    help: "Die rechte Hälfte der Projektansicht startet mit ausgeklapptem transfer.it-Bereich."
                )
            } header: {
                Label("Voreinstellungen des Projekts", systemImage: "slider.horizontal.below.rectangle")
            }
        }
    }
}

// MARK: - Zeiterfassung

/// NEU: Bereich „Zeiterfassung" – die Automatik-Erkennung des Projekt-
/// Timers. Die Liste der beobachteten Programme war bisher fest im
/// Quelltext verdrahtet (siehe AppActivityMonitor); da Adobe seine
/// Bundle-IDs zwischen Versionen ändert, war das eine Änderung, für die man
/// auf ein Programm-Update warten musste.
struct TimerSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    @State private var showingManualEntry = false
    @State private var manualBundleID = ""
    @State private var manualName = ""
    @State private var appToDelete: WatchedApp?

    /// Das gerade vorn stehende Programm samt Urteil, ob die Erkennung darauf
    /// reagieren kann (siehe die Statuszeile in `body`).
    struct FrontmostAppStatus {
        var name: String = "–"
        var bundleID: String = ""
        var isWatched: Bool = false
        /// NEU (2026-10-03): Steht gerade DIESES Programm vorn? Dann braucht
        /// die Statuszeile einen eigenen Text – es zählt nie als beobachtet
        /// (siehe `AppActivityMonitor.matchesWatchedApp`), „steht NICHT auf
        /// der Liste" wäre aber irreführend.
        var isOwnApp: Bool = false
    }

    @State private var frontmost = FrontmostAppStatus()

    /// ⚠️ Frisch gelesen bei jedem Anzeigen UND alle zwei Sekunden: Die Frage
    /// "warum reagiert die Automatik nicht?" stellt man sich, während man in das
    /// andere Programm wechselt – eine Angabe, die dabei veraltet, wäre nutzlos.
    /// Zwei Sekunden genügen dafür und kosten praktisch nichts.
    private func refreshFrontmost() {
        let app = NSWorkspace.shared.frontmostApplication
        frontmost = FrontmostAppStatus(
            name: app?.localizedName ?? "Unbekannt",
            bundleID: app?.bundleIdentifier ?? "–",
            isWatched: AppActivityMonitor.matchesWatchedApp(app?.bundleIdentifier),
            isOwnApp: app?.bundleIdentifier != nil
                && app?.bundleIdentifier == Bundle.main.bundleIdentifier
        )
    }

    private var frontmostStatusText: String {
        // Das eigene Programm ist ein Sonderfall: Wer diesen Text liest, ist
        // gerade hier. Seit 2026-10-03 gilt dabei eine eigene Regel – ein
        // laufender Timer läuft im Verwalter WEITER (hier wird am Projekt
        // gearbeitet), ein neuer wird aber nie von hier aus gestartet.
        if frontmost.isOwnApp {
            return "Gerade im Vordergrund: \(frontmost.name) – das eigene Programm. Es hält einen laufenden Timer am Laufen, startet aber keinen neuen (dafür sorgt nur ein fremdes Programm auf der Liste)."
        }
        return frontmost.isWatched
            ? "Gerade im Vordergrund: \(frontmost.name) – wird beobachtet, ein laufendes Projekt-Timer-Set läuft also mit."
            : "Gerade im Vordergrund: \(frontmost.name) (\(frontmost.bundleID)) – steht NICHT auf der Liste. Die Automatik kann darauf nicht reagieren; in diesem Fall bei laufender App über „Programm hinzufügen…“ übernehmen."
    }

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsToggleRow(
                    title: "Automatische Zeiterfassung",
                    isOn: $settings.data.timer.automaticTimersEnabled,
                    help: "Hauptschalter – er allein startet noch keinen Timer. Zusätzlich muss die Automatik IM PROJEKT eingeschaltet sein: im Projekt auf den Timer klicken (bzw. Rechtsklick darauf) und „Automatik aktivieren“ wählen. Neue Projekte starten bewusst ohne Automatik. Außerdem läuft die Erkennung nur, solange ein Projekt in diesem Programm geöffnet ist – der Rechner kann also in Premiere Pro arbeiten, während hier die Projektansicht offen bleibt."
                )
                SettingsNumberFieldRow(
                    title: "Pause erst nach",
                    value: $settings.data.timer.pauseGraceSeconds,
                    help: "Karenzzeit beim Wechsel auf ein Programm, das NICHT auf der Liste steht. Kommt innerhalb dieser Zeit ein beobachtetes Programm (auch ein anderes) nach vorn, läuft dieselbe Sitzung ohne Unterbrechung weiter – statt in zwei Bruchstücke zu zerfallen. 0 = sofort pausieren.",
                    range: 0...300,
                    suffix: "Sekunden"
                )
                SettingsNumberFieldRow(
                    title: "Pause ab Leerlauf",
                    value: $settings.data.timer.idlePauseMinutes,
                    help: "Wird das System so lange nicht bedient (keine Mausbewegung, keine Taste), wird ein laufender Timer automatisch pausiert – auch wenn eines der beobachteten Programme weiterhin im Vordergrund ist. Beim nächsten Mausschub oder Tastendruck läuft er von selbst wieder weiter. 0 = nie pausieren.",
                    range: 0...240,
                    suffix: "Minuten"
                )
                SettingsNumberFieldRow(
                    title: "Prüfabstand",
                    value: $settings.data.timer.idleCheckSeconds,
                    help: "Wie oft die Leerlaufzeit geprüft wird. Kleiner = genauer, größer = sparsamer.",
                    range: 5...600,
                    suffix: "Sekunden"
                )
                SettingsToggleRow(
                    title: "Laufende Timer beim Beenden anhalten",
                    isOn: $settings.data.timer.pauseRunningTimersOnQuit,
                    help: "Verhindert, dass ein Timer über das Programmende hinaus weiterläuft und beim nächsten Start eine überhöhte Zeit anzeigt."
                )
            } header: {
                Label("Automatik", systemImage: "timer")
            }

            Section {
                ForEach(settings.data.timer.watchedApps) { app in
                    SettingsListRow(
                        icon: "app.dashed",
                        title: app.name.isEmpty ? app.bundleID : app.name,
                        subtitle: app.bundleID,
                        onDelete: { appToDelete = app },
                        isOn: Binding(
                            get: { app.isEnabled },
                            set: { newValue in
                                guard let index = settings.data.timer.watchedApps.firstIndex(where: { $0.id == app.id }) else { return }
                                settings.data.timer.watchedApps[index].isEnabled = newValue
                            }
                        )
                    )
                }

                if settings.data.timer.watchedApps.isEmpty {
                    Text("Noch kein Programm hinterlegt.")
                        .font(.appFont(size: 12))
                        .foregroundStyle(.secondary)
                }

                // NEU (2026-10-02): Zeigt das Programm, das GERADE vorn steht,
                // samt Bundle-ID – und ob die Erkennung darauf reagieren kann.
                //
                // ⚠️ WARUM DAS HIER STEHT: Adobe hängt an die Bundle-ID die
                // Jahresversion (`com.adobe.PremierePro.26`), in der Liste stand
                // aber `com.adobe.PremierePro`. Die Automatik lief damit ins
                // Leere – und nirgendwo war zu sehen, worauf sie eigentlich
                // wartet. Diese Zeile beantwortet genau die Frage, die man in
                // diesem Moment hat.
                SettingsInfoRow(
                    text: frontmostStatusText,
                    icon: (frontmost.isWatched || frontmost.isOwnApp) ? "checkmark.circle" : "exclamationmark.triangle"
                )

                HStack(spacing: 8) {
                    Menu("Programm hinzufügen…") {
                        // NEU: Die gerade laufenden Programme zur Auswahl –
                        // damit lässt sich die Bundle-ID nicht vertippen.
                        // Sie ist der einzige Wert, auf den die Erkennung
                        // tatsächlich achtet.
                        let candidates = runningAppCandidates()
                        if candidates.isEmpty {
                            Text("Keine passenden Programme gefunden")
                        } else {
                            ForEach(candidates, id: \.bundleID) { candidate in
                                Button(candidate.name) { add(bundleID: candidate.bundleID, name: candidate.name) }
                            }
                        }
                        Divider()
                        Button("Bundle-ID von Hand eingeben…") {
                            manualBundleID = ""
                            manualName = ""
                            showingManualEntry = true
                        }
                    }
                    .frame(width: 220)

                    Button("Standard wiederherstellen") {
                        settings.data.timer.watchedApps = WatchedApp.defaults
                    }
                    Spacer()
                }
            } header: {
                Label("Beobachtete Programme", systemImage: "app.badge.checkmark")
            } footer: {
                Text("Sobald eines der eingeschalteten Programme im Vordergrund ist, läuft der Timer eines Projekts mit eingeschalteter Automatik. Wechselt der Fokus auf ein anderes Programm, hält er erst nach der oben eingestellten Karenzzeit an – kommt bis dahin ein beobachtetes Programm (auch ein anderes) zurück, läuft die Sitzung ohne Unterbrechung weiter.\n\nDer Projektverwalter selbst braucht hier KEINEN Eintrag: In ihm läuft ein gestarteter Timer immer weiter (wer dort Assets sortiert oder Zeiten prüft, arbeitet am Projekt) – gestartet wird er aber nur von einem FREMDEN Programm dieser Liste. Ebenso wird ein Timer, den die Automatik nach langer Untätigkeit angehalten hat, beim nächsten Mausschub oder Tastendruck von selbst wieder fortgesetzt.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
            // Die Statuszeile oben wird beim Erscheinen und danach alle zwei
            // Sekunden neu gelesen (siehe `refreshFrontmost`).
            .onAppear { refreshFrontmost() }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    refreshFrontmost()
                }
            }

            Section {
                SettingsInfoRow(
                    text: "Die Liste der gerade geöffneten Programme wird beim Aufklappen des Menüs erneut eingelesen – ein Programm, das erst danach gestartet wurde, erscheint also beim nächsten Öffnen des Menüs.",
                    icon: "lightbulb"
                )
            } header: {
                Label("Hinweis", systemImage: "info.circle")
            }
        }
        .alert("Programm von Hand hinzufügen", isPresented: $showingManualEntry) {
            TextField("Bundle-ID, z. B. com.adobe.PremierePro", text: $manualBundleID)
            TextField("Anzeigename (optional)", text: $manualName)
            Button("Abbrechen", role: .cancel) {}
            Button("Hinzufügen") {
                add(bundleID: manualBundleID.trimmingCharacters(in: .whitespaces), name: manualName.trimmingCharacters(in: .whitespaces))
            }
            .disabled(manualBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: {
            Text("Die Bundle-ID finden Sie in der Aktivitätsanzeige oder über „Über dieses Programm“. Der Anzeigename ist nur für diese Liste.")
        }
        .alert("Programm entfernen?", isPresented: Binding(get: { appToDelete != nil }, set: { if !$0 { appToDelete = nil } }), presenting: appToDelete) { app in
            Button("Abbrechen", role: .cancel) { appToDelete = nil }
            Button("Entfernen", role: .destructive) {
                settings.data.timer.watchedApps.removeAll { $0.id == app.id }
                appToDelete = nil
            }
        } message: { app in
            Text("„\(app.name.isEmpty ? app.bundleID : app.name)“ wird nicht mehr auf Aktivierung geprüft. Bereits erfasste Zeiten bleiben natürlich erhalten.")
        }
    }

    // MARK: - Hilfsfunktionen

    private func add(bundleID: String, name: String) {
        let trimmedID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        // Doppelte Einträge wären in der Liste nicht unterscheidbar und
        // würden die Erkennung nur unnötig verlängern.
        guard !settings.data.timer.watchedApps.contains(where: { $0.bundleID == trimmedID }) else { return }
        settings.data.timer.watchedApps.append(
            WatchedApp(bundleID: trimmedID, name: name.isEmpty ? trimmedID : name)
        )
    }

    private func runningAppCandidates() -> [(name: String, bundleID: String)] {
        let alreadyWatched = Set(settings.data.timer.watchedApps.map(\.bundleID))
        return NSWorkspace.shared.runningApplications
            // Nur echte, sichtbare Anwendungen mit eigenem Bundle –
            // Hintergrunddienste und Hilfsprozesse gehören nicht in eine
            // Auswahl, die ein Mensch treffen soll.
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
            .compactMap { app in
                guard let bundleID = app.bundleIdentifier,
                      !alreadyWatched.contains(bundleID),
                      // ⚠️ BUGFIX (2026-10-03): Das EIGENE Programm gehört nicht
                      // in diese Auswahl. Über diesen Weg ist es in die Liste
                      // geraten – und hat dort echten Schaden angerichtet
                      // (die Automatik hielt den Projektverwalter selbst für
                      // Arbeitszeit und startete beim Öffnen eines Projekts
                      // sofort den Timer, siehe
                      // `AppActivityMonitor.matchesWatchedApp`).
                      bundleID != Bundle.main.bundleIdentifier
                else { return nil }
                return (app.localizedName ?? bundleID, bundleID)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
