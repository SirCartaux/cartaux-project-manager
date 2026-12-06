import SwiftUI
import AppKit

// MARK: - Rechnungs-Vorgaben

/// NEU: Bereich „Rechnungs-Vorgaben" – alles, was im Rechnungs-Editor
/// vorbelegt ist, bevor man die erste Zeile tippt.
struct InvoiceDefaultSettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    @Environment(ProjectManager.self) private var projectManager

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsNumberFieldRow(
                    title: "Zahlungsziel",
                    value: $settings.data.invoices.dueInDays,
                    help: "Anzahl der Tage, die im Zahlungshinweis der Rechnung genannt werden.",
                    range: 1...365,
                    suffix: "Tage"
                )
                SettingsPickerRow(
                    title: "Zahlungsmethode",
                    selection: Binding(
                        get: { settings.data.invoices.defaultPaymentMethodID ?? noPaymentMethodID },
                        set: { settings.data.invoices.defaultPaymentMethodID = ($0 == noPaymentMethodID) ? nil : $0 }
                    ),
                    options: [noPaymentMethodID] + projectManager.savedPaymentMethods.map(\.id),
                    label: { id in
                        if id == noPaymentMethodID { return "Keine Vorauswahl" }
                        return projectManager.savedPaymentMethods.first { $0.id == id }?.label ?? "Unbekannt"
                    },
                    help: "Wird bei neuen Rechnungen vorausgewählt. Die Liste pflegen Sie im Bereich „Meine Daten & Adressbuch“."
                )
                SettingsToggleRow(
                    title: "Feld „Leistungsdatum“ anzeigen",
                    isOn: $settings.data.invoices.showServiceDateField,
                    help: "Das optionale Datum, an dem die Leistung erbracht wurde – üblich bei Rechnungen, die später gestellt werden. Abschaltbar, wenn es nie gebraucht wird."
                )
                SettingsToggleRow(
                    title: "Empfängeradresse vom Kunden übernehmen",
                    isOn: $settings.data.invoices.prefillRecipientFromLastInvoice,
                    help: "Ein neues Rechnungsformular ist dann bereits mit Name, Straße, PLZ und Ort gefüllt – aus der zuletzt für diesen Kunden geschriebenen Rechnung. Ausschalten, wenn Sie für denselben Kunden regelmäßig an wechselnde Empfänger schreiben."
                )
            } header: {
                Label("Vorgaben", systemImage: "doc.text")
            }

            Section {
                SettingsToggleRow(
                    title: "Hinweis zur Umsatzsteuer",
                    isOn: $settings.data.invoices.useVatNote,
                    help: "Der Hinweistext unter der Positionstabelle. Ausschalten, wenn Sie umsatzsteuerpflichtig sind – dann bleibt die Zeile einfach leer."
                )
                SettingsTextFieldRow(
                    title: "Hinweistext",
                    text: $settings.data.invoices.vatNote,
                    placeholder: "Hinweis unter der Tabelle",
                    help: "Erscheint wortgleich unter jeder neuen Rechnung.",
                    width: 300,
                    axis: .vertical,
                    lineLimit: 2...4
                )
                .disabled(!settings.data.invoices.useVatNote)
                .opacity(settings.data.invoices.useVatNote ? 1 : 0.5)
            } header: {
                Label("Umsatzsteuer", systemImage: "percent")
            }

            Section {
                SettingsTextFieldRow(
                    title: "Hinweise",
                    text: $settings.data.invoices.notes,
                    placeholder: "Optionaler Text auf jeder neuen Rechnung",
                    help: "Ein frei formulierbarer Text, der bei neuen Rechnungen bereits im Feld „Hinweise“ steht – zum Beispiel eine Bankverbindung oder ein Dank für den Auftrag.",
                    width: 300,
                    axis: .vertical,
                    lineLimit: 2...5
                )
            } header: {
                Label("Wiederkehrender Text", systemImage: "text.alignleft")
            } footer: {
                Text("Diese Vorgaben gelten nur für NEUE Rechnungen. Bereits geschriebene Rechnungen bleiben unverändert – ihre Angaben sind als Momentaufnahme in der Rechnung selbst gespeichert.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// NEU: Ein Menü braucht einen echten Wert zum Markieren. „Keine
    /// Vorauswahl" bekommt dafür eine feste Ersatz-UUID, die in der Liste
    /// garantiert nicht als echte Zahlungsmethode vorkommen kann.
    private var noPaymentMethodID: UUID {
        UUID(uuidString: "00000000-0000-0000-0000-0000000000FF")!
    }
}

// MARK: - Rechnungsnummern

/// NEU: Bereich „Rechnungsnummern" – Format, Zählerstand und Jahr.
struct InvoiceNumberingSettingsSection: View {
    @State private var settings = AppSettingsStore.shared
    @Environment(ProjectManager.self) private var projectManager

    @State private var invoiceYearInput = ""
    @State private var invoiceCounterInput = ""
    @State private var showingResetAlert = false
    @FocusState private var isCounterFieldFocused: Bool

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsTextFieldRow(
                    title: "Präfix",
                    text: $settings.data.invoices.numberPrefix,
                    placeholder: "z. B. RE-",
                    help: "Steht vor dem Jahr. Leer lassen für die bisherige Form „2026-003“.",
                    width: 120
                )
                SettingsNumberFieldRow(
                    title: "Ziffern der Nummer",
                    value: $settings.data.invoices.numberDigits,
                    help: "Wie viele Stellen die laufende Nummer hat: 3 ergibt 003, 4 ergibt 0003.",
                    range: 1...8,
                    suffix: "Stellen"
                )
                SettingsTextFieldRow(
                    title: "Trennzeichen",
                    text: $settings.data.invoices.numberSeparator,
                    placeholder: "-",
                    help: "Zwischen Jahr und laufender Nummer. Auch „/“ oder „_“ sind möglich.",
                    width: 60
                )
                SettingsRow(title: "Vorschau", help: "So sieht die nächste Rechnungsnummer mit den aktuellen Angaben aus.") {
                    Text(projectManager.previewNextInvoiceNumber())
                        .font(.appFont(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.accentColor.opacity(0.12))
                        )
                }
            } header: {
                Label("Format", systemImage: "textformat.123")
            } footer: {
                Text("Das Format gilt nur für NEUE Rechnungen. Bereits vergebene Nummern bleiben unverändert – sonst würden sich nachträglich zwei Rechnungen dieselbe Nummer teilen.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                SettingsRow(title: "Jahr", help: "Leer lassen heißt: das Jahr des Rechnungsdatums verwenden. Ein festes Jahr ist nützlich, wenn Sie schon Rechnungen für das kommende Jahr schreiben oder die Nummerierung eines bestimmten Jahres fortsetzen wollen.") {
                    HStack(spacing: 8) {
                        TextField("automatisch", text: $invoiceYearInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                        if isYearInputValid {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Bitte vier Ziffern oder leer.")
                                .font(.appFont(size: 11))
                                .foregroundStyle(.orange)
                        }
                    }
                }

                SettingsRow(title: "Zähler", help: "Die zuletzt vergebene laufende Nummer. Die nächste Rechnung bekommt diesen Wert plus eins.") {
                    HStack(spacing: 8) {
                        TextField("0", text: $invoiceCounterInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                            .focused($isCounterFieldFocused)
                            .onSubmit { applyCounter() }
                        Text("Nächste Rechnung: \(projectManager.previewNextInvoiceNumber())")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsButtonRow(title: "Neu beginnen") {
                    Button("Nummerierung ab 1 neu beginnen") {
                        showingResetAlert = true
                    }
                }
            } header: {
                Label("Aktueller Stand", systemImage: "number")
            } footer: {
                Text("Der Zähler wird pro Jahr geführt und gilt über alle Kunden hinweg – so sind die Nummern innerhalb eines Jahres lückenlos und eindeutig.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { loadInputs() }
        // NEU: Das Jahr wird sofort übernommen, sobald es gültig ist – ein
        // zusätzlicher „Speichern"-Knopf wäre eine unnötige Hürde, und der
        // Zähler hängt ja am Jahr, muss also mit aktualisiert werden.
        .onChange(of: invoiceYearInput) { _, _ in applyYear() }
        .onChange(of: isCounterFieldFocused) { _, focused in
            // Wert auch dann übernehmen, wenn das Feld einfach verlassen
            // wird – sonst ginge ein getippter Wert ohne Enter verloren.
            if !focused { applyCounter() }
        }
        .alert("Nummerierung neu beginnen?", isPresented: $showingResetAlert) {
            Button("Abbrechen", role: .cancel) {}
            Button("Neu beginnen", role: .destructive) { resetNumbering() }
        } message: {
            Text(resetMessage)
        }
    }

    // MARK: - Logik

    private func loadInputs() {
        invoiceYearInput = projectManager.manualInvoiceNumberYear
        invoiceCounterInput = String(projectManager.invoiceCounter(forYear: projectManager.invoiceNumberYear))
    }

    private var isYearInputValid: Bool {
        let trimmed = invoiceYearInput.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || (trimmed.count == 4 && trimmed.allSatisfy(\.isNumber))
    }

    private func applyYear() {
        guard isYearInputValid else { return }
        projectManager.setManualInvoiceNumberYear(invoiceYearInput)
        // Der Zähler hängt am Jahr – für 2027 kann ein ganz anderer Stand
        // gelten als für 2026.
        invoiceCounterInput = String(projectManager.invoiceCounter(forYear: projectManager.invoiceNumberYear))
    }

    private func applyCounter() {
        let value = Int(invoiceCounterInput.trimmingCharacters(in: .whitespaces)) ?? 0
        projectManager.setInvoiceCounter(value, forYear: projectManager.invoiceNumberYear)
        invoiceCounterInput = String(projectManager.invoiceCounter(forYear: projectManager.invoiceNumberYear))
    }

    private func resetNumbering() {
        projectManager.setInvoiceCounter(0, forYear: projectManager.invoiceNumberYear)
        invoiceCounterInput = "0"
    }

    /// Anzahl der Rechnungen, die laut ihrer NUMMER zu diesem Jahr gehören.
    ///
    /// Bewusst über das Nummern-Präfix und nicht über das Rechnungsdatum:
    /// Beim Zurücksetzen kollidieren die NUMMERN, nicht die Daten – und
    /// durch das frei wählbare Jahr können beide sogar bewusst
    /// auseinanderfallen.
    private func invoiceCount(forYear year: String) -> Int {
        projectManager.clients.reduce(0) { total, client in
            total + client.invoices.filter { $0.number.contains("\(year)\(settings.data.invoices.numberSeparator)") }.count
        }
    }

    private var resetMessage: String {
        let year = projectManager.invoiceNumberYear
        let existing = invoiceCount(forYear: year)
        if existing == 0 {
            return "Die nächste Rechnung bekommt wieder die Nummer für \(year) mit laufender Nummer 1."
        }
        let label = existing == 1 ? "1 Rechnung" : "\(existing) Rechnungen"
        return "Für \(year) gibt es bereits \(label). Nach dem Zurücksetzen beginnt die Nummerierung wieder bei 1 – dadurch können Nummern entstehen, die es schon gibt."
    }
}

// MARK: - Meine Daten & Adressbuch

/// NEU: Bereich „Meine Daten & Adressbuch" – Rechnungssteller, gespeicherte
/// Zahlungsmethoden und das globale Adressbuch. Das ersetzt die früheren
/// `Section`s „Rechnungen" und „Pinnwand“ aus der alten Sammelliste.
struct InvoiceIdentitySettingsSection: View {
    @Environment(ProjectManager.self) private var projectManager

    @State private var showingNewPaymentMethodSheet = false
    @State private var paymentMethodToEdit: SavedPaymentMethod?
    @State private var paymentMethodToDelete: SavedPaymentMethod?

    @State private var showingNewAddressSheet = false
    @State private var addressToEdit: SavedAddress?
    @State private var addressToDelete: SavedAddress?

    var body: some View {
        Group {
            Section {
                SettingsRow(title: "Name") {
                    TextField("Vor- und Nachname bzw. Firma", text: Binding(
                        get: { projectManager.invoiceIssuerProfile.name },
                        set: { projectManager.invoiceIssuerProfile.name = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
                }
                SettingsRow(title: "Straße und Nr.") {
                    TextField("Straße und Hausnummer", text: Binding(
                        get: { projectManager.invoiceIssuerProfile.street },
                        set: { projectManager.invoiceIssuerProfile.street = $0 }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 300)
                }
                SettingsRow(title: "PLZ und Ort") {
                    HStack(spacing: 8) {
                        TextField("PLZ", text: Binding(
                            get: { projectManager.invoiceIssuerProfile.postalCode },
                            set: { projectManager.invoiceIssuerProfile.postalCode = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                        TextField("Ort", text: Binding(
                            get: { projectManager.invoiceIssuerProfile.city },
                            set: { projectManager.invoiceIssuerProfile.city = $0 }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 212)
                    }
                }
            } header: {
                Label("Rechnungssteller", systemImage: "person.text.rectangle")
            } footer: {
                Text("Diese Angaben werden beim Erstellen einer Rechnung als Momentaufnahme in die Rechnung übernommen. Spätere Änderungen hier verändern also keine bereits geschriebene Rechnung.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(projectManager.savedPaymentMethods) { method in
                    SettingsListRow(
                        icon: "creditcard",
                        title: method.label,
                        subtitle: paymentSubtitle(method),
                        onEdit: {
                            paymentMethodToEdit = method
                            showingNewPaymentMethodSheet = true
                        },
                        onDelete: { paymentMethodToDelete = method }
                    )
                }

                if projectManager.savedPaymentMethods.isEmpty {
                    Text("Noch keine Zahlungsmethode gespeichert.")
                        .font(.appFont(size: 12))
                        .foregroundStyle(.secondary)
                }

                Button("Zahlungsmethode hinzufügen…") {
                    paymentMethodToEdit = nil
                    showingNewPaymentMethodSheet = true
                }
                .frame(width: 240, alignment: .leading)
            } header: {
                Label("Zahlungsmethoden", systemImage: "creditcard")
            } footer: {
                Text("Diese Einträge füllen beim Schreiben einer Rechnung das Zahlungsmethode-Menü und die Kontodaten – so müssen IBAN oder PayPal-Adresse nicht jedes Mal neu getippt werden.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                ForEach(projectManager.savedAddresses) { address in
                    SettingsListRow(
                        icon: "mappin.and.ellipse",
                        title: address.label,
                        subtitle: address.formattedAddress.replacingOccurrences(of: "\n", with: ", "),
                        onEdit: {
                            addressToEdit = address
                            showingNewAddressSheet = true
                        },
                        onDelete: { addressToDelete = address }
                    )
                }

                if projectManager.savedAddresses.isEmpty {
                    Text("Noch keine Adresse gespeichert.")
                        .font(.appFont(size: 12))
                        .foregroundStyle(.secondary)
                }

                Button("Adresse hinzufügen…") {
                    addressToEdit = nil
                    showingNewAddressSheet = true
                }
                .frame(width: 240, alignment: .leading)
            } header: {
                Label("Adressbuch", systemImage: "mappin.and.ellipse")
            } footer: {
                Text("Ein kundenunabhängiges Adressbuch: dieselbe Firmenadresse lässt sich so für mehrere Kunden wiederverwenden, ohne sie mehrfach zu tippen.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $showingNewPaymentMethodSheet) {
            PaymentMethodEditorView(methodToEdit: paymentMethodToEdit)
                .environment(projectManager)
        }
        .alert("Zahlungsmethode wirklich löschen?", isPresented: Binding(get: { paymentMethodToDelete != nil }, set: { if !$0 { paymentMethodToDelete = nil } }), presenting: paymentMethodToDelete) { method in
            Button("Abbrechen", role: .cancel) { paymentMethodToDelete = nil }
            Button("Löschen", role: .destructive) {
                projectManager.deletePaymentMethod(method)
                paymentMethodToDelete = nil
            }
        } message: { method in
            Text("Bereits erstellte Rechnungen, die „\(method.label)“ verwenden, bleiben davon unberührt – die Zahlungsdaten sind dort als Momentaufnahme gespeichert.")
        }
        .sheet(isPresented: $showingNewAddressSheet) {
            AddressEditorView(addressToEdit: addressToEdit)
                .environment(projectManager)
        }
        .alert("Adresse wirklich löschen?", isPresented: Binding(get: { addressToDelete != nil }, set: { if !$0 { addressToDelete = nil } }), presenting: addressToDelete) { address in
            Button("Abbrechen", role: .cancel) { addressToDelete = nil }
            Button("Löschen", role: .destructive) {
                projectManager.deleteAddress(address)
                addressToDelete = nil
            }
        } message: { address in
            Text("Bereits erstellte Rechnungen, die „\(address.label)“ verwenden, bleiben davon unberührt – die Adresse ist dort als Momentaufnahme gespeichert.")
        }
    }

    /// NEU: Kurzbeschreibung der Zahlungsmethode in der Liste – vorher
    /// stand dort nur der frei vergebene Name, sodass zwei Einträge wie
    /// „PayPal privat“ und „PayPal Firma“ nicht auseinanderzuhalten waren,
    /// ohne sie einzeln zu öffnen.
    private func paymentSubtitle(_ method: SavedPaymentMethod) -> String {
        switch method.type {
        case .payPal:
            return method.payPalAddress ?? "PayPal"
        case .bankTransfer:
            var parts: [String] = []
            if let iban = method.iban, !iban.isEmpty { parts.append(iban) }
            if let bankName = method.bankName, !bankName.isEmpty { parts.append(bankName) }
            return parts.isEmpty ? "Banküberweisung" : parts.joined(separator: " · ")
        }
    }
}

// MARK: - Geldeintragungen

/// NEU: Bereich „Geldeintragungen" – Vorgaben für Beträge, die ohne
/// Rechnung eingenommen wurden.
struct MoneySettingsSection: View {
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        @Bindable var settings = settings

        Group {
            Section {
                SettingsPickerRow(
                    title: "Vorausgewählte Quelle",
                    selection: $settings.data.money.defaultSource,
                    options: MoneySource.allCases,
                    label: { $0.displayName },
                    help: "Welche Art von Eingang im Formular von Anfang an ausgewählt ist."
                )
            } header: {
                Label("Neue Eintragung", systemImage: "plus.circle")
            }

            Section {
                SettingsPickerRow(
                    title: "Fiverr",
                    selection: $settings.data.money.fiverrDefaultCurrency,
                    options: MoneyCurrency.allCases,
                    label: { $0.displayName },
                    help: "Fiverr zahlt in der Regel in US-Dollar aus – deshalb ist USD die Vorgabe. Über das Währungssymbol im Formular lässt sich jeder einzelne Betrag weiterhin umstellen."
                )
                SettingsPickerRow(
                    title: "Bargeld",
                    selection: $settings.data.money.cashDefaultCurrency,
                    options: MoneyCurrency.allCases,
                    label: { $0.displayName },
                    help: "Bargeld wird üblicherweise in Euro geführt."
                )
            } header: {
                Label("Währungen", systemImage: "dollarsign.circle")
            } footer: {
                // WICHTIG: Die beiden Währungen werden in der App niemals
                // addiert (siehe MoneyEntry.swift). Das ist eine bewusste
                // Entscheidung und keine Unvollständigkeit – der Text
                // erklärt es, damit es nicht als Fehler missverstanden wird.
                Text("Euro und US-Dollar werden getrennt geführt und nie addiert: Fiverr rechnet selbst um – zu einem Kurs und zu einem Zeitpunkt, den die App nicht kennt. Eine Summe aus beiden Währungen wäre zwangsläufig falsch.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                SettingsToggleRow(
                    title: "Vorschau unter dem Betragsfeld",
                    isOn: $settings.data.money.showAmountPreview,
                    help: "Zeigt noch einmal, mit welchem Wert und in welcher Währung der Betrag verbucht wird. Bei zwei getrennt geführten Währungen ist das die wichtigste Kontrolle vor dem Speichern."
                )
            } header: {
                Label("Eingabe", systemImage: "keyboard")
            }
        }
    }
}
