import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// NEU (PDF-Export): Reine "Papier"-Darstellung einer Rechnung – Kopf,
/// Positionstabelle, Zahlungshinweis, Fußtext – OHNE jegliches Bildschirm-
/// Chrome (Karten-Look, Schatten, ScrollView, Toolbar). Wurde aus dem
/// vorherigen `InvoiceDetailView.body` herausgelöst, damit exakt dieselbe
/// Ansicht sowohl auf dem Bildschirm (dort zusätzlich in Karte+Schatten
/// eingebettet, siehe `InvoiceDetailView`) als auch für den PDF-Export
/// (siehe `InvoicePDFExporter`, per `ImageRenderer` direkt in einen PDF-
/// Kontext gezeichnet) verwendet wird – ohne den Inhalt zweimal pflegen
/// zu müssen. Braucht bewusst keinen `Client`-Parameter: alle
/// angezeigten Daten (Absender/Empfänger inkl. Adresse) sind bereits als
/// Snapshot in der `Invoice` selbst enthalten (siehe Invoice.swift).
///
/// GEÄNDERT (Rechnungs-Layout Redesign): Layout an die vom Nutzer
/// mitgeschickte Referenz-Vorlage "Rechnung_2.pdf" angeglichen (Maße,
/// Farben und Schriftgrößen wurden direkt aus der PDF ausgemessen, nicht
/// nach Augenmaß geschätzt):
/// - Kopfbereich: zwei zeilenweise oben ausgerichtete HStacks
///   (Rechnungssteller+Datum / Rechnungsempfänger+Rechnungsnummer), damit
///   DATUM exakt auf Höhe von RECHNUNGSSTELLER und RECHNUNGSNUMMER exakt
///   auf Höhe von RECHNUNGSEMPFÄNGER sitzt – unabhängig davon, dass der
///   linke Adressblock (4 Zeilen) höher ist als der rechte (2 Zeilen).
/// - Positionstabelle: eine Karte mit abgerundeten Ecken, grauen Balken
///   für Kopf-/Fußzeile und jede Position, striktem 3-Spalten-Raster mit
///   ZENTRIERTEM Inhalt je Zelle (siehe `InvoiceTableRow`).
/// - Leistungsdatum steht (wie in der Vorlage) als schmale Unterzeile
///   direkt unter der letzten Position IN der Tabelle.
/// - Der Zahlungshinweis ist in zwei Absätze aufgeteilt: Ankündigungssatz
///   linksbündig, darunter die Zahlungsdetails (PayPal-Adresse bzw.
///   Kontodaten) zentriert.
struct InvoicePaperView: View {
    let invoice: Invoice

    // NEU (Docking-Bugfix Leistungsdatum, 2. Anlauf): Die reine
    // `Spacer(minLength: 0)`-Lösung in `invoiceTable` hat sich trotz
    // korrekter Reihenfolge im Code (ForEach -> Leistungsdatum-Zeile ->
    // Spacer -> GESAMT) nicht zuverlässig so verhalten wie erwartet – die
    // Leistungsdatum-Zeile landete weiterhin mittig im freien Bereich
    // statt direkt unter der letzten Position. Statt uns weiter auf die
    // automatische Restplatz-Verteilung von SwiftUI zu verlassen, messen
    // wir jetzt die tatsächliche Höhe von "Kopf+Positionen+Leistungsdatum"
    // (`tableTopHeight`) und von der GESAMT-Zeile (`tableFooterHeight`)
    // per `GeometryReader`+`PreferenceKey` und berechnen die nötige Lücke
    // dazwischen selbst (siehe `invoiceTable`) – dadurch ist die Position
    // von Kopf/Positionen (immer oben, keine Restplatz-Ambiguität mehr)
    // und GESAMT (immer exakt am unteren Kartenrand) beide fest bestimmt
    // statt von SwiftUIs interner Flex-Verteilung abhängig.
    @State private var tableTopHeight: CGFloat = 0
    @State private var tableFooterHeight: CGFloat = 0

    // NEU: Hilfstyp für die Höhenmessung oben – liest die tatsächliche
    // Höhe einer View über einen unsichtbaren `GeometryReader` im
    // Hintergrund aus (Standardtechnik für "miss die Größe einer SwiftUI-
    // View"). `reduce` überschreibt bewusst statt zu addieren, da wir pro
    // `.onPreferenceChange`-Aufruf immer nur GENAU einen Wert (aus GENAU
    // einem GeometryReader) erwarten.
    private struct HeightPreferenceKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = nextValue()
        }
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        return formatter
    }()

    private static let currencyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "de_DE")
        return formatter
    }()

    // NEU: Farb- und Maßwerte 1:1 aus der Referenz-PDF ausgemessen
    // (Vektor-Rechtecke der grauen Flächen bzw. Pixelfarben der
    // gerenderten Vorlage), siehe Analyse im Chat. Zentral hier
    // gesammelt, damit `invoiceTable` weiter unten übersichtlich bleibt.
    enum InvoiceLayout {
        static let containerFill = Color(red: 237 / 255, green: 237 / 255, blue: 238 / 255)   // #EDEDEE
        static let bandFill = Color(red: 222 / 255, green: 223 / 255, blue: 224 / 255)         // #DEDFE0
        static let labelGray = Color(red: 172 / 255, green: 166 / 255, blue: 173 / 255)        // #ACA6AD
        // NEU (Dark-Mode-Fix): Die Rechnung soll wie ein Blatt Papier
        // IMMER gleich aussehen, unabhängig vom App-weiten Erscheinungsbild
        // (Hell/Dunkel) UND unabhängig davon, ob sie gerade am Bildschirm
        // gezeigt oder als PDF exportiert wird. `Color(nsColor:
        // .textBackgroundColor)` (Hintergrund) und alle Texts ohne
        // explizite Farbe (implizit `.primary`/`.secondary`, die sich
        // beide automatisch an Dark Mode anpassen – `.primary` wird dort
        // weiß statt schwarz) wurden deshalb durch diese drei fest
        // codierten, NICHT system-adaptiven Farben ersetzt.
        static let paperBackground = Color(red: 1, green: 1, blue: 1)          // fixes Weiß, kein .textBackgroundColor
        static let textPrimary = Color(red: 0, green: 0, blue: 0)             // fixes Schwarz statt .primary
        static let textSecondary = Color(red: 0.45, green: 0.45, blue: 0.45)  // fixes Grau statt .secondary
        static let cornerRadius: CGFloat = 6
        // GEÄNDERT: Spaltenverhältnis ANZAHL : BESCHREIBUNG : BETRAG jetzt
        // ca. 14 % : 58 % : 28 % (erster Versuch mit 8 %/22 % für die
        // äußeren Spalten war zu extrem – ANZAHL/BETRAG hier wieder etwas
        // großzügiger, BESCHREIBUNG bleibt trotzdem klar die breiteste
        // Spalte). BESCHREIBUNG ergibt sich weiterhin als Rest
        // (`contentWidth - column1 - column3`, siehe `invoiceTable`
        // unten) statt als eigene Konstante, damit die drei Breiten immer
        // exakt `contentWidth` ergeben.
        static let column1Fraction: CGFloat = 0.14
        static let column3Fraction: CGFloat = 0.28
        static let minTableHeight: CGFloat = 220
        // NEU: Der Inhaltsbereich ist durch `.frame(width: 640)` +
        // `.padding(40)` (siehe `InvoiceDetailView.body` bzw.
        // `InvoicePDFExporter`) ohnehin fest auf 640 - 2*40 = 560pt
        // begrenzt. Damit lässt sich die Breite für die Spaltenaufteilung
        // der Tabelle als Konstante angeben, statt sie per
        // `GeometryReader` zur Laufzeit zu messen – `GeometryReader`
        // würde nämlich NICHT automatisch mit dem Inhalt mitwachsen
        // (Zeilen könnten bei vielen Positionen abgeschnitten werden),
        // was der Anforderung "Tabelle soll mitwachsen" widersprechen würde.
        static let contentWidth: CGFloat = 560
        // NEU: Gesamtbreite der Papier-Ansicht (Inhalt + Padding beidseitig),
        // zentral hier definiert, damit `InvoiceDetailView` (Bildschirm)
        // und `InvoicePDFExporter` (PDF) exakt dieselbe Breite verwenden.
        static let paperWidth: CGFloat = 640
        static let paperPadding: CGFloat = 40
    }

    // GEÄNDERT (auf Wunsch, zurückgesetzt): Der Rechnungssteller kam
    // versehentlich fest codiert hierher (Name + Adresse einer konkreten
    // Person), statt wie vorgesehen aus den Einstellungen
    // (`ProjectManager.invoiceIssuerProfile`, siehe SettingsView) zu
    // stammen. Zurückgebaut: `invoice.issuerName`/`issuerAddress` sind
    // genau der Snapshot, den `ProjectManager.createInvoice` beim
    // Erstellen der Rechnung aus dem damals aktuellen
    // `InvoiceIssuerProfile` übernommen hat (siehe Invoice.swift,
    // Typ-Kommentar) – exakt wie beim Empfänger (`invoice.recipientName`/
    // `recipientAddress` direkt darunter), keine fest codierten Werte
    // mehr an dieser Stelle.

    private func formattedDate(_ date: Date) -> String {
        Self.dateFormatter.string(from: date)
    }

    private func formattedAmount(_ amount: Double) -> String {
        Self.currencyFormatter.string(from: NSNumber(value: amount)) ?? "0,00 €"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("RECHNUNG")
                .font(.invoiceFont(size: 24, weight: .black))
                .tracking(0.5)
                .foregroundStyle(InvoiceLayout.textPrimary)
                .padding(.bottom, 28)

            // GEÄNDERT: zwei eigenständige, oben ausgerichtete Zeilen
            // statt einer gemeinsamen linken/rechten Spalte – siehe
            // Erklärung im Typ-Kommentar oben.
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top) {
                    addressBlock(invoice.issuerName, invoice.issuerAddress, caption: "RECHNUNGSSTELLER")
                    Spacer()
                    labeledValue("DATUM", formattedDate(invoice.date))
                }
                HStack(alignment: .top) {
                    addressBlock(invoice.recipientName, invoice.recipientAddress, caption: "RECHNUNGSEMPFÄNGER")
                    Spacer()
                    labeledValue("RECHNUNGSNUMMER", invoice.number)
                }
            }
            .padding(.bottom, 50)

            Text("Für erbrachte Leistungen erlaube ich mir, folgenden Betrag in Rechnung zu stellen:")
                .font(.invoiceFont(size: 11))
                .foregroundStyle(InvoiceLayout.textPrimary)
                .padding(.bottom, 24)

            invoiceTable
                .padding(.bottom, 12)

            if let vatNote = invoice.vatNote {
                Text(vatNote)
                    .font(.invoiceFont(size: 9))
                    .foregroundStyle(InvoiceLayout.textPrimary)
                    .padding(.bottom, 50)
            }

            paymentInstructionBlock
                .padding(.bottom, 28)

            if let notes = invoice.notes, !notes.isEmpty {
                Text(notes)
                    .font(.invoiceFont(size: 11))
                    .foregroundStyle(InvoiceLayout.textSecondary)
                    .padding(.bottom, 28)
            }

            Text("Mit freundlichen Grüßen,\n\(invoice.issuerName)")
                .font(.invoiceFont(size: 11))
                .foregroundStyle(InvoiceLayout.textPrimary)
        }
    }

    @ViewBuilder
    private func addressBlock(_ name: String, _ address: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoiceLayout.labelGray)
            Text(name)
                .font(.invoiceFont(size: 12))
                .foregroundStyle(InvoiceLayout.textPrimary)
            Text(address)
                .font(.invoiceFont(size: 12))
                .foregroundStyle(InvoiceLayout.textPrimary)
        }
    }

    @ViewBuilder
    private func labeledValue(_ caption: String, _ value: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(caption)
                .font(.invoiceLabelFont(size: 9))
                .tracking(0.5)
                .foregroundStyle(InvoiceLayout.labelGray)
            Text(value)
                .font(.invoiceFont(size: 12))
                .foregroundStyle(InvoiceLayout.textPrimary)
        }
    }

    // GEÄNDERT (Docking-Bugfix Leistungsdatum, 2. Anlauf): siehe
    // ausführliche Erklärung bei `tableTopHeight`/`tableFooterHeight`
    // oben. Statt eines `Spacer(minLength: 0)` zwischen Inhalt und GESAMT
    // wird die Lücke jetzt als expliziter `Color.clear.frame(height:)`
    // eingefügt, dessen Höhe direkt aus den beiden gemessenen Höhen
    // berechnet wird (`minTableHeight - tableTopHeight - tableFooterHeight`,
    // nie negativ). Dadurch gibt es keine Restplatz-Verteilung mehr, auf
    // die sich SwiftUI "irgendwie" einigen könnte – die Lücke hat immer
    // exakt die berechnete Höhe, nicht mehr und nicht weniger.
    @ViewBuilder
    private var invoiceTable: some View {
        let column1Width = InvoiceLayout.contentWidth * InvoiceLayout.column1Fraction
        let column3Width = InvoiceLayout.contentWidth * InvoiceLayout.column3Fraction
        let column2Width = InvoiceLayout.contentWidth - column1Width - column3Width
        let gapHeight = max(0, InvoiceLayout.minTableHeight - tableTopHeight - tableFooterHeight)

        VStack(spacing: 0) {
            VStack(spacing: 0) {
                InvoiceTableRow(
                    column1: "ANZAHL", column2: "BESCHREIBUNG", column3: "BETRAG",
                    column1Width: column1Width, column2Width: column2Width, column3Width: column3Width,
                    rowKind: .header
                )

                ForEach(invoice.lineItems) { item in
                    InvoiceTableRow(
                        // GEÄNDERT (auf Wunsch): `item.amount` ist jetzt
                        // der Einzelpreis (siehe InvoiceLineItem.swift) –
                        // die BETRAG-Spalte zeigt deshalb `item.lineTotal`
                        // (Einzelpreis × Menge), damit bei z.B. Menge 2 der
                        // angezeigte Betrag auch tatsächlich verdoppelt ist.
                        column1: "\(item.quantity)x", column2: item.itemDescription, column3: formattedAmount(item.lineTotal),
                        column1Width: column1Width, column2Width: column2Width, column3Width: column3Width,
                        rowKind: .item
                    )
                }

                // GEÄNDERT (auf Wunsch): War vorher an `invoice.serviceDate
                // != nil` geknüpft – dadurch blieb die Zeile komplett
                // unsichtbar, sobald in InvoiceEditorView der Toggle
                // "Leistungsdatum abweichend" aus war (dann wird gar kein
                // `serviceDate` gespeichert, siehe dort). Jetzt IMMER
                // sichtbar: Fällt auf `invoice.date` (Rechnungsdatum)
                // zurück, wenn kein explizit abweichendes Leistungsdatum
                // gesetzt wurde – exakt wie es auch aussähe, wenn man ein
                // Leistungsdatum am selben Tag wie das Rechnungsdatum
                // ausgewählt hätte. Kein Vergleich zweier Daten mehr nötig,
                // da es so oder so keinen Unterschied macht, ob "gleich"
                // oder "gar nicht gesetzt" vorliegt – beides zeigt einfach
                // das (ggf. übernommene) Rechnungsdatum.
                let displayedServiceDate = invoice.serviceDate ?? invoice.date
                HStack(spacing: 0) {
                    Color.clear.frame(width: column1Width)
                    Text("Leistungsdatum: \(formattedDate(displayedServiceDate))")
                        .font(.invoiceFont(size: 8))
                        .foregroundStyle(InvoiceLayout.textPrimary)
                        .frame(width: column2Width, alignment: .center)
                        .padding(.vertical, 4)
                        .background(InvoiceLayout.bandFill)
                    Color.clear.frame(width: column3Width)
                }
            }
            // NEU: misst die tatsächliche Höhe von Kopf+Positionen(+
            // Leistungsdatum) – siehe `tableTopHeight` oben.
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: HeightPreferenceKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(HeightPreferenceKey.self) { tableTopHeight = $0 }

            // NEU: exakt berechnete Lücke statt Spacer, siehe Kommentar
            // oben am Typ.
            Color.clear.frame(height: gapHeight)

            InvoiceTableRow(
                column1: "GESAMT", column2: "", column3: formattedAmount(invoice.total),
                column1Width: column1Width, column2Width: column2Width, column3Width: column3Width,
                rowKind: .footer
            )
            // NEU: misst die tatsächliche Höhe der GESAMT-Zeile – siehe
            // `tableFooterHeight` oben.
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: HeightPreferenceKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(HeightPreferenceKey.self) { tableFooterHeight = $0 }
        }
        .background(InvoiceLayout.containerFill)
        .clipShape(RoundedRectangle(cornerRadius: InvoiceLayout.cornerRadius, style: .continuous))
    }

    // GEÄNDERT: War vorher ein einzelner Fließtext. Jetzt zwei Absätze,
    // exakt wie in der Vorlage: Ankündigungssatz linksbündig, darunter die
    // eigentlichen Zahlungsdetails zentriert. Für Banküberweisung (in der
    // Vorlage nicht abgebildet) analog als zentrierter, mehrzeiliger Block.
    @ViewBuilder
    private var paymentInstructionBlock: some View {
        let amount = formattedAmount(invoice.total)
        VStack(spacing: 22) {
            switch invoice.paymentDetails.type {
            case .payPal:
                Text("Bitte überweise den Gesamtbetrag von \(amount) innerhalb von \(invoice.dueInDays) Tagen per PayPal.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("PayPal-Adresse: \(invoice.paymentDetails.payPalAddress ?? "")")
                    .frame(maxWidth: .infinity, alignment: .center)
            case .bankTransfer:
                Text("Bitte überweise den Gesamtbetrag von \(amount) innerhalb von \(invoice.dueInDays) Tagen per Banküberweisung.")
                    .frame(maxWidth: .infinity, alignment: .leading)
                VStack(spacing: 2) {
                    Text("Kontoinhaber: \(invoice.paymentDetails.accountHolder ?? "")")
                    Text("IBAN: \(invoice.paymentDetails.iban ?? "")")
                    Text("BIC: \(invoice.paymentDetails.bic ?? "")")
                    Text("Bank: \(invoice.paymentDetails.bankName ?? "")")
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .font(.invoiceFont(size: 11))
        .foregroundStyle(InvoiceLayout.textPrimary)
    }
}

/// NEU (Rechnungs-Layout Redesign): Eine einzelne Zeile der
/// Positionstabelle – Kopfzeile, Positionszeile oder Fußzeile (GESAMT)
/// verwenden alle exakt dasselbe 3-Spalten-Raster mit zentriertem Inhalt
/// je Zelle, siehe Analyse der Vorlage im Chat (auch die Fußzeile ist
/// dort keine eigene Sonderform, sondern dieselbe Zeilenvorlage mit
/// "GESAMT" statt Anzahl und leerer Beschreibungs-Spalte).
private struct InvoiceTableRow: View {
    // NEU: Ersetzt das vorherige einzelne `isCaption`-Flag pro ZEILE –
    // in der Fußzeile ist nämlich nur "GESAMT" (Spalte 1) im
    // Label-Stil (Integral CF, grau, 9pt), die Summe (Spalte 3) dagegen
    // im ganz normalen Betrags-Stil (Montserrat, schwarz, 10pt), exakt wie
    // in der Vorlage ausgemessen. Der Stil wird deshalb jetzt pro Zelle
    // anhand von `rowKind` + Spaltenindex bestimmt (siehe `isLabelCell`).
    enum RowKind {
        case header, item, footer
    }

    let column1: String
    let column2: String
    let column3: String
    let column1Width: CGFloat
    let column2Width: CGFloat
    let column3Width: CGFloat
    var rowKind: RowKind = .item

    var body: some View {
        HStack(spacing: 0) {
            cell(column1, width: column1Width, isLabelCell: isLabelCell(columnIndex: 0))
            cell(column2, width: column2Width, isLabelCell: isLabelCell(columnIndex: 1))
            cell(column3, width: column3Width, isLabelCell: isLabelCell(columnIndex: 2))
        }
        .padding(.vertical, rowKind == .header ? 8 : 5)
        .background(Color(red: 222 / 255, green: 223 / 255, blue: 224 / 255)) // #DEDFE0
    }

    private func isLabelCell(columnIndex: Int) -> Bool {
        switch rowKind {
        case .header:
            return true
        case .footer:
            return columnIndex == 0 // nur "GESAMT" ist Label-Stil, die Summe nicht
        case .item:
            return false
        }
    }

    @ViewBuilder
    private func cell(_ text: String, width: CGFloat, isLabelCell: Bool) -> some View {
        Group {
            if isLabelCell {
                Text(text)
                    .font(.invoiceLabelFont(size: 9))
                    .tracking(0.5)
                    .foregroundStyle(Color(red: 172 / 255, green: 166 / 255, blue: 173 / 255)) // #ACA6AD
            } else {
                Text(text)
                    .font(.invoiceFont(size: 10))
                    // NEU (Dark-Mode-Fix): war implizit `.primary` (im Dark
                    // Mode weiß statt schwarz) – siehe Kommentar bei
                    // `InvoicePaperView.InvoiceLayout.textPrimary`.
                    .foregroundStyle(Color(red: 0, green: 0, blue: 0))
            }
        }
        .frame(width: width, alignment: .center)
    }
}

/// GEÄNDERT (Rechnungs-Layout Redesign / PDF-Export): Wird in
/// `ContentView`s `detail:`-Spalte gerendert, wenn `selectedItem` ein
/// `.invoice` ist (statt `ProjectDetailView`). Kümmert sich nur noch um
/// das Bildschirm-Chrome (ScrollView, Karte mit Schatten, Toolbar,
/// Löschen-Alert, Kontextmenü) – der eigentliche Rechnungsinhalt kommt
/// jetzt aus der wiederverwendbaren `InvoicePaperView` (siehe dort),
/// exakt derselben Ansicht, die auch für den PDF-Export gerendert wird.
///
/// NEU: Rechtsklick auf die Rechnung öffnet ein Kontextmenü mit "Als PDF
/// exportieren...", das über `InvoicePDFExporter` einen NSSavePanel zeigt
/// und die Rechnung an den gewählten Ort als PDF schreibt (siehe dort).
/// Derselbe Menüpunkt existiert zusätzlich per Rechtsklick direkt in der
/// Rechnungs-Zeile der Projektliste (siehe `ProjectListView.invoiceRow`).
struct InvoiceDetailView: View {
    @Environment(ProjectManager.self) private var projectManager

    let client: Client
    let invoice: Invoice

    @State private var showingDeleteAlert = false

    var body: some View {
        ScrollView {
            InvoicePaperView(invoice: invoice)
                .padding(InvoicePaperView.InvoiceLayout.paperPadding)
                .frame(maxWidth: InvoicePaperView.InvoiceLayout.paperWidth)
                .background(InvoicePaperView.InvoiceLayout.paperBackground)
                .cornerRadius(8)
                .shadow(radius: 4)
                // NEU (2026-09-30): Die angezeigte Rechnung lässt sich direkt
                // als PDF herausziehen – in Mail (wird zum Anhang), in den
                // Finder (wird zur Datei) oder in ein anderes Programm.
                //
                // `claimsMousePress: true`, weil das Papier KEINE eigene
                // Geste hat: Ohne das würde der Mausdruck an AppKit
                // durchfallen und der Drag-Beobachter sähe die Bewegung nie
                // (siehe `Services/FileDragArea.swift`).
                .invoicePDFDrag(invoice, claimsMousePress: true)
                // NEU: Kontextmenü zum PDF-Export, siehe Typ-Kommentar oben.
                .contextMenu {
                    Button("Als PDF exportieren...") {
                        InvoicePDFExporter.exportWithSavePanel(invoice: invoice)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(24)
        }
        .navigationTitle("Rechnung \(invoice.number)")
        .toolbar {
            // NEU: "Als PDF exportieren..." jetzt zusätzlich als eigener
            // Toolbar-Button neben "Rechnung löschen...", nicht mehr nur
            // per Rechtsklick-Kontextmenü erreichbar. Ruft dieselbe
            // `InvoicePDFExporter`-Logik auf wie das Kontextmenü oben und
            // die Projektliste (siehe ProjectListView.invoiceRow).
            ToolbarItem(placement: .primaryAction) {
                Button("Als PDF exportieren...") {
                    InvoicePDFExporter.exportWithSavePanel(invoice: invoice)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Rechnung löschen...", role: .destructive) {
                    showingDeleteAlert = true
                }
            }
        }
        .alert("Rechnung wirklich löschen?", isPresented: $showingDeleteAlert) {
            Button("Abbrechen", role: .cancel) {}
            Button("Löschen", role: .destructive) {
                projectManager.deleteInvoice(invoice: invoice, in: client)
            }
        } message: {
            Text("Dieser Vorgang kann nicht rückgängig gemacht werden.")
        }
    }
}

/// NEU (PDF-Export): Rendert eine `Invoice` als PDF-Datei – entweder
/// direkt an eine übergebene `URL` (`export(invoice:to:)`) oder komplett
/// eigenständig inklusive Speicherort-Auswahl durch den Nutzer
/// (`exportWithSavePanel(invoice:)`, das ist die Variante, die von den
/// Kontextmenüs in `InvoiceDetailView` und `ProjectListView` aufgerufen
/// wird).
///
/// Nutzt `ImageRenderer` (macOS 13+), um `InvoicePaperView` – dieselbe
/// SwiftUI-Ansicht, die auch auf dem Bildschirm gezeigt wird, mit
/// identischer fester Breite von `InvoiceLayout.paperWidth` – direkt in
/// einen PDF-Grafikkontext (`CGContext`) zu zeichnen, statt den
/// Bildschirminhalt zu rastern. Dadurch bleibt der Text im PDF scharf/
/// vektoriell statt als Bitmap, und Bildschirmdarstellung sowie
/// PDF-Export können nie auseinanderlaufen.
@MainActor
enum InvoicePDFExporter {
    /// Zeigt einen `NSSavePanel` zur Auswahl des Speicherorts und schreibt
    /// die Rechnung anschließend dorthin. Macht nichts, wenn der Nutzer
    /// den Panel abbricht.
    static func exportWithSavePanel(invoice: Invoice) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Rechnung \(invoice.number)"
        panel.message = "Rechnung als PDF exportieren"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        export(invoice: invoice, to: url)
    }

    /// Rendert die Rechnung direkt an die übergebene `URL` als PDF.
    static func export(invoice: Invoice, to url: URL) {
        // NEU: Feste Breite statt `maxWidth` – `ImageRenderer` braucht
        // eine konkrete Größe zum Rendern. Die Höhe ergibt sich
        // automatisch aus dem Inhalt (unterschiedlich viele Positionen /
        // Notizen -> unterschiedlich lange Seite), exakt wie am
        // Bildschirm in der ScrollView.
        let content = InvoicePaperView(invoice: invoice)
            .padding(InvoicePaperView.InvoiceLayout.paperPadding)
            .frame(width: InvoicePaperView.InvoiceLayout.paperWidth)
            .background(InvoicePaperView.InvoiceLayout.paperBackground)

        let renderer = ImageRenderer(content: content)
        renderer.render { size, renderClosure in
            var mediaBox = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(url: url as CFURL),
                  let pdfContext = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
                print("⚠️ Fehler beim Erstellen des PDF-Kontexts für \(url.path)")
                return
            }
            pdfContext.beginPDFPage(nil)
            renderClosure(pdfContext)
            pdfContext.endPDFPage()
            pdfContext.closePDF()
        }
    }
}
