import SwiftUI

/// NEU (Geld-eintragen-Feature): Detail-Spalte für einen erfassten Betrag
/// ohne Rechnung.
///
/// Der Eintrag taucht in der Kundenliste in derselben Zeitleiste auf wie
/// Projekte und Rechnungen (siehe `ProjectListItem.moneyEntry`) – damit die
/// Buchhaltung an EINER Stelle vollständig ist. Klickt man darauf, landet
/// man hier: die Werte sind direkt korrigierbar (z.B. ein vertipptes
/// Datum), und der Eintrag kann gelöscht werden.
struct MoneyEntryDetailView: View {

    @Environment(ProjectManager.self) private var projectManager

    let client: Client
    let entry: MoneyEntry

    @State private var date: Date = Date()
    @State private var amountText: String = ""
    @State private var source: MoneySource = .fiverr
    // NEU: Die Währung ist – wie im Erfassungsformular – frei umstellbar.
    @State private var currency: MoneyCurrency = MoneySource.fiverr.defaultCurrency
    @State private var note: String = ""

    @State private var showingDeleteAlert = false
    @State private var didSave = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .long
        return formatter
    }()

    private var parsedAmount: Double? {
        guard let value = MoneyFormatting.parse(amountText), value > 0, value.isFinite else { return nil }
        return value
    }

    /// Der Eintrag, wie er GERADE in den Daten steht – nicht der beim
    /// Öffnen übergebene Snapshot.
    ///
    /// Nötig, weil `entry` ein Wert-Typ ist: Nach einem Speichern (oder
    /// einem Löschen von anderer Stelle aus) zeigt dieser Snapshot noch
    /// die alten Werte. Der Zugriff auf `projectManager.clients` im `body`
    /// stellt zugleich die Abhängigkeit her, die die Ansicht nach jeder
    /// Änderung neu auswertet.
    ///
    /// `nil` = der Eintrag existiert nicht mehr.
    private var liveEntry: MoneyEntry? {
        projectManager.clients
            .first { $0.id == client.id }?
            .moneyEntries
            .first { $0.id == entry.id }
    }

    /// Der Stand, mit dem die nicht-editierbaren Teile (Kopfkarte)
    /// angezeigt werden – fällt auf den übergebenen Wert zurück, damit
    /// direkt nach dem Löschen nichts kaputt geht (siehe Aufrufer).
    private var displayEntry: MoneyEntry { liveEntry ?? entry }

    private var hasChanges: Bool {
        guard let amount = parsedAmount else { return false }
        let current = displayEntry
        return abs(amount - current.amount) > 0.0001
            || source != current.source
            || currency != current.currency
            || !Calendar.current.isDate(date, inSameDayAs: current.date)
            || (note.trimmingCharacters(in: .whitespacesAndNewlines) != (current.note ?? ""))
    }

    var body: some View {
        Group {
            if liveEntry == nil {
                // Der Eintrag wurde gelöscht (z.B. hier oder über das
                // Kontextmenü in der Liste). Statt einen veralteten Wert
                // weiter anzuzeigen, sagt die Spalte das klar.
                VStack(spacing: 8) {
                    Image(systemName: "tray") 
                        .font(.system(size: 26))
                        .foregroundStyle(.secondary)
                    Text("Dieser Eintrag wurde gelöscht.")
                        .font(.appFont(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                entryContent
            }
        }
        .navigationTitle("Einnahme ohne Rechnung")
        .task(id: entry.id) { loadFromEntry() }
        // Quelle gewechselt? Währung mitziehen – aber nur, wenn sie noch dem
        // Standard der alten Quelle entspricht (gleiches Verhalten wie im
        // Erfassungsformular).
        .onChange(of: source) { oldSource, newSource in
            if currency == oldSource.defaultCurrency {
                currency = newSource.defaultCurrency
            }
        }
        .alert("Eintrag löschen?", isPresented: $showingDeleteAlert) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                projectManager.deleteMoneyEntry(displayEntry, in: client)
            }
        } message: {
            Text("Der Betrag verschwindet damit aus allen Summen. Der Vorgang kann nicht rückgängig gemacht werden.")
        }
    }

    private var entryContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                amountCard
                editCard

                HStack(spacing: 10) {
                    Button("Speichern") { save() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!hasChanges)

                    if didSave {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            Text("Gespeichert").font(.appFont(size: 12)).foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 0)

                    Button(role: .destructive) { showingDeleteAlert = true } label: {
                        Label("Löschen", systemImage: "trash")
                    }
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(28)
        }
    }

    private func loadFromEntry() {
        let current = displayEntry
        date = current.date
        amountText = Self.editableAmountText(for: current.amount, currency: current.currency)
        source = current.source
        currency = current.currency
        note = current.note ?? ""
        didSave = false
    }

    /// Macht aus dem formatierten Betrag wieder eine reine Zahl zum
    /// Bearbeiten („1.250,00 €“ → „1250,00“). Das Währungszeichen und die
    /// Tausenderpunkte würden die Eingabe sonst unbrauchbar machen.
    private static func editableAmountText(for amount: Double, currency: MoneyCurrency) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: currency.localeIdentifier)
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: amount)) ?? "\(amount)"
    }

    // MARK: - Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                MoneySourceIcon(source: displayEntry.source, size: 14)
                Text(displayEntry.source.displayName)
                    .font(.appFont(size: 13, weight: .semibold))
                    .foregroundStyle(displayEntry.currency.accentColor)
                Text("ohne Rechnung")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.gray.opacity(0.15)))
            }

            Text("Für diesen Betrag wurde keine Rechnung gestellt. Er fließt deshalb nicht in die Rechnungssummen ein, sondern nur in die Summe seiner Währung.")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Betrag

    private var amountCard: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(displayEntry.currency.formatted(displayEntry.amount))
                .font(.appFont(size: 30, weight: .bold))
                .monospacedDigit()
            CurrencyBadge(currency: displayEntry.currency)
            Spacer(minLength: 0)
            Text(Self.dateFormatter.string(from: displayEntry.date))
                .font(.appFont(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(displayEntry.currency.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(displayEntry.currency.accentColor.opacity(0.28), lineWidth: 1)
        )
    }

    // MARK: - Bearbeiten

    private var editCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Eintrag bearbeiten")
                .font(.appFont(size: 13, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Datum").fieldLabelStyle()
                // NEU (globales Datums-Menü): eigenes scrollbares Rad statt
                // des System-`DatePicker` – siehe Design/WheelDatePicker.swift.
                DateField(date: $date)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Quelle").fieldLabelStyle()
                Picker("", selection: $source) {
                    ForEach(MoneySource.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(source.explanation)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Betrag und Währung").fieldLabelStyle()
                HStack(spacing: 8) {
                    TextField("0,00", text: $amountText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)

                    // NEU: Ein Klick dreht die Währung um.
                    CurrencyToggleBadge(currency: currency) {
                        currency = currency.flipped
                    }

                    if parsedAmount == nil {
                        Text("Kein gültiger Betrag")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.red)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Notiz").fieldLabelStyle()
                TextField("z.B. Auftragsnummer", text: $note)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.gray.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Speichern

    private func save() {
        guard let amount = parsedAmount else { return }
        projectManager.updateMoneyEntry(
            displayEntry,
            in: client,
            date: date,
            amount: amount,
            source: source,
            currency: currency,
            note: note
        )
        withAnimation(.easeOut(duration: 0.18)) { didSave = true }
    }
}

// MARK: - Kleiner Stil-Helfer

extension View {
    /// NEU: Stil für die kleinen Versalien-Beschriftungen über Feldern –
    /// hier zentral, damit `MoneyEntryFormView` und `MoneyEntryDetailView`
    /// exakt gleich aussehen.
    func fieldLabelStyle() -> some View {
        self
            .font(.appFont(size: 10, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}
