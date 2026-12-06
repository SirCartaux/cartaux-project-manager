import SwiftUI
import AppKit

/// NEU (Geld-eintragen-Feature): Was in diesem Fenster gerade entsteht.
///
/// Ausgewählt wird das über das Menü ganz oben im Fenster (siehe
/// `InvoiceEditorView.entryModePicker`) – außerhalb der dargestellten
/// Rechnung, damit klar bleibt, dass die Wahl das GANZE Fenster betrifft
/// und nicht ein Feld innerhalb der Rechnung.
///
/// Der zweite Fall ist bewusst nicht "Gutschrift" o.ä. genannt: Es geht
/// nicht um eine Korrektur einer Rechnung, sondern um Geld, für das es gar
/// keine Rechnung gibt (Fiverr zahlt über die Plattform aus, Bargeld wird
/// direkt bezahlt).
enum InvoiceEntryMode: String, CaseIterable, Identifiable {
    case invoice
    case moneyWithoutInvoice

    var id: String { rawValue }

    /// Beschriftung im Auswahlmenü.
    var title: String {
        switch self {
        case .invoice: return "Rechnung erstellen..."
        case .moneyWithoutInvoice: return "Geld eintragen..."
        }
    }

    var navigationTitle: String {
        switch self {
        case .invoice: return "Neue Rechnung"
        case .moneyWithoutInvoice: return "Geld eintragen"
        }
    }

    var symbolName: String {
        switch self {
        case .invoice: return "doc.text"
        case .moneyWithoutInvoice: return "dollarsign.circle"
        }
    }
}

/// GEÄNDERT (visuelles Redesign, auf Wunsch): War vorher ein klassisches
/// `Form` mit Sections (Empfänger/Daten/Positionen/Zahlungsmethode/
/// Notizen) – funktional komplett in Ordnung, aber optisch reine
/// Formular-Bürokratie, die nichts mit dem Aussehen der fertigen Rechnung
/// zu tun hatte. Jetzt stattdessen ein WYSIWYG-artiger Editor: dieselbe
/// "Papier"-Karte wie `InvoicePaperView` (identische Breite, Ränder,
/// Farben, Schriftgrößen – siehe `InvoicePaperView.InvoiceLayout`), nur
/// dass die Textstellen, die später tatsächlich befüllt werden
/// (Empfänger, Datum, Positionen, Zahlungsziel, Zahlungsmethode, Notiz),
/// direkt als Textfelder AUF dieser Karte liegen. Man "bastelt" die
/// Rechnung dadurch quasi direkt an der Stelle, an der sie später auch
/// aussieht – statt vorher in einem generischen Formular und danach erst
/// in der fertigen Vorschau. Rechnungssteller-Block, Zwischensatz,
/// Umsatzsteuer-Hinweis und Grußformel sind bewusst weiterhin STATISCH
/// (exakt wie in `InvoicePaperView`) – das waren auch im alten Formular
/// keine editierbaren Felder.
///
/// Fensterchrome (Sidebar-Buttons fürs Adressbuch, Zahlungsmethoden-
/// Verwaltung, Positionen hinzufügen/entfernen) sitzt bewusst dezent/
/// klein direkt neben den betroffenen Blöcken statt in eigenen
/// Form-Sections, damit der Gesamteindruck "Rechnung, kein Formular"
/// bleibt.
///
/// Die komplette Datenlogik (State, Validierung, Adressbuch-Handling,
/// `createInvoice`) ist unverändert aus der vorherigen Version
/// übernommen – geändert hat sich ausschließlich `body` plus die neuen
/// privaten Hilfs-Views darunter.
struct InvoiceEditorView: View {
    @Environment(ProjectManager.self) private var projectManager
    @Environment(\.dismiss) private var dismiss

    let client: Client
    // NEU: Wird nach erfolgreichem Erstellen mit der neuen Rechnung
    // aufgerufen (siehe ProjectListView, dort direkt selektiert).
    var onCreate: ((Invoice) -> Void)?
    // NEU (Geld-eintragen-Feature): Wird aufgerufen, wenn statt einer
    // Rechnung ein Betrag OHNE Rechnung erfasst wurde (Fiverr/Bar).
    // ProjectListView selektiert den neuen Eintrag damit direkt – exakt
    // dasselbe Verhalten wie `onCreate` bei einer Rechnung.
    var onMoneyEntryCreated: ((MoneyEntry) -> Void)?

    // NEU (Geld-eintragen-Feature): Was in diesem Fenster gerade entsteht.
    //
    // Umschaltbar über das Auswahlmenü GANZ OBEN im Fenster – außerhalb der
    // dargestellten Rechnung, wie gewünscht. Beide Modi teilen sich dieses
    // View-Objekt, damit der bereits eingetippte Rechnungsinhalt beim
    // Hin- und Herschalten NICHT verloren geht (der `@State` unten bleibt
    // beim Wechsel des Inhalts erhalten – würde stattdessen das ganze
    // Fenster ausgetauscht, wäre alles wieder leer).
    @State private var entryMode: InvoiceEntryMode = .invoice

    @State private var recipientName: String = ""
    // GEÄNDERT: War vorher ein einzelnes `recipientAddress: String`.
    @State private var recipientStreet: String = ""
    @State private var recipientPostalCode: String = ""
    @State private var recipientCity: String = ""
    // NEU: Auswahl im Adressbuch-Menü. `nil` = "Manuell eingeben"
    // bzw. eine Adresse, die (noch) nicht im Adressbuch gespeichert ist.
    @State private var selectedAddressId: UUID?

    @State private var invoiceDate: Date = Date()
    @State private var hasDeviatingServiceDate = false
    @State private var serviceDate: Date = Date()
    @State private var lineItems: [InvoiceLineItem] = [InvoiceLineItem()]
    @State private var selectedPaymentMethodId: UUID?
    /// NEU (Einstellungen-Ausbau): Zahlungsziel und Hinweistext sind
    /// Vorgaben aus den Einstellungen (siehe
    /// `InvoiceDefaultSettings`) – vorher stand hier fest 14 bzw. ein
    /// leerer Text.
    @State private var dueInDays: Int = AppSettingsStore.shared.data.invoices.dueInDays
    @State private var notes: String = AppSettingsStore.shared.data.invoices.notes

    @State private var showingNewPaymentMethodSheet = false

    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "de_DE")
        return formatter
    }()

    // NEU: Für die statische Vorschau von "Leistungsdatum: ..." innerhalb
    // der Tabelle, solange kein abweichendes Leistungsdatum aktiv ist –
    // exakt dieselbe Formatierung wie in `InvoicePaperView`.
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        return formatter
    }()

    // GEÄNDERT (auf Wunsch): Summiert jetzt `lineTotal` (Einzelpreis ×
    // Menge, siehe InvoiceLineItem in Invoice.swift) statt des rohen
    // `amount`, damit die Live-Vorschau der Summe hier im Editor exakt
    // dieselbe Zahl zeigt, die später auch in `Invoice.total` landet.
    private var total: Double {
        lineItems.reduce(0) { $0 + $1.lineTotal }
    }

    /// NEU (Einstellungen-Ausbau): Die Vorgaben für neue Rechnungen, siehe
    /// `InvoiceDefaultSettings`. Bewusst als berechnete Eigenschaft statt
    /// als Kopie im `@State` – so wirkt eine Änderung in den Einstellungen
    /// sofort auf dieses Fenster, und es gibt nur eine Wahrheit.
    private var invoiceDefaults: InvoiceDefaultSettings {
        AppSettingsStore.shared.data.invoices
    }

    private var formattedTotal: String {
        Self.currencyFormatter.string(from: NSNumber(value: total)) ?? "0,00 €"
    }

    private func formattedDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private var selectedPaymentMethod: SavedPaymentMethod? {
        guard let selectedPaymentMethodId else { return nil }
        return projectManager.savedPaymentMethods.first { $0.id == selectedPaymentMethodId }
    }

    // NEU: Bedingung für den "Adresse hinzufügen"-Button – unabhängig
    // davon, ob gerade schon eine Adresse ausgewählt ist (und die Felder
    // damit gesperrt/vorbefüllt sind): sobald alle vier Felder etwas
    // enthalten, kann daraus ein neuer Adressbuch-Eintrag erstellt werden.
    private var canAddAddress: Bool {
        !recipientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !recipientStreet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !recipientPostalCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !recipientCity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isValid: Bool {
        guard !recipientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard selectedPaymentMethod != nil else { return false }
        let validLineItems = lineItems.filter {
            !$0.itemDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.amount > 0
        }
        return !validLineItems.isEmpty
    }

    // NEU: Die drei Spaltenbreiten der Positionstabelle – exakt aus
    // `InvoicePaperView.InvoiceLayout` übernommen, damit die editierbare
    // Tabelle hier PIXELGENAU an derselben Stelle sitzt wie in der
    // späteren, echten Rechnung.
    private var column1Width: CGFloat {
        InvoicePaperView.InvoiceLayout.contentWidth * InvoicePaperView.InvoiceLayout.column1Fraction
    }
    private var column3Width: CGFloat {
        InvoicePaperView.InvoiceLayout.contentWidth * InvoicePaperView.InvoiceLayout.column3Fraction
    }
    private var column2Width: CGFloat {
        InvoicePaperView.InvoiceLayout.contentWidth - column1Width - column3Width
    }

    // MARK: - Auswahl ganz oben (Rechnung / Geld ohne Rechnung)
    //
    // NEU (Geld-eintragen-Feature): Ein echtes Auswahlmenü (`Picker` mit
    // `.menu`-Stil) – sieht aus wie ein Dropdown mit dem aktuell gewählten
    // Eintrag und klappt beim Klicken beide Möglichkeiten aus. Genau das
    // war gewünscht: "ganz oben im Fenster ein Dropdown ausklappen".
    //
    // Warum ein Menü und keine Segmentsteuerung: Die beiden Möglichkeiten
    // sind keine gleichwertigen Varianten desselben Vorgangs, sondern zwei
    // verschiedene Dokumente. Ein Menü macht das deutlicher und hält die
    // Leiste schmal.
    private var entryModePicker: some View {
        HStack(spacing: 10) {
            Image(systemName: entryMode.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(entryMode == .invoice ? Color.accentColor : MoneySource.fiverr.tintColor)
                .frame(width: 16)

            Text("Was möchtest du erfassen?")
                .font(.appFont(size: 12))
                .foregroundStyle(.secondary)

            Picker("", selection: $entryMode) {
                ForEach(InvoiceEntryMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()

            Spacer(minLength: 0)

            // Kurzer Hinweis, damit die Währungstrennung schon VOR dem
            // Ausfüllen klar ist – sie ist der Kern dieses Features.
            if entryMode == .moneyWithoutInvoice {
                HStack(spacing: 5) {
                    CurrencyBadge(currency: .euro, compact: true)
                    Text("und")
                        .font(.appFont(size: 10))
                        .foregroundStyle(.secondary)
                    CurrencyBadge(currency: .usDollar, compact: true)
                    Text("werden getrennt geführt")
                        .font(.appFont(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color(nsColor: .controlBackgroundColor))
        .animation(.easeInOut(duration: 0.18), value: entryMode)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // NEU (Geld-eintragen-Feature): Das Auswahlmenü sitzt GANZ
                // OBEN im Fenster und AUSSERHALB der Rechnung – bewusst
                // nicht im Scrollbereich, damit es beim Scrollen durch die
                // Rechnung nicht wegwandert und immer erreichbar bleibt.
                entryModePicker

                Divider()

                switch entryMode {
                case .invoice:
                    ScrollView {
                        invoiceCard
                            .padding(48)
                            .frame(maxWidth: .infinity)
                    }
                    // NEU: dezenter, neutraler Hintergrund HINTER der "Papier"-
                    // Karte (dieselbe Systemfarbe, die z.B. Preview.app/Pages
                    // hinter Dokumenten verwendet) – sorgt für Kontrast und Tiefe,
                    // ohne selbst optisch aufzufallen.
                    .background(Color(nsColor: .underPageBackgroundColor))

                case .moneyWithoutInvoice:
                    // NEU: Formular für Beträge ohne Rechnung
                    // (Fiverr in US-Dollar, Bargeld in Euro) – eigene View
                    // mit eigenem Zustand und eigenem "Eintragen"-Knopf,
                    // siehe MoneyEntryFormView.
                    MoneyEntryFormView(client: client) { newEntry in
                        onMoneyEntryCreated?(newEntry)
                    }
                }
            }
            .navigationTitle(entryMode.navigationTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(entryMode == .invoice ? "Abbrechen" : "Schließen") { dismiss() }
                }
                // Der "Erstellen"-Knopf gehört nur zur Rechnung. Im Modus
                // "Geld eintragen" hat das Formular seinen eigenen Knopf
                // direkt beim Betrag (siehe MoneyEntryFormView) – dort
                // schaut der Nutzer hin, nicht in die Fensterleiste.
                if entryMode == .invoice {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Erstellen") { createInvoice() }
                            .disabled(!isValid)
                    }
                }
            }
        }
        // GEÄNDERT (auf Wunsch): deutlich größeres Fenster als vorher
        // (480×620) – die "Papier"-Karte allein ist bereits 640pt breit,
        // dazu kommt jetzt ringsum spürbar mehr Luft statt direkt am
        // Fensterrand zu kleben.
        .frame(minWidth: 860, idealWidth: 920, minHeight: 820, idealHeight: 900)
        .onChange(of: selectedAddressId) { _, newValue in
            guard let newValue,
                  let address = projectManager.savedAddresses.first(where: { $0.id == newValue })
            else { return }
            recipientStreet = address.street
            recipientPostalCode = address.postalCode
            recipientCity = address.city
            // NEU: Vollständigen Namen aus dem Adressbuch übernehmen
            // (siehe `SavedAddress.fullName`) – nur wenn dort tatsächlich
            // einer hinterlegt ist, damit ältere Adressbuch-Einträge ohne
            // diesen Namen das bereits eingetippte `recipientName` nicht
            // einfach leeren.
            let trimmedFullName = address.fullName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedFullName.isEmpty {
                recipientName = trimmedFullName
            }
        }
        .onChange(of: dueInDays) { _, newValue in
            // NEU: War vorher ein `Stepper` mit festem Bereich (1...90).
            // Das Zahlungsziel ist jetzt ein freies Textfeld direkt im
            // Fließtext (siehe `paymentBlock`) – diese Untergrenze
            // verhindert trotzdem, dass z.B. eine leere Eingabe zu 0
            // oder einem negativen Zahlungsziel führt.
            if newValue < 1 { dueInDays = 1 }
        }
        .onAppear {
            // GEÄNDERT: Vorbelegung nutzt jetzt bevorzugt den zuletzt für
            // diesen Kunden verwendeten Rechnungsnamen (siehe
            // `Client.invoiceRecipientName`, wird nach jeder Rechnung
            // aktualisiert – siehe `ProjectManager.createInvoice`), statt
            // einfach `client.name` zu übernehmen. `client.name` ist der
            // intern in der App verwendete (Spitz-/Projekt-)Name und
            // stimmt nicht immer mit dem bürgerlichen Namen überein, der
            // auf der Rechnung stehen muss. Solange für diesen Kunden noch
            // nie eine Rechnung erstellt wurde, bleibt `client.name`
            // weiterhin der Fallback.
            recipientName = client.invoiceRecipientName ?? client.name
            // GEÄNDERT: Prefill jetzt aus den drei strukturierten Feldern
            // des Kunden (siehe Client.invoiceRecipientStreet etc.).
            //
            // GEÄNDERT (Einstellungen-Ausbau): Das Übernehmen lässt sich
            // abschalten (siehe
            // `InvoiceDefaultSettings.prefillRecipientFromLastInvoice`). Der
            // Name bleibt in beiden Fällen gesetzt – ohne ihn wäre die
            // Rechnung von Anfang an unvollständig, und er ist ohnehin
            // immer derselbe Kunde.
            if invoiceDefaults.prefillRecipientFromLastInvoice {
                recipientStreet = client.invoiceRecipientStreet ?? ""
                recipientPostalCode = client.invoiceRecipientPostalCode ?? ""
                recipientCity = client.invoiceRecipientCity ?? ""
            }
            if selectedPaymentMethodId == nil {
                // NEU (Einstellungen-Ausbau): Bevorzugt die in den
                // Einstellungen hinterlegte Zahlungsmethode. Die Prüfung,
                // ob es sie überhaupt noch gibt, ist wichtig: Der Eintrag
                // könnte zwischenzeitlich gelöscht worden sein, und ein
                // Verweis ins Leere würde hier zu einem unbrauchbaren
                // Formularzustand führen (kein „Erstellen“ möglich, ohne
                // dass klar wäre, warum).
                let preferredID = AppSettingsStore.shared.data.invoices.defaultPaymentMethodID
                if let preferredID,
                   projectManager.savedPaymentMethods.contains(where: { $0.id == preferredID }) {
                    selectedPaymentMethodId = preferredID
                } else {
                    selectedPaymentMethodId = projectManager.savedPaymentMethods.first?.id
                }
            }
        }
        .sheet(isPresented: $showingNewPaymentMethodSheet) {
            PaymentMethodEditorView(methodToEdit: nil) { newMethod in
                selectedPaymentMethodId = newMethod.id
            }
        }
    }

    // MARK: - Die "Papier"-Karte

    // NEU: 1:1 dasselbe Grundgerüst wie `InvoicePaperView.body` (gleiche
    // Reihenfolge, gleiche Abstände/Paddings, gleiche Breite/Farben aus
    // `InvoiceLayout`) – nur dass an den befüllbaren Stellen echte
    // Eingabe-Elemente statt `Text` stehen. Siehe Typ-Kommentar oben.
    private var invoiceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("RECHNUNG")
                .font(.invoiceFont(size: 24, weight: .black))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
                .padding(.bottom, 28)

            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    issuerBlockStatic
                    Spacer()
                    dateField
                }
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        addressBookControls
                        recipientBlock
                    }
                    Spacer()
                    invoiceNumberPlaceholder
                }
            }
            .padding(.bottom, 50)

            Text("Für erbrachte Leistungen erlaube ich mir, folgenden Betrag in Rechnung zu stellen:")
                .font(.invoiceFont(size: 11))
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
                .padding(.bottom, 24)

            editableTable
                .padding(.bottom, 12)

            // NEU: War im alten Formular gar nicht editierbar (kein
            // Feld dafür) – zeigt hier unverändert denselben Text, den
            // `Invoice.vatNote` bekommt (siehe Invoice.swift), rein als
            // Vorschau.
            //
            // GEÄNDERT (Einstellungen-Ausbau): Der Text ist jetzt in den
            // Einstellungen frei wählbar und kann ganz abgeschaltet werden
            // – die Vorschau zeigt deshalb exakt das, was später auch auf
            // der Rechnung steht.
            if invoiceDefaults.useVatNote {
                Text(invoiceDefaults.vatNote)
                    .font(.invoiceFont(size: 9))
                    .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
                    .padding(.bottom, 50)
            }

            paymentBlock
                .padding(.bottom, 28)

            notesBlock
                .padding(.bottom, 28)

            Text("Mit freundlichen Grüßen,\n\(projectManager.invoiceIssuerProfile.name)")
                .font(.invoiceFont(size: 11))
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
        }
        .padding(InvoicePaperView.InvoiceLayout.paperPadding)
        .frame(width: InvoicePaperView.InvoiceLayout.paperWidth)
        .background(InvoicePaperView.InvoiceLayout.paperBackground)
        .cornerRadius(10)
        // NEU: etwas kräftigerer Schatten als beim reinen Anzeigen in
        // `InvoiceDetailView` – hebt die Karte deutlicher vom neuen,
        // dunkleren Hintergrund ab (siehe `.underPageBackgroundColor`
        // oben) und unterstreicht den "Blatt Papier"-Eindruck.
        .shadow(color: .black.opacity(0.18), radius: 20, y: 8)
    }

    // MARK: - Kopfbereich

    // GEÄNDERT (auf Wunsch, zurückgesetzt): Der Rechnungssteller stand
    // versehentlich fest codiert in `InvoicePaperView` (Name + Adresse
    // einer konkreten Person). Zurückgebaut: Diese Vorschau liest jetzt
    // direkt aus `projectManager.invoiceIssuerProfile` (siehe
    // SettingsView, dort editierbar) – exakt dem Profil, aus dem
    // `ProjectManager.createInvoice` beim tatsächlichen Erstellen der
    // Rechnung den `issuerName`/`issuerStreet`/... Snapshot übernimmt
    // (siehe Invoice.swift). Weiterhin bewusst nicht direkt editierbar
    // HIER im Editor (dafür gibt es die Einstellungen), nur eben nicht
    // mehr fest codiert.
    private var issuerBlockStatic: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("RECHNUNGSSTELLER")
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
            Text(projectManager.invoiceIssuerProfile.name)
                .font(.invoiceFont(size: 12))
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
            Text(projectManager.invoiceIssuerProfile.formattedAddress)
                .font(.invoiceFont(size: 12))
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
        }
    }

    // GEÄNDERT (auf Hinweis): Die kompakte `DatePicker`-Darstellung hat
    // intern etwas eigenen Rand (u.a. für den kleinen Kalender-Button, der
    // beim Hovern/Klicken erscheint) – dadurch saß der reine Datumstext im
    // NICHT ausgewählten Zustand optisch etwas zu weit links, nicht bündig
    // mit "DATUM" darüber. Der kleine `.padding(.trailing, -4)` schiebt
    // das ganze Feld etwas nach rechts, damit beide bündig abschließen.
    // GEÄNDERT (auf Hinweis): `.environment(\.colorScheme, .light)` NUR
    // hier auf dem `DatePicker` selbst (nicht global/app-weit!) – erzwingt
    // für dieses eine System-Steuerelement die helle macOS-Optik, exakt
    // nach demselben Grundprinzip wie `InvoicePaperView.InvoiceLayout`
    // (das Papier soll immer gleich aussehen, unabhängig vom App-weiten
    // Dark Mode) – nur dass es sich hier um ein natives Kontrollelement
    // statt um selbst gezeichnete Farben handelt.
    private var dateField: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("DATUM")
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
            // GEÄNDERT (globales Datums-Menü): eigenes scrollbares Rad.
            //
            // `.plain`-Stil, weil hier auf dem IMMER weißen "Papier" die
            // festen Rechnungsfarben gelten und nicht die des
            // App-Erscheinungsbilds. Der früher nötige
            // `.environment(\.colorScheme, .light)`-Trick (der nur das
            // Systemelement hell zwang) entfällt damit komplett – die
            // Farben sind jetzt explizit.
            DateField(
                date: $invoiceDate,
                style: .plain,
                font: .invoiceFont(size: 12),
                textColor: InvoicePaperView.InvoiceLayout.textPrimary
            )
        }
    }

    // NEU: Die Rechnungsnummer wird erst beim tatsächlichen Erstellen von
    // `ProjectManager.createInvoice` vergeben (siehe dort,
    // `nextInvoiceNumber`) – hier deshalb nur ein Platzhalter an exakt der
    // Stelle, an der auf der fertigen Rechnung später die echte Nummer
    // steht.
    private var invoiceNumberPlaceholder: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("RECHNUNGSNUMMER")
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
            Text("wird automatisch vergeben")
                .font(.invoiceFont(size: 11))
                .italic()
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
        }
    }

    // NEU: Kompakte, dezente Werkzeugleiste fürs Adressbuch – ersetzt den
    // vorherigen `Picker` + zwei Buttons im Formular. Bewusst klein/
    // sekundär gestylt, damit sie wie Editor-Werkzeug wirkt und nicht wie
    // Teil der gedruckten Rechnung.
    private var addressBookControls: some View {
        HStack(spacing: 10) {
            Menu {
                Button("Manuell eingeben") { selectedAddressId = nil }
                if !projectManager.savedAddresses.isEmpty {
                    Divider()
                    ForEach(projectManager.savedAddresses) { address in
                        Button(address.label) { selectedAddressId = address.id }
                    }
                }
            } label: {
                Label(
                    projectManager.savedAddresses.first(where: { $0.id == selectedAddressId })?.label ?? "Adressbuch",
                    systemImage: "person.crop.rectangle.stack"
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            // NEU (Dark-Mode-Fix): `Menu` ist ein natives AppKit-Control
            // (NSPopUpButton) – dessen Chrome/Rendering folgt dem
            // `colorScheme` der Umgebung, unabhängig davon, welche feste
            // Farbe man auf sein Label anwendet. Exakt dasselbe Prinzip
            // wie beim `DatePicker` in `dateField` weiter oben, nur dort
            // bislang übersehen.
            .environment(\.colorScheme, .light)

            Button {
                addCurrentAddressToBook()
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.plain)
            .disabled(!canAddAddress)
            .help("Aktuelle Adresse im Adressbuch speichern")

            Button {
                deleteSelectedAddress()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            // GEÄNDERT (Dark-Mode-Fix, auf Hinweis): war `.foregroundStyle(.red)`
            // – ein system-adaptives Rot, das im Dark Mode viel heller
            // wird und auf dem (immer weißen) Rechnungspapier kaum noch
            // zu erkennen war. Jetzt ein fest codiertes, dunkleres Rot,
            // exakt nach demselben Prinzip wie `InvoicePaperView.InvoiceLayout`
            // (Papier sieht immer gleich aus, unabhängig vom App-weiten
            // Erscheinungsbild).
            .foregroundStyle(Color(red: 0.72, green: 0.16, blue: 0.15))
            .disabled(selectedAddressId == nil)
            .help("Adressbuch-Eintrag löschen")
        }
        .font(.system(size: 11))
        // GEÄNDERT (Dark-Mode-Fix, auf Hinweis): war `.foregroundStyle(.secondary)`
        // – passt sich im Dark Mode an und wird hell/weiß, was auf dem
        // (immer weißen) Rechnungspapier unlesbar war. Jetzt derselbe fest
        // codierte, NICHT system-adaptive Grauton wie im restlichen
        // Papier-Text (`InvoicePaperView.InvoiceLayout.textSecondary`).
        .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
    }

    // NEU: Die vier Empfänger-Felder direkt im Rechnungs-Stil (Schriftart/
    // -größe/-farbe aus `InvoiceLayout`), statt generischer Formularzeilen
    // – exakt an der Stelle, an der später "RECHNUNGSEMPFÄNGER" steht.
    // Solange eine Adressbuch-Adresse ausgewählt ist, bleiben die Felder
    // gesperrt (siehe `.disabled`/`.opacity` unten) und zeigen exakt deren
    // Inhalt.
    private var recipientBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("RECHNUNGSEMPFÄNGER")
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
            paperTextField("Vollständiger Name", text: $recipientName)
            paperTextField("Straße und Hausnummer", text: $recipientStreet)
            HStack(spacing: 6) {
                paperTextField("PLZ", text: $recipientPostalCode)
                    .frame(width: 60)
                paperTextField("Ort", text: $recipientCity)
            }
        }
        .disabled(selectedAddressId != nil)
        .opacity(selectedAddressId != nil ? 0.65 : 1)
    }

    // GEÄNDERT (auf Hinweis): War vorher komplett randlos/hintergrundlos
    // – dadurch optisch nicht von der später gedruckten, echten Rechnung
    // zu unterscheiden, ABER auch nicht erkennbar, dass hier überhaupt
    // etwas eingegeben werden kann. Jetzt zusätzlich `.paperFieldBackground()`
    // (siehe `PaperFieldBackground` unten) – ein dezenter, dauerhaft
    // sichtbarer Hintergrund, der beim Hovern nochmal etwas dunkler wird.
    private func paperTextField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.invoiceFont(size: 12))
            .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
            .paperFieldBackground()
    }

    // MARK: - Positionstabelle

    // NEU: Editierbares Gegenstück zu `InvoicePaperView.invoiceTable` –
    // gleiche Spaltenbreiten, gleiche Balkenfarbe (`bandFill`) über Kopf-,
    // Positions- UND Leistungsdatum-Zeile hinweg (genau wie im
    // Original), nur mit `TextField`s statt `Text` in den Positionen plus
    // einer dezenten "Position hinzufügen"-Zeile. Verzichtet bewusst auf
    // die aufwändige Mindesthöhen-Messung (`tableTopHeight`/
    // `tableFooterHeight`) aus `InvoicePaperView` – die diente dort nur
    // dazu, GESAMT bei wenigen Positionen trotzdem am unteren Kartenrand
    // zu halten (wichtig fürs gedruckte PDF). Hier im Editor darf die
    // Tabelle stattdessen einfach mit der Anzahl der Positionen mitwachsen.
    private var editableTable: some View {
        VStack(spacing: 0) {
            tableHeaderRow
            ForEach($lineItems) { $item in
                editableItemRow(item: $item)
            }
            addPositionRow
            // NEU (Einstellungen-Ausbau): Die Zeile „Leistungsdatum“ lässt
            // sich ganz ausblenden (siehe
            // `InvoiceDefaultSettings.showServiceDateField`) – wer nie ein
            // abweichendes Leistungsdatum braucht, gewinnt hier eine Zeile
            // in der Tabelle, die nicht ständig erklärt werden muss.
            if invoiceDefaults.showServiceDateField {
                serviceDateRow
            }
            Color.clear.frame(height: 16)
            footerRow
        }
        .background(InvoicePaperView.InvoiceLayout.containerFill)
        .clipShape(RoundedRectangle(cornerRadius: InvoicePaperView.InvoiceLayout.cornerRadius, style: .continuous))
    }

    private var tableHeaderRow: some View {
        HStack(spacing: 0) {
            Text("ANZAHL").frame(width: column1Width, alignment: .center)
            Text("BESCHREIBUNG").frame(width: column2Width, alignment: .center)
            Text("BETRAG").frame(width: column3Width, alignment: .center)
        }
        .font(.invoiceLabelFont(size: 9))
        .tracking(0.5)
        .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
        .padding(.vertical, 8)
        .background(InvoicePaperView.InvoiceLayout.bandFill)
    }

    // NEU: Der kleine "minus"-Button zum Entfernen sitzt bewusst AUSSERHALB
    // der eigentlichen Spaltenbreite (per `.overlay`+`.offset`) – landet
    // dadurch im umgebenden Kartenrand (`paperPadding` = 40pt Luft) statt
    // mitten im Tabelleninhalt, wo er auf der echten Rechnung stören
    // würde.
    private func editableItemRow(item: Binding<InvoiceLineItem>) -> some View {
        HStack(spacing: 0) {
            TextField("", value: item.quantity, format: .number)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.invoiceFont(size: 10))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .paperFieldBackground()
                .padding(.horizontal, 3)
                .frame(width: column1Width, alignment: .center)

            TextField("Beschreibung", text: item.itemDescription)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.invoiceFont(size: 10))
                .foregroundStyle(Color.black)
                .frame(maxWidth: .infinity)
                .paperFieldBackground()
                .padding(.horizontal, 3)
                .frame(width: column2Width, alignment: .center)

            HStack(spacing: 3) {
                TextField("", value: item.amount, format: .number)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.trailing)
                    .font(.invoiceFont(size: 10))
                    .foregroundStyle(Color.black)
                Text("€")
                    .font(.invoiceFont(size: 10))
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            .frame(maxWidth: .infinity)
            .paperFieldBackground()
            .padding(.horizontal, 3)
            .frame(width: column3Width, alignment: .center)
        }
        .padding(.vertical, 5)
        .background(InvoicePaperView.InvoiceLayout.bandFill)
        .overlay(alignment: .trailing) {
            if lineItems.count > 1 {
                Button {
                    lineItems.removeAll { $0.id == item.wrappedValue.id }
                } label: {
                    // GEÄNDERT (auf Hinweis): War ein graues
                    // "minus.circle.fill" – jetzt stattdessen ein rotes
                    // Mülltonnen-Symbol, exakt wie der bestehende
                    // Adressbuch-Löschen-Button oben (`addressBookControls`),
                    // inkl. derselben fest codierten, NICHT system-adaptiven
                    // Rotfarbe (dieselbe Begründung: ein system-adaptives Rot
                    // wäre im Dark Mode zu hell für das weiße Papier).
                    Image(systemName: "trash")
                        .foregroundStyle(Color(red: 0.72, green: 0.16, blue: 0.15))
                }
                .buttonStyle(.plain)
                .offset(x: 24)
            }
        }
    }

    private var addPositionRow: some View {
        Button {
            lineItems.append(InvoiceLineItem())
        } label: {
            Label("Position hinzufügen", systemImage: "plus")
                .font(.system(size: 10))
        }
        .buttonStyle(.plain)
        // GEÄNDERT (Dark-Mode-Fix): fest statt system-adaptiv, siehe
        // Begründung bei `addressBookControls`.
        .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 6)
        .background(InvoicePaperView.InvoiceLayout.bandFill)
    }

    // NEU: Editierbares Gegenstück zur statischen "Leistungsdatum: ..."-
    // Unterzeile aus `InvoicePaperView` – zeigt ohne aktivierte
    // Checkbox schlicht das Rechnungsdatum (exakt der Fallback, den auch
    // die echte Rechnung verwendet, siehe dortiger Kommentar), mit
    // aktivierter Checkbox stattdessen einen eigenen `DatePicker`.
    private var serviceDateRow: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: column1Width)
            HStack(spacing: 6) {
                Text("Leistungsdatum:")
                if hasDeviatingServiceDate {
                    // GEÄNDERT (globales Datums-Menü): eigenes Rad statt des
                    // System-`DatePicker` – gleicher `.plain`-Stil wie das
                    // Rechnungsdatum oben, nur kleiner.
                    DateField(
                        date: $serviceDate,
                        style: .plain,
                        font: .invoiceFont(size: 8),
                        textColor: InvoicePaperView.InvoiceLayout.textPrimary
                    )
                } else {
                    Text(formattedDate(invoiceDate))
                }
                Toggle("abweichend", isOn: $hasDeviatingServiceDate)
                    .toggleStyle(.checkbox)
            }
            .font(.invoiceFont(size: 8))
            .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
            .frame(width: column2Width, alignment: .center)
            .padding(.vertical, 4)
            Color.clear.frame(width: column3Width)
        }
        .background(InvoicePaperView.InvoiceLayout.bandFill)
    }

    private var footerRow: some View {
        HStack(spacing: 0) {
            Text("GESAMT")
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoicePaperView.InvoiceLayout.labelGray)
                .frame(width: column1Width, alignment: .center)
            Text("")
                .frame(width: column2Width, alignment: .center)
            Text(formattedTotal)
                .font(.invoiceFont(size: 10))
                .foregroundStyle(Color.black)
                .frame(width: column3Width, alignment: .center)
        }
        .padding(.vertical, 8)
        .background(InvoicePaperView.InvoiceLayout.bandFill)
    }

    // MARK: - Zahlungshinweis

    // NEU: Ersetzt die vorherige separate "Zahlungsmethode"-Section.
    // Zahlungsziel (`dueInDays`) ist jetzt ein Textfeld MITTEN im Satz –
    // exakt wie er später auf der Rechnung steht (siehe
    // `InvoicePaperView.paymentInstructionBlock`) – und darunter die
    // Auswahl/Vorschau der eigentlichen Zahlungsmethode.
    private var paymentBlock: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                Text("Bitte überweise den Gesamtbetrag von \(formattedTotal) innerhalb von")
                TextField("", value: $dueInDays, format: .number)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .paperFieldBackground()
                    .frame(width: 34)
                Text("Tagen per \(selectedPaymentMethod?.type == .bankTransfer ? "Banküberweisung" : "PayPal").")
            }
            .font(.invoiceFont(size: 11))
            .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                // GEÄNDERT (auf Hinweis): War vorher ein natives `Picker`
                // (Pulldown-Button) – dessen Beschriftungstext nutzte eine
                // system-adaptive Farbe und war im Dark Mode auf dem
                // (immer weißen) Papier komplett unsichtbar, exakt
                // dasselbe Problem wie bei den anderen Knöpfen zuvor.
                // Jetzt stattdessen ein kleines Klapp-Pfeil-Icon direkt
                // NEBEN der eigentlichen Zahlungsdetails-Zeile (siehe
                // unten), das ein Menü zum Umschalten der Zahlungsmethode
                // öffnet – fest eingefärbt statt system-adaptiv, wie der
                // Rest der Editor-Werkzeuge.
                if let method = selectedPaymentMethod {
                    Group {
                        switch method.type {
                        case .payPal:
                            paymentDetailLine("PayPal-Adresse: \(method.payPalAddress ?? "")")
                        case .bankTransfer:
                            VStack(spacing: 2) {
                                paymentDetailLine("Kontoinhaber: \(method.accountHolder ?? "")")
                                Text("IBAN: \(method.iban ?? "")")
                                Text("BIC: \(method.bic ?? "")")
                                Text("Bank: \(method.bankName ?? "")")
                            }
                        }
                    }
                    .font(.invoiceFont(size: 11))
                    .foregroundStyle(InvoicePaperView.InvoiceLayout.textPrimary)
                } else {
                    paymentDetailLine("Keine Zahlungsmethode ausgewählt")
                        .font(.invoiceFont(size: 11))
                        .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
                }

                Button("Neue Zahlungsmethode hinzufügen...") {
                    showingNewPaymentMethodSheet = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                // GEÄNDERT (Dark-Mode-Fix): fest statt system-adaptiv, siehe
                // Begründung bei `addressBookControls`.
                .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // NEU (auf Hinweis): Eine Zeile der Zahlungsdetails plus einem
        // kleinen Klapp-Pfeil-Icon direkt daneben, das ein Menü zum
        // Umschalten der gespeicherten Zahlungsmethode öffnet (ersetzt den
        // vorherigen, im Dark Mode unsichtbaren `Picker` – siehe Kommentar
        // bei `paymentBlock`). Fest eingefärbt statt system-adaptiv.
        private func paymentDetailLine(_ text: String) -> some View {
            HStack(spacing: 5) {
                Text(text)
                    .foregroundStyle(.black) // Auch den Text auf dem weißen Papier schwarz halten
                
                Menu {
                    ForEach(projectManager.savedPaymentMethods) { method in
                        Button(method.label) { selectedPaymentMethodId = method.id }
                    }
                } label: {
                    Image(systemName: "chevron.down.circle")
                        .foregroundStyle(.black) // <-- Strikte Fixierung auf Schwarz
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                // NEU (Dark-Mode-Fix): Der native Disclosure-Pfeil, den
                // `Menu` automatisch neben dem Label zeichnet, war exakt
                // demselben Problem unterworfen wie der Rest hier (unsichtbar
                // im Dark Mode auf weißem Papier) – dadurch bislang gar
                // nicht aufgefallen. Jetzt, wo `.environment(\.colorScheme,
                // .light)` ihn ebenfalls sichtbar macht, würde er zusätzlich
                // zu unserem eigenen "chevron.down.circle"-Icon erscheinen
                // (zwei Pfeile nebeneinander). `.menuIndicator(.hidden)`
                // blendet NUR diesen nativen, zusätzlichen Pfeil aus – unser
                // eigenes Icon bleibt unverändert die einzige, bewusst
                // gestaltete Klick-Affordanz.
                .menuIndicator(.hidden)
                // `Menu` ist zudem ein natives AppKit-Control
                // (NSPopUpButton), dessen Symbol-Rendering dem `colorScheme`
                // der Umgebung folgt und die explizite Vordergrundfarbe auf
                // dem Label dabei überschreibt – daher zusätzlich derselbe
                // Fix wie bei den `DatePicker`s und dem Adressbuch-Menü oben.
                .environment(\.colorScheme, .light)
            }
        }

    // MARK: - Notiz

    private var notesBlock: some View {
        TextField("Optionale Notiz für den Kunden", text: $notes, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(2...4)
            .font(.invoiceFont(size: 11))
            .foregroundStyle(InvoicePaperView.InvoiceLayout.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperFieldBackground()
    }

    // MARK: - Adressbuch-Aktionen

    // NEU: Erstellt aus dem aktuellen Inhalt der vier Empfänger-Felder
    // einen neuen Adressbuch-Eintrag (`SavedAddress`). Der Anzeigename
    // (`label`, fürs Menü) ist bewusst identisch zum vollständigen Namen
    // (`fullName`) – dieser Schnellweg braucht keinen eigenen, davon
    // abweichenden Anzeigenamen. Wählt den neuen Eintrag danach direkt
    // aus (sperrt die Felder, zeigt also, dass jetzt ein "echter"
    // Adressbuch-Eintrag aktiv ist).
    private func addCurrentAddressToBook() {
        let trimmedName = recipientName.trimmingCharacters(in: .whitespacesAndNewlines)
        let newAddress = SavedAddress(
            label: trimmedName,
            street: recipientStreet.trimmingCharacters(in: .whitespacesAndNewlines),
            postalCode: recipientPostalCode.trimmingCharacters(in: .whitespacesAndNewlines),
            city: recipientCity.trimmingCharacters(in: .whitespacesAndNewlines),
            fullName: trimmedName
        )
        projectManager.addAddress(newAddress)
        selectedAddressId = newAddress.id
    }

    // NEU: Löscht den aktuell ausgewählten Adressbuch-Eintrag und leert
    // anschließend alle vier Empfänger-Felder (statt sie z.B. weiterhin
    // die – jetzt gelöschten – Werte anzeigen zu lassen), damit klar ist,
    // dass wieder von vorne angefangen werden muss.
    private func deleteSelectedAddress() {
        guard let selectedAddressId,
              let address = projectManager.savedAddresses.first(where: { $0.id == selectedAddressId })
        else { return }
        projectManager.deleteAddress(address)
        self.selectedAddressId = nil
        recipientName = ""
        recipientStreet = ""
        recipientPostalCode = ""
        recipientCity = ""
    }

    private func createInvoice() {
        guard let paymentMethod = selectedPaymentMethod else { return }
        let validLineItems = lineItems.filter {
            !$0.itemDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.amount > 0
        }

        let newInvoice = projectManager.createInvoice(
            for: client,
            date: invoiceDate,
            serviceDate: hasDeviatingServiceDate ? serviceDate : nil,
            recipientName: recipientName.trimmingCharacters(in: .whitespacesAndNewlines),
            recipientStreet: recipientStreet.trimmingCharacters(in: .whitespacesAndNewlines),
            recipientPostalCode: recipientPostalCode.trimmingCharacters(in: .whitespacesAndNewlines),
            recipientCity: recipientCity.trimmingCharacters(in: .whitespacesAndNewlines),
            lineItems: validLineItems,
            paymentMethod: paymentMethod,
            dueInDays: dueInDays,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
        )

        if let newInvoice {
            onCreate?(newInvoice)
        }
        dismiss()
    }
}

// NEU (auf Hinweis): Gemeinsamer visueller Stil für alle bearbeitbaren
// Textfelder direkt "auf dem Papier" in `InvoiceEditorView`. Vorher waren
// diese Felder randlos und farblich identisch zum Papier selbst – dadurch
// war nicht erkennbar, WO man überhaupt etwas eingeben kann. Jetzt ein
// dezenter, dauerhaft sichtbarer, leicht dunklerer Hintergrund (deutlich
// heller als die grauen Tabellenbalken, aber klar unterscheidbar vom
// reinen Papierweiß), der beim Hovern nochmal einen Tick dunkler wird –
// rein als kleines Stück Interaktivität/Feedback, nicht als Ersatz für
// einen echten Fokus-Zustand. Beide Farben sind bewusst fest codiert
// (nicht system-adaptiv), exakt nach demselben Prinzip wie
// `InvoicePaperView.InvoiceLayout` – das Papier soll immer gleich
// aussehen, unabhängig vom Dark Mode. Bewusst als eigenständiger,
// datei-globaler Typ statt verschachtelt in `InvoiceEditorView` – ein
// `ViewModifier` mit eigenem `@State` (für den Hover-Zustand) braucht als
// Werttyp eine eigene Identität pro Verwendungsstelle; das funktioniert
// bei einer `View`-Extension auf Datei-Ebene unmittelbarer als bei einem
// verschachtelten, privaten Typ (dort wären Zugriffsrechte über die
// Extension hinweg nötig).
private struct PaperFieldBackground: ViewModifier {
    @State private var isHovering = false

    private static let defaultFill = Color(red: 0.94, green: 0.94, blue: 0.945)
    private static let hoverFill = Color(red: 0.885, green: 0.885, blue: 0.895)

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isHovering ? Self.hoverFill : Self.defaultFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .onHover { hovering in
                isHovering = hovering
            }
            .animation(.easeOut(duration: 0.12), value: isHovering)
    }
}

private extension View {
    func paperFieldBackground() -> some View {
        modifier(PaperFieldBackground())
    }
}
