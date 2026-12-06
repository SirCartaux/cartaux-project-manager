import SwiftUI

/// NEU (Geld-eintragen-Feature): Das Formular für Beträge, die OHNE
/// Rechnung eingenommen wurden – Fiverr oder Bargeld.
///
/// Wird aus `InvoiceEditorView` heraus angezeigt: Das Rechnungs-Fenster hat
/// ganz oben ein Auswahlmenü ("Rechnung erstellen..."/"Geld eintragen..."),
/// und dieser Typ ist der Inhalt des zweiten Eintrags.
///
/// Die View ist bewusst SELBSTSTÄNDIG (eigener Zustand, eigener
/// "Eintragen"-Knopf): Das Formular hat mit einer Rechnung nichts zu tun,
/// und der Nutzer soll beim Ausfüllen nicht zwischen zwei Fensterleisten
/// hin- und herschauen müssen. Der umgebende Editor zeigt in diesem Modus
/// nur noch "Schließen".
///
/// QUELLE UND WÄHRUNG (zwei getrennte Angaben):
/// Die Quelle (Fiverr/Bar) sagt, WOHER das Geld kam, und belegt die Währung
/// nur VOR (`MoneySource.defaultCurrency`). Die Währung selbst ist über das
/// Symbol rechts neben dem Betragsfeld frei umstellbar – ein Klick dreht
/// sie um. Damit lässt sich z.B. eine Fiverr-Auszahlung auch in Euro
/// erfassen, wenn der Euro-Betrag bereits umgerechnet vorliegt.
///
/// Was dabei NICHT passiert: eine Umrechnung. Es wird nur festgehalten, in
/// welcher Währung der Betrag tatsächlich vorliegt; gerechnet wird danach
/// getrennt pro Währung (siehe `EarningsSummary`).
struct MoneyEntryFormView: View {

    @Environment(ProjectManager.self) private var projectManager

    let client: Client
    /// Wird nach dem Speichern aufgerufen (siehe `InvoiceEditorView`,
    /// das den Eintrag dort direkt in der Liste auswählt).
    var onCreated: ((MoneyEntry) -> Void)?

    @State private var date: Date = Date()
    @State private var amountText: String = ""
    @State private var source: MoneySource = AppSettingsStore.shared.data.money.defaultSource
    // NEU: Eigene Währung – vorbelegt mit dem Standard der Quelle, aber
    // jederzeit umstellbar (Klick auf das Währungssymbol neben dem Betrag).
    @State private var currency: MoneyCurrency = MoneySettings.initialCurrency(for: AppSettingsStore.shared.data.money.defaultSource)
    @State private var note: String = ""

    /// Eintrag, dessen Löschung gerade bestätigt werden soll.
    @State private var entryToDelete: MoneyEntry?
    /// Kurze Bestätigung nach dem Speichern (die View bleibt offen, damit
    /// man mehrere Beträge hintereinander erfassen kann).
    @State private var justSavedAmount: String?

    private var parsedAmount: Double? {
        guard let value = MoneyFormatting.parse(amountText), value > 0, value.isFinite else { return nil }
        return value
    }

    private var isValid: Bool { parsedAmount != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                intro

                formCard

                existingEntriesSection
            }
            .frame(maxWidth: InvoicePaperView.InvoiceLayout.contentWidth + 80)
            .frame(maxWidth: .infinity)
            .padding(32)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        // NEU: Quelle gewechselt? Dann die Währung mitziehen – aber NUR,
        // wenn sie noch dem Standard der alten Quelle entspricht. Hat der
        // Nutzer die Währung bewusst umgestellt, bleibt seine Wahl stehen.
        .onChange(of: source) { oldSource, newSource in
            // NEU (Einstellungen-Ausbau): Die Währungen sind jetzt einstellbar
            // (siehe `MoneySettings`), statt fest an die Quelle gekoppelt zu
            // sein. Die Umschalt-Regel bleibt aber dieselbe: Nur wenn die
            // Währung noch der Vorgabe der ALTEN Quelle entsprach, wird sie
            // mitgezogen. Hat der Nutzer sie bewusst umgestellt, bleibt seine
            // Wahl erhalten.
            if currency == MoneySettings.initialCurrency(for: oldSource) {
                currency = MoneySettings.initialCurrency(for: newSource)
            }
        }
        .alert("Eintrag löschen?", isPresented: deleteAlertBinding) {
            Button("Abbrechen", role: .cancel) { entryToDelete = nil }
            Button("Löschen", role: .destructive) {
                if let entryToDelete {
                    projectManager.deleteMoneyEntry(entryToDelete, in: client)
                }
                entryToDelete = nil
            }
        } message: {
            Text("Der Betrag verschwindet damit aus allen Summen. Der Vorgang kann nicht rückgängig gemacht werden.")
        }
    }

    private var deleteAlertBinding: Binding<Bool> {
        Binding(
            get: { entryToDelete != nil },
            set: { if !$0 { entryToDelete = nil } }
        )
    }

    // MARK: - Kopf

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Geld eintragen")
                .font(.appFont(size: 22, weight: .bold))
            Text("Beträge, für die es keine Rechnung gibt. Euro und US-Dollar werden dabei strikt getrennt geführt – und niemals zusammengerechnet oder umgerechnet. Die Währung stellst du mit einem Klick auf das Symbol neben dem Betrag um.")
                .font(.appFont(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Formular

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            field("Datum") {
                // NEU (globales Datums-Menü): eigenes scrollbares Rad statt
                // des System-`DatePicker` – siehe Design/WheelDatePicker.swift.
                DateField(date: $date)
            }

            field("Quelle") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("", selection: $source) {
                        ForEach(MoneySource.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    HStack(spacing: 6) {
                        MoneySourceIcon(source: source, size: 12)
                            .foregroundStyle(source.tintColor)
                        Text(source.explanation)
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            field("Betrag") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("z.B. 1250,50", text: $amountText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onSubmit { save() }

                        // NEU: Ein Klick dreht die Währung um – die Kachel
                        // klappt dabei einmal sichtbar um ihre Hochachse.
                        CurrencyToggleBadge(currency: currency) {
                            currency = currency.flipped
                        }
                    }

                    // NEU (Einstellungen-Ausbau): Die Vorschauzeile lässt
                    // sich abschalten (siehe `MoneySettings.showAmountPreview`).
                    // Sie ist die Kontrolle darüber, in welcher Währung und
                    // mit welchem Wert der Betrag landet – wer sich sicher
                    // ist, kann hier Platz sparen.
                    if AppSettingsStore.shared.data.money.showAmountPreview {
                        Text(previewText)
                            .font(.appFont(size: 11))
                            .foregroundStyle(parsedAmount == nil ? .secondary : currency.accentColor)
                    }
                }
            }

            field("Notiz (optional)") {
                TextField("z.B. Auftragsnummer oder Projektname", text: $note)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 12) {
                Button(action: save) {
                    Text("Eintragen")
                        .font(.appFont(size: 13, weight: .medium))
                        .frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
                .keyboardShortcut(.defaultAction)

                if let justSavedAmount {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("\(justSavedAmount) gespeichert")
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .transition(.opacity)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.gray.opacity(0.22), lineWidth: 1)
        )
    }

    /// Live-Vorschau der Buchung – macht sofort sichtbar, in welcher
    /// Währung und mit welchem Wert der Betrag landen wird. Genau das ist
    /// bei zwei getrennten Währungen die entscheidende Kontrolle.
    private var previewText: String {
        guard let amount = parsedAmount else {
            return "Betrag eingeben – die Währung lässt sich über das Symbol rechts umstellen."
        }
        return "Wird als \(currency.formatted(amount)) (\(currency.code)) verbucht."
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.appFont(size: 10, weight: .semibold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(.secondary)
            content()
        }
    }

    // MARK: - Bereits erfasste Einträge

    /// WICHTIG: Die Einträge werden LIVE aus dem `ProjectManager` gelesen,
    /// nicht aus dem `client`-Parameter.
    ///
    /// `client` ist ein Wert-Snapshot vom Zeitpunkt des Öffnens des
    /// Fensters. Ein gerade gespeicherter Eintrag würde darin nicht
    /// auftauchen – die Liste bliebe leer, obwohl gespeichert wurde. Ein
    /// Zugriff auf `projectManager.clients` im `body` meldet dagegen eine
    /// Abhängigkeit an, sodass die Ansicht nach jeder Änderung neu
    /// ausgewertet wird.
    private var liveEntries: [MoneyEntry] {
        projectManager.clients.first { $0.id == client.id }?.moneyEntries ?? client.moneyEntries
    }

    private var entries: [MoneyEntry] {
        liveEntries.sorted { $0.date > $1.date }
    }

    /// Summen dieses Kunden – nach Währung getrennt (siehe EarningsSummary).
    /// Dieselbe Rechnung wie im Dashboard, damit beide Stellen nie
    /// unterschiedliche Zahlen zeigen.
    private var summary: EarningsSummary {
        var result = EarningsSummary()
        for entry in liveEntries { result.add(entry) }
        return result
    }

    @ViewBuilder
    private var existingEntriesSection: some View {
        if entries.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Bereits erfasst")
                        .font(.appFont(size: 13, weight: .semibold))
                    Spacer()
                    Text("Bar \(MoneyFormatting.string(summary.cashEuro, currency: .euro))  ·  Fiverr \(MoneyFormatting.string(summary.fiverrUSD, currency: .usDollar))")
                        .font(.appFont(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 6) {
                    ForEach(entries) { entry in
                        MoneyEntryRow(entry: entry) {
                            entryToDelete = entry
                        }
                    }
                }
            }
        }
    }

    // MARK: - Speichern

    private func save() {
        guard let amount = parsedAmount else { return }

        if let entry = projectManager.addMoneyEntry(
            to: client,
            date: date,
            amount: amount,
            source: source,
            currency: currency,
            note: note
        ) {
            onCreated?(entry)
            withAnimation(.easeOut(duration: 0.18)) {
                justSavedAmount = currency.formatted(amount)
            }
            amountText = ""
            note = ""
        }
    }
}

// MARK: - Bausteine

/// NEU: Eine Zeile der Liste "Bereits erfasst".
///
/// Die FARBE folgt der Währung des Eintrags (nicht der Quelle): Blau = Euro,
/// Grün = US-Dollar. In dieser Liste stehen beide Währungen direkt
/// untereinander – die Farbe ist das, was sie auseinanderhält. Die Quelle
/// wird durch ihr eigenes Symbol gekennzeichnet (Fiverr-Logo bzw.
/// Bargeld-Symbol).
struct MoneyEntryRow: View {
    let entry: MoneyEntry
    let onDelete: () -> Void

    @State private var isHovering = false

    private var currencyColor: Color { entry.currency.accentColor }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        return formatter
    }()

    var body: some View {
        HStack(spacing: 10) {
            MoneySourceIcon(source: entry.source, size: 13)
                .foregroundStyle(currencyColor)
                .frame(width: 18)

            Text(Self.dateFormatter.string(from: entry.date))
                .font(.appFont(size: 12))
                .frame(width: 110, alignment: .leading)

            HStack(spacing: 4) {
                MoneySourceIcon(source: entry.source, size: 9)
                    .foregroundStyle(currencyColor)
                Text(entry.source.displayName)
                    .font(.appFont(size: 11, weight: .medium))
            }
            .foregroundStyle(currencyColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(currencyColor.opacity(0.12)))

            if let note = entry.note, !note.isEmpty {
                Text(note)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(entry.currency.formatted(entry.amount))
                .font(.appFont(size: 13, weight: .medium))
                .monospacedDigit()

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 11))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(isHovering ? Color.red : Color.secondary.opacity(0.6))
            .help("Eintrag löschen")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.gray.opacity(0.18), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
