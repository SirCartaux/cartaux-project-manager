import SwiftUI
import AppKit

// MARK: - Bereiche der Einstellungen

/// NEU (Einstellungen-Ausbau): Die einzelnen Bereiche des Einstellungs-
/// fensters. Vorher war alles eine einzige, immer länger werdende Liste aus
/// `Section`s in EINEM `Form` – bei inzwischen über einem Dutzend Themen
/// musste man zum Ändern einer einzelnen Rechnungs-Einstellung erst an
/// Dateisystem, Epidemic Sound und Pinnwand vorbeiscrollen.
///
/// Jetzt: links eine feste Leiste mit den Bereichen (und einer Suche),
/// rechts nur der ausgewählte Bereich. Genau so ist auch das
/// macOS-Systemeinstellungsfenster aufgebaut – und es ist der Grund, warum
/// sich beliebig viele weitere Einstellungen ergänzen lassen, ohne dass
/// das Fenster unübersichtlich wird.
///
/// Die Gruppierung (`group`) entspricht den Abschnitts-Überschriften in der
/// linken Leiste.
enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case appearance
    case sidebar
    case lists
    case projects
    case timer
    case invoices
    case invoiceNumbering
    case invoiceIdentity
    case money
    case library
    case pinboard
    case delight
    case files
    case database
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Allgemein"
        case .appearance: return "Darstellung"
        case .sidebar: return "Kundenliste"
        case .lists: return "Projektliste"
        case .projects: return "Neue Projekte"
        case .timer: return "Zeiterfassung"
        case .invoices: return "Rechnungs-Vorgaben"
        case .invoiceNumbering: return "Rechnungsnummern"
        case .invoiceIdentity: return "Meine Daten & Adressbuch"
        case .money: return "Geldeintragungen"
        case .library: return "Bibliothek"
        case .pinboard: return "Pinnwand"
        case .delight: return "Alltagsversüßer"
        case .files: return "Dateien & Ordner"
        case .database: return "Datenbank & Sicherung"
        case .advanced: return "Erweitert"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .sidebar: return "sidebar.left"
        case .lists: return "list.bullet.rectangle"
        case .projects: return "folder.badge.plus"
        case .timer: return "timer"
        case .invoices: return "doc.text"
        case .invoiceNumbering: return "number"
        case .invoiceIdentity: return "person.text.rectangle"
        case .money: return "eurosign.circle"
        case .library: return "music.note.list"
        case .pinboard: return "pin.fill"
        case .delight: return "sparkles"
        case .files: return "folder"
        case .database: return "externaldrive.fill"
        case .advanced: return "slider.horizontal.3"
        }
    }

    /// Überschrift in der linken Leiste.
    var group: String {
        switch self {
        case .general, .appearance, .sidebar, .lists, .projects: return "Oberfläche"
        case .timer, .pinboard, .delight, .files: return "Arbeitsweise"
        case .invoices, .invoiceNumbering, .invoiceIdentity, .money: return "Rechnungen & Geld"
        case .library: return "Bibliothek"
        case .database, .advanced: return "Daten"
        }
    }

    /// NEU: Suchbegriffe. Ohne sie würde die Suche nur die Bereichsnamen
    /// finden – „Zahlungsziel" oder „Leerlauf" kommen darin aber gar nicht
    /// vor, obwohl genau danach gesucht wird.
    var keywords: [String] {
        switch self {
        case .general:
            return ["allgemein", "löschen", "warnung", "nachfrage", "bestätigung", "start", "startbildschirm", "overlay", "auswahl", "merken", "signalton", "ton", "beep", "cmd", "backspace"]
        case .appearance:
            return ["darstellung", "design", "thema", "hell", "dunkel", "dark", "light", "system", "akzent", "farbe", "schrift", "schriftgröße", "größe", "zoom", "animation", "bewegung", "hover", "ecken", "radius", "dichte", "kompakt"]
        case .sidebar:
            return ["seitenleiste", "sidebar", "kundenliste", "kunden", "icon", "tags", "farben", "punkt", "aktiv", "sortierung", "breite", "bibliothek"]
        case .lists:
            return ["projektliste", "projekte", "liste", "sortierung", "gruppierung", "datum", "inaktiv", "ausblenden", "dateien", "anzahl", "timer", "endung"]
        case .projects:
            return ["neues projekt", "vorlage", "template", "premiere", "aktiv", "upload", "transfer", "timer", "automatik", "öffnen"]
        case .timer:
            return ["timer", "zeiterfassung", "automatik", "leerlauf", "idle", "pausieren", "apps", "premiere", "after effects", "photoshop", "arc", "bundle"]
        case .invoices:
            return ["rechnung", "vorgabe", "zahlungsziel", "fälligkeit", "tage", "umsatzsteuer", "steuer", "hinweis", "kleinunternehmer", "notiz", "fußtext", "leistungsdatum", "zahlungsmethode", "empfänger", "adresse", "übernehmen"]
        case .invoiceNumbering:
            return ["rechnungsnummer", "nummer", "nummerierung", "zähler", "jahr", "präfix", "stellen", "ziffern", "trennzeichen", "zurücksetzen", "reset"]
        case .invoiceIdentity:
            return ["stammdaten", "absender", "rechnungssteller", "adresse", "adressbuch", "zahlungsmethode", "paypal", "iban", "bic", "bank", "meine daten"]
        case .money:
            return ["geld", "eintragung", "fiverr", "bargeld", "währung", "euro", "dollar", "usd", "eur"]
        case .library:
            return ["bibliothek", "musik", "soundeffekte", "medien", "lautstärke", "volume", "autoplay", "kachel", "raster", "wellenform", "waveform", "duplikat", "import"]
        case .pinboard:
            return ["pinnwand", "text", "schriftart", "schriftgröße", "farbe", "schatten", "stil", "hintergrund"]
        case .delight:
            return ["alltagsversüßer", "alltagsversuesser", "alltag", "kritz", "kritzelgeist", "ki", "ai", "deepseek", "token", "api", "meme", "sprechblase", "spruch", "witz", "glückskeks", "rätsel", "budget", "cent", "monat", "einblendung", "überraschung", "konfetti", "soundtrack", "horoskop", "gedicht", "orakel", "deckname", "reim", "quest", "mutprobe"]
        case .files:
            return ["dateien", "ordner", "überwachen", "watcher", "finder", "versteckt", "anzeigen", "zip", "export", "namenskonflikt", "überschreiben", "ersetzen", "kopie", "gleicher name"]
        case .database:
            return ["datenbank", "sicherung", "backup", "export", "import", "speicherort", "ordner", "größe", "automatisch"]
        case .advanced:
            return ["erweitert", "speichern", "autosave", "intervall", "verzögerung", "zurücksetzen", "reset", "werkseinstellungen", "diagnose"]
        }
    }

    /// Passt der Bereich zu einem Suchbegriff?
    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        if title.localizedCaseInsensitiveContains(trimmed) { return true }
        if group.localizedCaseInsensitiveContains(trimmed) { return true }
        return keywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }
}

// MARK: - Bausteine

/// NEU: Titel eines Unter-Abschnitts innerhalb eines Bereichs (z.B.
/// „Zahlungsmethoden" innerhalb der Stammdaten) – bewusst OHNE die feste
/// Label-Breite der übrigen Zeilen: Diese Caption gehört zu der darunter
/// liegenden Gruppe, nicht zu einem einzelnen Eingabefeld.
struct SettingsCaption: View {
    let title: String
    var icon: String? = nil
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.appFont(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            if let subtitle {
                Text(subtitle)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

/// NEU: Einheitliche Zeile für alles, was ein Label LINKS und ein Bedien-
/// element RECHTS hat (Auswahlfelder, Textfelder, Zahlenfelder, Knöpfe).
///
/// WARUM EIN FESTE BREITE LABEL (190pt): In einem Formular mit über
/// sechzig Einstellungen entsteht ohne gemeinsame Label-Spalte eine
/// „treppige" Optik, bei der die Bedienelemente je nach Länge der
/// Beschriftung an unterschiedlichen Stellen beginnen. Die feste Breite
/// rückt alle Bedienelemente auf eine gemeinsame senkrechte Linie – das
/// ist die ruhigste und am schnellsten erfassbare Anordnung.
struct SettingsRow<Content: View>: View {
    let title: String
    var help: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.appFont(size: 13))
                .frame(width: 190, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                content()
                if let help {
                    Text(help)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// NEU: Eine Zeile mit mehreren Knöpfen (Aktionen wie „Exportieren…",
/// „Im Finder zeigen").
struct SettingsButtonRow<Content: View>: View {
    let title: String
    var help: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        SettingsRow(title: title, help: help, content: content)
    }
}

/// NEU: Auswahlzeile in der Optik eines Menüs (PopUpButton).
struct SettingsPickerRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    var help: String? = nil
    var width: CGFloat = 200

    var body: some View {
        SettingsRow(title: title, help: help) {
            Picker("", selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: width)
        }
    }
}

/// NEU: Auswahlzeile als Segment-Schalter – für Einstellungen mit wenigen,
/// kurzen Werten (Thema, Schriftgröße, Zeilendichte). Ein Menü wäre dort
/// unnötig versteckt: Man will die Alternativen sehen und direkt
/// vergleichen können.
struct SettingsSegmentedRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    var help: String? = nil

    var body: some View {
        SettingsRow(title: title, help: help) {
            Picker("", selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
        }
    }
}

/// NEU: Schalter mit Beschriftung und Erklärung darunter – exakt der
/// Aufbau, den auch die macOS-Systemeinstellungen verwenden. Bewusst NICHT
/// die Label-links-Anordnung der übrigen Zeilen: Ein Schalter ist links
/// bündig, und eine 190pt breite Beschriftungsspalte würde hier nur eine
/// unnötig große Lücke zwischen Schalter und Text erzeugen.
struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var help: String? = nil
    /// Schalter, die nur unter einer Bedingung etwas bewirken, werden
    /// damit sichtbar inaktiv statt stillschweigend wirkungslos zu sein.
    var isEnabled = true

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.appFont(size: 13))
                if let help {
                    Text(help)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(.switch)
        .disabled(!isEnabled)
    }
}

/// NEU: Textfeld-Zeile, optional mehrzeilig (für Hinweistexte wie den
/// Umsatzsteuer-Hinweis).
struct SettingsTextFieldRow: View {
    let title: String
    @Binding var text: String
    var placeholder: String = ""
    var help: String? = nil
    var width: CGFloat = 260
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int> = 1...1

    var body: some View {
        SettingsRow(title: title, help: help) {
            if axis == .vertical {
                TextField(placeholder, text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(lineLimit)
                    .frame(width: width)
            } else {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: width)
            }
        }
    }
}

/// NEU: Zahlenfeld-Zeile. Bewusst mit einem eigenen `Formatter`, der nur
/// Ziffern zulässt: Sonst könnte man „1a" eingeben, und der Wert würde beim
/// Verlassen des Feldes stillschweigend auf den alten Stand zurückfallen –
/// ohne dass klar wäre, warum.
struct SettingsNumberFieldRow: View {
    let title: String
    @Binding var value: Int
    var help: String? = nil
    var width: CGFloat = 90
    var range: ClosedRange<Int> = 0...1_000_000
    var suffix: String? = nil

    var body: some View {
        SettingsRow(title: title, help: help) {
            HStack(spacing: 6) {
                TextField("", value: $value, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: width)
                    .multilineTextAlignment(.trailing)
                    // Der Bereich wird bei jeder Änderung erzwungen, nicht
                    // erst beim Verlassen des Feldes – sonst könnte ein
                    // Zwischenstand (z.B. 0 Tage Zahlungsziel) kurzzeitig
                    // in die Daten gelangen.
                    .onChange(of: value) { _, newValue in
                        if newValue < range.lowerBound { value = range.lowerBound }
                        if newValue > range.upperBound { value = range.upperBound }
                    }
                if let suffix {
                    Text(suffix)
                        .font(.appFont(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// NEU: Hinweiszeile ohne Bedienelement – für Erklärungen, die zu keinem
/// einzelnen Feld gehören (z.B. „Die Bibliothek ist unabhängig von den
/// Kunden").
struct SettingsInfoRow: View {
    let text: String
    var icon: String = "info.circle"

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(text)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// NEU: Zeile für einen gespeicherten Eintrag mit Bearbeiten/Löschen
/// (Zahlungsmethoden, Adressen, beobachtete Apps).
struct SettingsListRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var onEdit: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    /// Optionaler Schalter in der Zeile (z.B. „beobachten: an/aus").
    var isOn: Binding<Bool>? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.appFont(size: 13))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            if let isOn {
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            if let onEdit {
                Button("Bearbeiten…", action: onEdit)
                    .buttonStyle(.borderless)
                    .font(.appFont(size: 12))
            }
            if let onDelete {
                Button("Löschen", role: .destructive, action: onDelete)
                    .buttonStyle(.borderless)
                    .font(.appFont(size: 12))
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.gray.opacity(0.18))
        )
    }
}

/// NEU: Kleine Vorschau-Zeile für Pfade (Ordner, Dateien) mit Knopf –
/// ersetzt das frühere Paar aus deaktiviertem Textfeld und „Auswählen…"-
/// Knopf. Ein deaktiviertes Textfeld sieht aus wie ein Eingabefeld, in das
/// man nur gerade nicht klicken kann; eine reine Textanzeige mit Knopf
/// daneben sagt eindeutig: Hier wird nichts getippt, hier wird gewählt.
struct SettingsPathRow: View {
    let title: String
    let path: String?
    let placeholder: String
    var help: String? = nil
    var buttonTitle: String = "Auswählen…"
    var onSelect: () -> Void
    var onReveal: (() -> Void)? = nil

    var body: some View {
        SettingsRow(title: title, help: help) {
            HStack(spacing: 8) {
                Group {
                    if let path {
                        Text(path)
                            .font(.appFont(size: 12))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    } else {
                        Text(placeholder)
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 240, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.5))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.gray.opacity(0.2))
                )

                Button(buttonTitle, action: onSelect)
                if let onReveal, path != nil {
                    Button {
                        onReveal()
                    } label: {
                        Image(systemName: "arrow.right.circle")
                    }
                    .help("Im Finder zeigen")
                }
            }
        }
    }
}
