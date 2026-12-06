import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Bibliothek

/// NEU: Bereich „Bibliothek" – Wiedergabe, Raster und Importverhalten für
/// Musik, Soundeffekte und Medien.
struct LibrarySettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    @State private var epidemicAPIKey = ""
    @State private var epidemicKeyStatus: String?
    @State private var isTestingEpidemicKey = false

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsPickerRow(
                    title: "Bereich beim Öffnen",
                    selection: $settings.data.library.defaultTab,
                    options: SettingsLibraryTab.allCases,
                    label: { $0.displayName },
                    help: "Welcher der drei Bereiche beim Wechsel in die Bibliothek zuerst erscheint."
                )
            } header: {
                Label("Öffnen", systemImage: "arrow.right.square")
            }

            Section {
                SettingsRow(title: "Lautstärke", help: "Mit dieser Lautstärke startet ein Track. Während der Wiedergabe lässt sie sich weiterhin am Gerät oder über die Wiedergabe-Leiste ändern.") {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Slider(value: $settings.data.library.playbackVolume, in: 0...1)
                            .frame(width: 180)
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text("\(Int((settings.data.library.playbackVolume * 100).rounded())) %")
                            .font(.appFont(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .leading)
                    }
                }
                SettingsToggleRow(
                    title: "Doppelklick startet die Wiedergabe",
                    isOn: $settings.data.library.autoPlayOnDoubleClick,
                    help: "Doppelklick auf eine Zeile bzw. eine Kachel spielt den Track ab, statt ihn nur auszuwählen."
                )
                SettingsToggleRow(
                    title: "Wellenform anzeigen",
                    isOn: $settings.data.library.showWaveforms,
                    help: "Die Wellenform in den Musik- und Soundeffekt-Zeilen. Ausschalten spart bei sehr vielen Tracks spürbar Rechenzeit beim Scrollen."
                )
            } header: {
                Label("Wiedergabe", systemImage: "play.circle")
            }

            Section {
                SettingsRow(title: "Kachelgröße", help: "Der Bereich, in dem sich die Spaltenbreite des Medien-Rasters automatisch einpendelt. Größer = weniger, dafür größere Vorschauen.") {
                    HStack(spacing: 10) {
                        NumberFieldCompact(value: $settings.data.library.tileMinWidth, range: 120...400)
                        Text("bis")
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                        NumberFieldCompact(value: $settings.data.library.tileMaxWidth, range: 160...600)
                        Text("Punkt")
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: settings.data.library.tileMinWidth) { _, newValue in
                    // Ein größeres Minimum als Maximum wäre eine unsinnige
                    // Angabe, aus der sich keine Spaltenbreite mehr ableiten
                    // lässt – das Maximum wird deshalb mitgezogen, statt die
                    // Eingabe stillschweigend wirkungslos zu machen.
                    if settings.data.library.tileMaxWidth < newValue {
                        settings.data.library.tileMaxWidth = newValue
                    }
                }
            } header: {
                Label("Medien-Raster", systemImage: "square.grid.2x2")
            }

            Section {
                SettingsToggleRow(
                    title: "Bereits vorhandene Dateien überspringen",
                    isOn: $settings.data.library.skipDuplicatesOnImport,
                    help: "Beim Hereinschieben von Dateien, die schon im Medienordner liegen, wird keine zweite Kopie angelegt. Ausschalten nur, wenn Sie bewusst Dubletten führen wollen."
                )
                SettingsToggleRow(
                    title: "Ergebnis des Imports anzeigen",
                    isOn: $settings.data.library.showImportSummary,
                    help: "Kurze Rückmeldung, wie viele Dateien übernommen und wie viele übersprungen wurden."
                )
            } header: {
                Label("Import", systemImage: "square.and.arrow.down")
            }

            Section {
                SettingsRow(title: "API-Schlüssel", help: "Wird im Schlüsselbund von macOS gespeichert, nicht in der Einstellungsdatei.") {
                    HStack(spacing: 8) {
                        SecureField("API-Schlüssel eingeben", text: $epidemicAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                        Button("Speichern") { saveEpidemicAPIKey() }
                            .disabled(epidemicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Button("Testen") { testEpidemicAPIKey() }
                            .disabled(isTestingEpidemicKey || epidemicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if isTestingEpidemicKey || epidemicKeyStatus != nil {
                    HStack(spacing: 8) {
                        Spacer().frame(width: 190)
                        if isTestingEpidemicKey {
                            ProgressView().controlSize(.small)
                        }
                        if let epidemicKeyStatus {
                            Text(epidemicKeyStatus)
                                .font(.appFont(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
            } header: {
                Label("Epidemic Sound", systemImage: "waveform")
            } footer: {
                Text("Mit einem hinterlegten Schlüssel lassen sich in den Metadaten-Editoren Titel, Künstler, Genre, Stimmung und BPM direkt von Epidemic Sound übernehmen, statt sie von Hand einzutragen.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            epidemicAPIKey = EpidemicSoundMetadataService.shared.apiKey ?? ""
        }
    }

    private func saveEpidemicAPIKey() {
        let trimmed = epidemicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        EpidemicSoundMetadataService.shared.apiKey = trimmed.isEmpty ? nil : trimmed
        epidemicKeyStatus = "Gespeichert."
    }

    /// NEU: Testet Schlüssel UND Netzwerkverbindung direkt hier über eine
    /// minimale Suchanfrage. Ohne diesen Knopf merkt man einen falschen
    /// Schlüssel erst beim nächsten Metadaten-Import – also in dem Moment,
    /// in dem man eigentlich arbeiten wollte.
    private func testEpidemicAPIKey() {
        saveEpidemicAPIKey()
        isTestingEpidemicKey = true
        epidemicKeyStatus = nil
        Task {
            do {
                _ = try await EpidemicSoundMetadataService.shared.searchTracks(term: "test", limit: 1)
                await MainActor.run {
                    epidemicKeyStatus = "Verbindung erfolgreich."
                    isTestingEpidemicKey = false
                }
            } catch {
                await MainActor.run {
                    epidemicKeyStatus = "Fehler: \(error.localizedDescription)"
                    isTestingEpidemicKey = false
                }
            }
        }
    }
}

/// NEU: Kleines Zahlenfeld für Paare wie „200 bis 320". Ein voller
/// `SettingsRow` wäre hier zu breit, deshalb ein eigener, kompakter
/// Baustein.
private struct NumberFieldCompact: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        TextField("", value: $value, format: .number.precision(.fractionLength(0)))
            .textFieldStyle(.roundedBorder)
            .frame(width: 64)
            .multilineTextAlignment(.trailing)
            .onChange(of: value) { _, newValue in
                if newValue < range.lowerBound { value = range.lowerBound }
                if newValue > range.upperBound { value = range.upperBound }
            }
    }
}

// MARK: - Pinnwand

/// NEU: Bereich „Pinnwand" – Standardstil für neue Texte und der app-weite
/// Hintergrund.
struct PinboardSettingsSection: View {
    @State private var settings = AppSettingsStore.shared
    @Environment(ProjectManager.self) private var projectManager

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsToggleRow(
                    title: "Neuer Text übernimmt den zuletzt benutzten Stil",
                    isOn: $settings.data.pinboard.newTextAdoptsLastUsedStyle,
                    help: "Bisheriges Verhalten: Wenn Sie an einem Text Schriftart, Größe oder Farbe ändern, startet der nächste neue Text mit genau diesen Werten. Ausgeschaltet startet jeder neue Text immer mit den Vorgaben darunter."
                )
            } header: {
                Label("Verhalten", systemImage: "wand.and.stars")
            }

            Section {
                SettingsPickerRow(
                    title: "Schriftart",
                    selection: $settings.data.pinboard.textFontFamily,
                    options: pinboardFontOptions,
                    label: { family in
                        guard let family else { return "Standard" }
                        return family
                    },
                    help: "Die App-Standardschrift oder eine der gängigen Systemschriften. In der Pinnwand selbst steht weiterhin das komplette Menü aller installierten Schriften zur Verfügung."
                )
                SettingsRow(title: "Schriftgröße") {
                    HStack(spacing: 10) {
                        Slider(value: $settings.data.pinboard.textSize, in: 10...120, step: 1)
                            .frame(width: 180)
                        Text("\(Int(settings.data.pinboard.textSize)) pt")
                            .font(.appFont(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 50, alignment: .leading)
                    }
                }
                SettingsPickerRow(
                    title: "Farbe",
                    selection: $settings.data.pinboard.textColor,
                    options: PinboardTextColor.allCases,
                    label: { $0.displayName }
                )
                SettingsToggleRow(
                    title: "Schlagschatten",
                    isOn: $settings.data.pinboard.textHasDropShadow,
                    help: "Macht Text auf unruhigen Hintergründen lesbar – auf einem Foto fast immer sinnvoll, auf einer hellen Fläche eher störend."
                )

                SettingsRow(title: "Vorschau") {
                    Text("Notiz")
                        .font(pinboardPreviewFont)
                        .foregroundStyle(settings.data.pinboard.textColor.color)
                        .shadow(
                            color: settings.data.pinboard.textHasDropShadow ? .black.opacity(0.45) : .clear,
                            radius: settings.data.pinboard.textHasDropShadow ? 2 : 0,
                            x: 0,
                            y: settings.data.pinboard.textHasDropShadow ? 1 : 0
                        )
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.gray.opacity(0.2))
                        )
                }
            } header: {
                Label("Stil für neue Texte", systemImage: "textformat")
            }

            Section {
                SettingsRow(title: "Standardhintergrund") {
                    if let fileName = projectManager.defaultPinboardBackgroundFileName,
                       let nsImage = NSImage(contentsOfFile: FileSystemService.shared.defaultPinboardBackgroundURL(fileName: fileName).path) {
                        HStack(spacing: 10) {
                            Image(nsImage: nsImage)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 48, height: 32)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(Color.gray.opacity(0.25), lineWidth: 0.75)
                                )
                            Text("Wird für alle Kunden ohne eigenen Hintergrund verwendet.")
                                .font(.appFont(size: 11))
                                .foregroundStyle(.secondary)
                            Button("Entfernen", role: .destructive) {
                                projectManager.removeDefaultPinboardBackground()
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            Text("Kein Standardhintergrund gesetzt.")
                                .font(.appFont(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                    }
                }
            } header: {
                Label("Hintergrund", systemImage: "photo")
            } footer: {
                Text("Ein Standardhintergrund wird im Kontextmenü einer Kunden-Pinnwand über „Als Standard festlegen“ gesetzt. Kunden mit einem eigenen Hintergrund bleiben davon unberührt.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var pinboardPreviewFont: Font {
        guard let family = settings.data.pinboard.textFontFamily else {
            return .appFont(size: min(max(settings.data.pinboard.textSize, 10), 40))
        }
        return .custom(family, size: min(max(settings.data.pinboard.textSize, 10), 40))
    }

    /// NEU: Kuratierte Auswahl statt aller installierten Schriften.
    ///
    /// Das Kontextmenü in der Pinnwand selbst listet weiterhin das
    /// Vollständige (siehe `PinboardFontMenuCache`) – dort wählt man für
    /// EINEN konkreten Text. Hier geht es um einen dauerhaften Startwert,
    /// und eine Liste mit mehreren hundert Einträgen in einem
    /// Einstellungsmenü wäre dafür schlicht unbrauchbar.
    private var pinboardFontOptions: [String?] {
        [
            nil,
            "Helvetica Neue",
            "Arial",
            "Avenir Next",
            "Futura",
            "Optima",
            "Georgia",
            "Baskerville",
            "Times New Roman",
            "Menlo",
            "Courier New",
            "Verdana",
            "Trebuchet MS",
            "Impact",
            "Chalkboard",
            "Marker Felt"
        ]
    }
}

// MARK: - Dateien & Ordner

/// NEU: Bereich „Dateien & Ordner" – die drei Wurzelordner sowie das
/// Verhalten beim Beobachten und Anzeigen von Dateien.
struct FileSettingsSection: View {
    @State private var settings = AppSettingsStore.shared
    @Environment(ProjectManager.self) private var projectManager

    @State private var overallFolderPath: String? = BookmarkService.shared.overallFolderURL?.path
    @State private var templatePath: String? = BookmarkService.shared.templateURL?.path
    @State private var mediaFolderPath: String? = BookmarkService.shared.mediaFolderURL?.path

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsPathRow(
                    title: "Projektordner",
                    path: overallFolderPath,
                    placeholder: "Kein Ordner gewählt",
                    help: "Der Wurzelordner: Darin liegt pro Kunde ein Ordner, darin pro Projekt einer.",
                    onSelect: { selectOverallFolder() },
                    onReveal: { reveal(BookmarkService.shared.overallFolderURL) }
                )
                SettingsPathRow(
                    title: "Premiere-Vorlage",
                    path: templatePath,
                    placeholder: "Keine Vorlage gewählt",
                    help: "Diese Datei wird beim Anlegen eines Projekts unter dem Projektnamen in den neuen Ordner kopiert.",
                    onSelect: { selectTemplateFile() },
                    onReveal: { reveal(BookmarkService.shared.templateURL) }
                )
                SettingsPathRow(
                    title: "Medienordner",
                    path: mediaFolderPath,
                    placeholder: "Kein Ordner gewählt",
                    help: "Das Ziel für Musik-, Soundeffekt- und Medien-Importe der Bibliothek.",
                    onSelect: { selectMediaFolder() },
                    onReveal: { reveal(BookmarkService.shared.mediaFolderURL) }
                )
            } header: {
                Label("Ordner", systemImage: "folder")
            } footer: {
                Text("Die Ordnernamen der Kunden und Projekte unterhalb dieser Wurzel sind zugleich die Ordnernamen auf der Festplatte. Ein Umbenennen in der App benennt deshalb auch den Ordner um.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                SettingsToggleRow(
                    title: "Ordner auf Änderungen überwachen",
                    isOn: $settings.data.files.watchOverallFolder,
                    help: "Erkennt Dateien, die von außen im Projektordner auftauchen (typischerweise ein Export aus Premiere Pro), und nimmt sie automatisch in die App auf – auch während ein Export noch läuft (mit Fortschrittsanzeige)."
                )
                SettingsToggleRow(
                    title: "Versteckte Dateien ignorieren",
                    isOn: $settings.data.files.ignoreHiddenFiles,
                    help: "Dateien, deren Name mit einem Punkt beginnt (z.B. .DS_Store). Ausgeschaltet erscheinen sie als gewöhnliche Dateien im Projekt – nur sinnvoll, wenn Sie bewusst mit solchen Dateien arbeiten.",
                    isEnabled: settings.data.files.watchOverallFolder
                )
                SettingsToggleRow(
                    title: "Bei gleichem Namen beide Dateien behalten",
                    isOn: $settings.data.files.keepBothOnNameClash,
                    help: "Legt man eine Datei ab, deren Name im Projektordner schon vorkommt, entsteht eine zweite Datei mit „(2)“ im Namen – wie im Finder. Ohne diese Einstellung wird die vorhandene Datei ERSETZT, was von außen nicht zu erkennen ist."
                )
            } header: {
                Label("Überwachung", systemImage: "eye")
            } footer: {
                Text("Nach dem Ausschalten der Überwachung erscheinen von außen hinzugefügte Dateien erst nach einem Neustart der App. Bereits erkannte Dateien bleiben selbstverständlich erhalten.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                SettingsToggleRow(
                    title: "Neuen Projektordner im Finder zeigen",
                    isOn: $settings.data.files.revealNewProjectInFinder,
                    help: "Nach dem Anlegen eines Projekts öffnet sich der Finder mit dem frisch erstellten Ordner."
                )
                SettingsToggleRow(
                    title: "ZIP-Archiv nach dem Packen zeigen",
                    isOn: $settings.data.files.revealZipInFinder,
                    help: "Nach dem Packen einer Datei bzw. eines Ordners zeigt der Finder das fertige Archiv."
                )
            } header: {
                Label("Im Finder zeigen", systemImage: "arrow.right.circle")
            }
        }
    }

    // MARK: - Ordnerwahl

    private func selectOverallFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Projektordner wählen"
        if panel.runModal() == .OK, let url = panel.url {
            BookmarkService.shared.saveOverallFolder(url: url)
            overallFolderPath = url.path
            // Die laufende Ordner-Beobachtung hängt fest am zuvor gewählten
            // Ordner – ohne diesen Neustart würde ein Wechsel erst nach
            // einem kompletten App-Neustart wirksam werden.
            projectManager.restartFolderWatcher()
        }
    }

    private func selectTemplateFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.message = "Premiere-Pro-Vorlage wählen (.prproj)"
        if panel.runModal() == .OK, let url = panel.url {
            BookmarkService.shared.saveTemplate(url: url)
            templatePath = url.path
        }
    }

    private func selectMediaFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Medienordner wählen"
        if panel.runModal() == .OK, let url = panel.url {
            BookmarkService.shared.saveMediaFolder(url: url)
            mediaFolderPath = url.path
        }
    }

    private func reveal(_ url: URL?) {
        guard let url else { return }
        let granted = url.startAccessingSecurityScopedResource()
        FileSystemService.shared.revealInFinder(urls: [url])
        if granted { url.stopAccessingSecurityScopedResource() }
    }
}

// MARK: - Datenbank & Sicherung

/// NEU: Bereich „Datenbank & Sicherung".
struct DatabaseSettingsSection: View {
    @State private var settings = AppSettingsStore.shared
    @Environment(ProjectManager.self) private var projectManager
    @Environment(MediaLibraryManager.self) private var mediaLibraryManager

    @State private var pendingImportURL: URL?
    @State private var errorMessage: String?
    @State private var showErrorAlert = false
    @State private var statusMessage: String?
    @State private var backupToDelete: URL?
    /// Zähler, der die Liste der Sicherungen und die Ordnergröße nach jeder
    /// Änderung neu berechnen lässt – die Werte selbst werden bewusst NICHT
    /// im Zustand gehalten, sondern bei jeder Anzeige frisch von der Platte
    /// gelesen (sie können sich auch außerhalb der App ändern).
    @State private var refreshToken = 0

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsToggleRow(
                    title: "Beim Beenden automatisch sichern",
                    isOn: $settings.data.database.autoBackupOnQuit,
                    help: "Legt beim Schließen der App eine Sicherung im Ordner „Backups“ an. Eine Sicherung enthält alle Kunden, Projekte, Rechnungen, Geldeintragungen und die Bibliothek – allerdings nur deren Beschreibungen, nicht die Bild- und Videodateien selbst."
                )
                SettingsNumberFieldRow(
                    title: "Aufbewahren",
                    value: $settings.data.database.autoBackupKeepCount,
                    help: "Wie viele automatische Sicherungen behalten werden. Ältere werden beim Anlegen einer neuen Sicherung gelöscht.",
                    range: 1...200,
                    suffix: "Sicherungen"
                )
                    .disabled(!settings.data.database.autoBackupOnQuit)
                    .opacity(settings.data.database.autoBackupOnQuit ? 1 : 0.5)

                SettingsRow(title: "Zuletzt gesichert") {
                    HStack(spacing: 8) {
                        if let date = settings.data.database.lastAutoBackupDate {
                            Text(DatabaseBackupService.formattedDate(date))
                                .font(.appFont(size: 12))
                        } else {
                            Text("Noch keine automatische Sicherung")
                                .font(.appFont(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Button("Jetzt sichern") { createBackupNow() }
                    }
                }

                if let statusMessage {
                    SettingsInfoRow(text: statusMessage, icon: "checkmark.circle")
                }
            } header: {
                Label("Automatische Sicherung", systemImage: "clock.arrow.circlepath")
            }

            Section {
                let backups = DatabaseBackupService.existingBackups()
                if backups.isEmpty {
                    Text("Noch keine Sicherung vorhanden.")
                        .font(.appFont(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(backups.prefix(5), id: \.self) { url in
                        SettingsListRow(
                            icon: "clock.arrow.circlepath",
                            title: backupTitle(url),
                            subtitle: backupSubtitle(url),
                            onDelete: { backupToDelete = url }
                        )
                    }
                    if backups.count > 5 {
                        Text("… und \(backups.count - 5) weitere")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 8) {
                    Button("Sicherungsordner im Finder zeigen") {
                        try? FileManager.default.createDirectory(
                            at: DatabaseBackupService.backupsFolderURL,
                            withIntermediateDirectories: true)
                        ExternalOpener.open(DatabaseBackupService.backupsFolderURL)
                    }
                    Spacer()
                }
            } header: {
                Label("Vorhandene Sicherungen", systemImage: "list.bullet")
            }
            .id(refreshToken)

            Section {
                SettingsRow(title: "Umfang beim Export", help: "„Exportieren“ schreibt eine einzelne Datei an einen Ort Ihrer Wahl – gedacht für eine Sicherung außerhalb des Rechners oder den Umzug auf einen anderen Mac.") {
                    SettingsToggleRow(
                        title: "Bibliothek mit exportieren",
                        isOn: $settings.data.database.includeLibraryInExport,
                        help: "Musik, Soundeffekte und Medien mitsamt ihren Angaben (Genre, Stimmung, BPM …). Ohne diese Angabe enthält die Datei nur Kunden, Projekte und Rechnungen."
                    )
                }

                SettingsButtonRow(title: "Sichern") {
                    HStack(spacing: 8) {
                        Button("Exportieren…") { exportDatabase() }
                        Button("Importieren…") { selectImportFile() }
                    }
                }

                SettingsRow(title: "Speicherort", help: "Der Ordner, in dem die App alle ihre Daten ablegt.") {
                    HStack(spacing: 8) {
                        Text("CartauxDatabase")
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                        Button("Im Finder zeigen") {
                            ExternalOpener.open(AppStorageLocations.databaseRootURL)
                        }
                        Text("· \(DatabaseBackupService.formattedSize(DatabaseBackupService.databaseSizeBytes()))")
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Label("Export und Import", systemImage: "externaldrive.fill")
            } footer: {
                Text("Der Import ERSETZT die komplette aktuelle Datenbank durch den Inhalt der gewählten Datei. Die Bild- und Videodateien selbst liegen außerhalb der Datenbank und werden davon nicht berührt.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .alert("Datenbank ersetzen?", isPresented: Binding(get: { pendingImportURL != nil }, set: { if !$0 { pendingImportURL = nil } }), presenting: pendingImportURL) { url in
            Button("Abbrechen", role: .cancel) { pendingImportURL = nil }
            Button("Ersetzen", role: .destructive) { importDatabase(from: url) }
        } message: { _ in
            Text("Die komplette aktuelle Datenbank (alle Kunden, Projekte, Rechnungen und Geldeintragungen) wird durch den Inhalt der gewählten Datei ersetzt. Dieser Schritt kann nicht rückgängig gemacht werden.")
        }
        .alert("Sicherung löschen?", isPresented: Binding(get: { backupToDelete != nil }, set: { if !$0 { backupToDelete = nil } }), presenting: backupToDelete) { url in
            Button("Abbrechen", role: .cancel) { backupToDelete = nil }
            Button("Löschen", role: .destructive) {
                DatabaseBackupService.deleteBackup(at: url)
                backupToDelete = nil
                refreshToken += 1
            }
        } message: { url in
            Text("Die Sicherung „\(url.lastPathComponent)“ wird endgültig gelöscht.")
        }
        .alert("Fehler", isPresented: $showErrorAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Unbekannter Fehler.")
        }
    }

    // MARK: - Aktionen

    private func createBackupNow() {
        do {
            try DatabaseBackupService.createBackup(
                projectManager: projectManager,
                mediaLibrary: settings.data.database.includeLibraryInExport ? mediaLibraryManager.library : nil
            )
            settings.data.database.lastAutoBackupDate = Date()
            DatabaseBackupService.pruneBackups(keeping: settings.data.database.autoBackupKeepCount)
            statusMessage = "Sicherung angelegt."
            refreshToken += 1
        } catch {
            errorMessage = "Sicherung fehlgeschlagen: \(error.localizedDescription)"
            showErrorAlert = true
        }
    }

    private func exportDatabase() {
        let panel = NSSavePanel()
        panel.message = "Datenbank exportieren"
        panel.nameFieldStringValue = "Cartaux-Datenbank.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try projectManager.exportDatabase(
                mediaLibrary: settings.data.database.includeLibraryInExport ? mediaLibraryManager.library : nil,
                to: url
            )
            statusMessage = "Export abgeschlossen."
        } catch {
            errorMessage = "Export fehlgeschlagen: \(error.localizedDescription)"
            showErrorAlert = true
        }
    }

    private func selectImportFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Datenbank-Sicherung auswählen"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        if settings.data.advanced.confirmDatabaseImport {
            pendingImportURL = url
        } else {
            importDatabase(from: url)
        }
    }

    private func importDatabase(from url: URL) {
        do {
            // `nil` bedeutet: Die Datei stammt aus einer Version VOR dem
            // Bibliothek-Feature – in dem Fall bleibt die aktuell
            // gespeicherte Bibliothek bewusst unangetastet, statt sie durch
            // eine leere zu ersetzen.
            if let importedLibrary = try projectManager.importDatabase(from: url) {
                mediaLibraryManager.library = importedLibrary
            }
            statusMessage = "Import abgeschlossen."
            refreshToken += 1
        } catch {
            errorMessage = "Import fehlgeschlagen: \(error.localizedDescription)"
            showErrorAlert = true
        }
        pendingImportURL = nil
    }

    // MARK: - Anzeige-Hilfen

    private func backupTitle(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "cartaux-", with: "")
    }

    private func backupSubtitle(_ url: URL) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? Int64 else { return url.lastPathComponent }
        return DatabaseBackupService.formattedSize(size)
    }
}

// MARK: - Erweitert

/// NEU: Bereich „Erweitert" – Speicherverhalten, Sicherheitsabfragen und
/// das Zurücksetzen aller Einstellungen.
struct AdvancedSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    @State private var showingResetAlert = false
    @State private var didReset = false

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsNumberFieldRow(
                    title: "Wartezeit beim Speichern",
                    value: $settings.data.advanced.autosaveDelayMilliseconds,
                    help: "Nach einer Änderung wird so lange gewartet, bevor die Datenbank geschrieben wird. Mehrere schnelle Änderungen werden dadurch zu einem einzigen Schreibvorgang zusammengefasst. Kurz = Änderungen sind bei einem Absturz sicherer, lang = weniger Schreibzugriffe bei sehr vielen Kunden und Projekten.",
                    range: 0...10_000,
                    suffix: "Millisekunden"
                )
                SettingsInfoRow(
                    text: "Beim Beenden der App wird immer sofort gespeichert – unabhängig von dieser Wartezeit. Es kann also höchstens der Fall eintreten, dass ein Programmabsturz die letzten Sekunden Arbeit kostet.",
                    icon: "info.circle"
                )
            } header: {
                Label("Speichern", systemImage: "internaldrive")
            }

            Section {
                SettingsToggleRow(
                    title: "Vor dem Import nachfragen",
                    isOn: $settings.data.advanced.confirmDatabaseImport,
                    help: "Ausgeschaltet wird eine importierte Datei sofort und ohne Rückfrage übernommen – der Import ersetzt dann unwiderruflich die aktuelle Datenbank."
                )
            } header: {
                Label("Rückfragen", systemImage: "questionmark.circle")
            }

            Section {
                SettingsButtonRow(title: "Alle Einstellungen zurücksetzen", help: "Setzt ausschließlich die Einstellungen auf die Werkseinstellungen zurück. Ihre Daten – Kunden, Projekte, Dateien, Rechnungen, Geldeintragungen, Zahlungsmethoden, Adressbuch und Bibliothek – bleiben vollständig unberührt.") {
                    HStack(spacing: 8) {
                        Button("Zurücksetzen…", role: .destructive) {
                            showingResetAlert = true
                        }
                        if didReset {
                            Label("Zurückgesetzt", systemImage: "checkmark.circle.fill")
                                .font(.appFont(size: 11))
                                .foregroundStyle(.green)
                        }
                    }
                }
            } header: {
                Label("Zurücksetzen", systemImage: "arrow.counterclockwise")
            } footer: {
                Text("Der Rechnungsnummern-Zähler, Ihre Rechnungssteller-Daten und die Zugriffsrechte auf die gewählten Ordner werden von diesem Zurücksetzen ebenfalls nicht angetastet – sie gehören zum Datenbestand, nicht zu den Einstellungen.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .alert("Alle Einstellungen zurücksetzen?", isPresented: $showingResetAlert) {
            Button("Abbrechen", role: .cancel) {}
            Button("Zurücksetzen", role: .destructive) {
                settings.resetToDefaults()
                didReset = true
            }
        } message: {
            Text("Alle Einstellungen in diesem Fenster werden auf die Werkseinstellungen gesetzt. Ihre Daten bleiben erhalten.")
        }
    }
}
