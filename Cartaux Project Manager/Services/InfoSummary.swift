//
//  InfoSummary.swift
//  Cartaux Project Manager
//
//  NEU 2026-09-30: Die Zahlen hinter Projekt, Rechnung und Kunde – für den
//  Info-Modus (⌘I).
//

import AppKit
import Foundation
import Observation

// MARK: - Der Inhalt des Panels

/// Eine Zeile im Info-Panel: links die Bezeichnung, rechts der Wert.
///
/// `Equatable` wird von `InfoSummary` geerbt: Der Controller vergleicht die
/// neue mit der alten Zusammenfassung, um bei jedem Mausschritt unnötiges
/// Neuzeichnen zu vermeiden.
struct InfoSummaryRow: Identifiable, Equatable {
    let label: String
    var value: InfoSummaryValue = .text("")
    /// Kleines Symbol vor der Bezeichnung (optional).
    var symbol: String? = nil
    /// Ob der Wert hervorgehoben werden soll (z. B. Einnahmen).
    var emphasis: Bool = false

    /// Die Bezeichnung ist innerhalb EINER Zusammenfassung eindeutig – sie
    /// taugt deshalb als Identität, ganz ohne eigene UUID.
    var id: String { label }
}

/// Der Wert einer Zeile.
///
/// ⚠️ WARUM ALS FALLUNTERSCHEIDUNG: Dateigrößen stehen nicht im Datenmodell –
/// sie müssen erst von der Festplatte gelesen werden. Das passiert im
/// Hintergrund, deshalb steht hier nur der SCHLÜSSEL, unter dem das Ergebnis
/// liegt; das Panel holt es beim Zeichnen ab und zeigt so lange „wird
/// ermittelt …“. Würde der Wert hier fest hineingerechnet, müsste das Panel
/// bei jedem Eintreffen neu gebaut werden.
enum InfoSummaryValue: Equatable {
    case text(String)
    case folderStats(key: String, pick: FolderStatsPick)
}

enum FolderStatsPick: Equatable {
    case totalSize
    case fileCount
    case folderCount
    case largestFile
}

/// Eine Zusammenfassung für das Panel – für alles, was KEIN Asset ist.
///
/// GEÄNDERT (2026-09-30, Design-Überarbeitung): Statt EINER Liste gibt es
/// jetzt eine Rangfolge aus drei Ebenen.
///
/// ⚠️ WARUM ÜBERHAUPT UMGESTELLT: Eine Liste behandelt alle Angaben gleich –
/// man muss sie lesen, um zu wissen, was wichtig ist. Hier steht die eine
/// Zahl, um die es geht, groß oben (Größe beim Projekt, Betrag bei der
/// Rechnung, Verdienst beim Kunden), darunter vier gleich große Kacheln mit
/// dem, was man beim Überfliegen braucht, und erst ganz unten der Rest.
/// Es geht dabei NICHTS verloren – nur die Reihenfolge und das Gewicht
/// ändern sich.
struct InfoSummary: Equatable {
    var title: String
    var subtitle: String?
    var symbol: String
    /// Die eine große Zahl. Darf fehlen.
    var hero: InfoSummaryHero?
    /// Kurzangaben als Kacheln (in Reihen zu je bis zu drei).
    var chips: [InfoSummaryChip] = []
    /// Der Rest, nach Bedeutung gruppiert.
    var groups: [InfoSummaryGroup] = []
}

/// Die Hauptzahl: groß, mit Einheit und Bezeichnung.
struct InfoSummaryHero: Equatable {
    var value: InfoSummaryValue
    var caption: String
    /// Kleines Symbol, das als Wasserzeichen hinter der Zahl steht.
    var symbol: String? = nil
    /// Ob die Zahl in der Akzentfarbe steht (Geld).
    var emphasis: Bool = false
}

/// Eine Kurzangabe als Kachel.
struct InfoSummaryChip: Equatable, Identifiable {
    var symbol: String
    var value: InfoSummaryValue
    /// Kleine Bezeichnung unter dem Wert.
    var caption: String? = nil
    var emphasis: Bool = false

    var id: String { symbol + "|" + (caption ?? "") }
}

/// Eine Gruppe von Angaben unter einer kleinen Überschrift.
struct InfoSummaryGroup: Equatable, Identifiable {
    var title: String? = nil
    var rows: [InfoSummaryRow]

    var id: String { title ?? "ohne" }
}

// MARK: - Dateigrößen im Hintergrund

/// Das Ergebnis einer Ordner-Messung.
struct FolderStats: Equatable {
    var totalBytes: Int64 = 0
    var fileCount: Int = 0
    var folderCount: Int = 0
    var largestFileName: String?
    var largestFileBytes: Int64 = 0
}

/// Misst Ordner im HINTERGRUND und merkt sich die Ergebnisse.
///
/// ⚠️ WARUM NICHT SOFORT: Ein Hover muss sofort etwas zeigen. Ein Projekt
/// mit einigen tausend Dateien zu messen dauert je nach Laufwerk deutlich
/// länger als ein Bild – auf der Hauptseite würde das die Oberfläche
/// sichtbar hängen lassen. Deshalb: Das Panel zeigt zuerst „wird ermittelt
/// …“, und sobald das Ergebnis da ist, zeichnet es sich einmal neu.
///
/// Die Ergebnisse werden eine Weile behalten (`lifetime`). Ein veralteter
/// Wert wird dabei WEITER ANGEZEIGT, während im Hintergrund neu gemessen
/// wird – so springt die Anzeige nie auf „wird ermittelt“ zurück.
@MainActor
@Observable
final class FolderSizeProbe {

    static let shared = FolderSizeProbe()

    /// Zählt hoch, sobald ein neues Ergebnis vorliegt. Das Panel liest diese
    /// Zahl, damit es sich dann neu zeichnet.
    private(set) var revision = 0

    @ObservationIgnored private var results: [String: FolderStats] = [:]
    @ObservationIgnored private var computedAt: [String: Date] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []

    /// Wie lange ein Messergebnis als frisch gilt.
    private static let lifetime: TimeInterval = 5 * 60

    private init() {}

    func stats(for key: String) -> FolderStats? { results[key] }

    /// Stößt die Messung an, wenn sie nötig ist (noch nie gemessen oder zu
    /// alt). Mehrfache Aufrufe für denselben Schlüssel sind unschädlich.
    func request(key: String, urls: [URL]) {
        if let computedAt = computedAt[key], Date().timeIntervalSince(computedAt) < Self.lifetime {
            return
        }
        guard !inFlight.contains(key) else { return }
        inFlight.insert(key)

        let overallURL = BookmarkService.shared.overallFolderURL
        Task.detached(priority: .utility) {
            let stats = Self.measure(urls: urls, overallURL: overallURL)
            await MainActor.run {
                self.results[key] = stats
                self.computedAt[key] = Date()
                self.inFlight.remove(key)
                self.revision &+= 1
            }
        }
    }

    /// Die eigentliche Messung – läuft abseits der Hauptseite.
    private nonisolated static func measure(urls: [URL], overallURL: URL?) -> FolderStats {
        let fileManager = FileManager.default
        let access = overallURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { overallURL?.stopAccessingSecurityScopedResource() } }

        var stats = FolderStats()
        for url in urls {
            // Eine Datei kann fehlen (aus dem Projektordner gelöscht, ohne
            // dass die Datenbank es weiß) – dann wird sie einfach nicht
            // mitgezählt, statt die ganze Messung scheitern zu lassen.
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]) else { continue }
            if values.isDirectory == true {
                stats.folderCount += 1
                continue
            }
            let bytes = Int64(values.fileSize ?? 0)
            stats.fileCount += 1
            stats.totalBytes += bytes
            if bytes > stats.largestFileBytes {
                stats.largestFileBytes = bytes
                stats.largestFileName = url.lastPathComponent
            }
        }
        return stats
    }
}

// MARK: - Die Zusammenfassungen

/// Baut die Zusammenfassungen. Reine Rechnung aus dem Datenmodell – keine
/// View, kein Zustand. Größen kommen aus `FolderSizeProbe` (siehe dort).
enum InfoSummaryBuilder {

    // MARK: Projekt

    /// ⚠️ WARUM DER KUNDENNAME UND NICHT DER GANZE KUNDE: Die Datei-URL eines
    /// Assets entsteht erst aus `OverallFolder/<Kunde>/<Projekt>/<Dateiname>`
    /// – ohne Kundennamen lässt sich keine Größe messen. Alles andere kommt
    /// aus dem Projekt selbst.
    static func project(_ project: Project, clientName: String) -> InfoSummary {
        let projectName = project.name

        // Assets rekursiv zählen – `project.assets` ist nur die oberste
        // Ebene, Ordnerinhalte stecken in `children` (gleiche Schleife wie in
        // `DashboardSnapshot`).
        var fileCount = 0
        var folderCount = 0
        var fileURLs: [URL] = []
        var stack = project.assets
        while let asset = stack.popLast() {
            if asset.type == .folder {
                folderCount += 1
            } else if let url = FileSystemService.shared.assetURL(
                for: asset, clientName: clientName, projectName: projectName
            ) {
                fileCount += 1
                fileURLs.append(url)
            }
            if let children = asset.children { stack.append(contentsOf: children) }
        }

        let sizeKey = "project:\(project.id.uuidString)"
        FolderSizeProbe.shared.request(key: sizeKey, urls: fileURLs)

        // AUFBAU (2026-09-30, Design-Überarbeitung): Die Gesamtgröße steht
        // groß oben – sie beantwortet beim Überfliegen die eigentliche Frage
        // („wie viel ist das?"). Daneben die Stückzahlen und der Zustand,
        // und ganz unten der Rest.
        return InfoSummary(
            title: projectName,
            subtitle: "Projekt",
            symbol: "folder.badge.gearshape",
            hero: InfoSummaryHero(
                value: .folderStats(key: sizeKey, pick: .totalSize),
                caption: "Gesamtgröße",
                symbol: "internaldrive"
            ),
            chips: [
                InfoSummaryChip(
                    symbol: "doc",
                    value: .folderStats(key: sizeKey, pick: .fileCount),
                    caption: "Dateien"
                ),
                InfoSummaryChip(
                    symbol: "folder",
                    value: .text(folderCount == 0 ? "keine" : "\(folderCount)"),
                    caption: "Ordner"
                ),
                InfoSummaryChip(
                    symbol: "timer",
                    value: .text(project.timerTotalDuration > 0
                        ? durationString(project.timerTotalDuration)
                        : "—"),
                    caption: project.timerTotalDuration > 0 ? "Timer" : "noch nicht gelaufen"
                ),
                InfoSummaryChip(
                    symbol: project.effectiveIsActive ? "checkmark.circle" : "pause.circle",
                    value: .text(project.effectiveIsActive ? "aktiv" : "inaktiv"),
                    caption: "Status"
                ),
            ],
            groups: [
                InfoSummaryGroup(title: "Inhalt", rows: [
                    InfoSummaryRow(
                        label: "Größte Datei",
                        value: .folderStats(key: sizeKey, pick: .largestFile),
                        symbol: "arrow.up.doc"
                    ),
                ]),
                InfoSummaryGroup(title: "Zeit", rows: project.projectDate != nil ? [
                    InfoSummaryRow(
                        label: "Angelegt",
                        value: .text("\(dayString(project.effectiveDate)) (\(relativeString(project.effectiveDate)))"),
                        symbol: "calendar"
                    ),
                ] : []),
            ]
        )
    }

    // MARK: Rechnung

    static func invoice(_ invoice: Invoice) -> InfoSummary {
        // AUFBAU (2026-09-30, Design-Überarbeitung): Der Betrag ist die
        // Hauptzahl; Fälligkeit, Datum, Umfang und Zahlungsart stehen als
        // Kacheln daneben, weil man genau die beim Überfliegen braucht.
        // Leistungsdatum und Notiz – selten gebraucht, dafür lang – kommen
        // ganz nach unten.
        var groups: [InfoSummaryGroup] = []
        var detailRows: [InfoSummaryRow] = []
        if let serviceDate = invoice.serviceDate {
            detailRows.append(InfoSummaryRow(
                label: "Leistungsdatum",
                value: .text(dayString(serviceDate)),
                symbol: "hammer"
            ))
        }
        detailRows.append(InfoSummaryRow(
            label: "Empfänger",
            value: .text(invoice.recipientName),
            symbol: "person"
        ))
        groups.append(InfoSummaryGroup(title: "Details", rows: detailRows))

        if let notes = invoice.notes, !notes.isEmpty {
            groups.append(InfoSummaryGroup(title: "Notiz", rows: [
                InfoSummaryRow(label: "Notiz", value: .text(notes), symbol: "text.bubble")
            ]))
        }

        return InfoSummary(
            title: "Rechnung \(invoice.number)",
            subtitle: invoice.recipientName,
            symbol: "doc.text",
            hero: InfoSummaryHero(
                value: .text(MoneyFormatting.string(invoice.total, currency: .euro)),
                caption: "Rechnungsbetrag",
                emphasis: true
            ),
            chips: [
                InfoSummaryChip(
                    symbol: "clock",
                    value: .text(dueString(for: invoice)),
                    caption: "Fällig",
                    emphasis: true
                ),
                InfoSummaryChip(
                    symbol: "calendar",
                    value: .text(relativeString(invoice.date)),
                    caption: "Rechnung vom \(dayString(invoice.date))"
                ),
                InfoSummaryChip(
                    symbol: "list.bullet",
                    value: .text("\(invoice.lineItems.count)"),
                    caption: invoice.lineItems.count == 1 ? "Position" : "Positionen"
                ),
                InfoSummaryChip(
                    symbol: "creditcard",
                    value: .text(invoice.paymentDetails.type == .payPal ? "PayPal" : "Überweisung"),
                    caption: "Zahlungsart"
                ),
            ],
            groups: groups
        )
    }

    // MARK: Kunde

    static func client(_ client: Client) -> InfoSummary {
        // Die Währungen werden NIE vermischt – genau dafür gibt es
        // `EarningsSummary`, und dieselbe Rechnung liefert auch das
        // Dashboard.
        var earnings = EarningsSummary()
        for invoice in client.invoices {
            earnings.add(invoiceTotal: invoice.total)
        }
        for entry in client.moneyEntries {
            earnings.add(entry)
        }

        var fileCount = 0
        var fileURLs: [URL] = []
        for project in client.projects {
            var stack = project.assets
            while let asset = stack.popLast() {
                if asset.type != .folder,
                   let url = FileSystemService.shared.assetURL(
                       for: asset, clientName: client.name, projectName: project.name
                   ) {
                    fileCount += 1
                    fileURLs.append(url)
                }
                if let children = asset.children { stack.append(contentsOf: children) }
            }
        }
        let sizeKey = "client:\(client.id.uuidString)"
        FolderSizeProbe.shared.request(key: sizeKey, urls: fileURLs)

        let activeProjects = client.projects.filter(\.effectiveIsActive).count
        let sortedProjects = client.projects.sorted { $0.effectiveDate < $1.effectiveDate }
        let firstProject = sortedProjects.first
        let lastProject = sortedProjects.last
        let lastInvoice = client.invoices.max { $0.date < $1.date }

        // AUFBAU (2026-09-30, Design-Überarbeitung): Beim Kunden steht das
        // GELD oben („was hat der mir gebracht?"). Euro wird zusammengezählt –
        // Rechnungen und Barzahlungen sind dieselbe Währung, das ist also
        // keine Vermischung; Dollar bleibt getrennt daneben.
        let euroTotal = earnings.invoiceEuro + earnings.cashEuro

        var chips: [InfoSummaryChip] = []
        if earnings.cashEuro > 0 {
            chips.append(InfoSummaryChip(
                symbol: "banknote",
                value: .text(MoneyFormatting.string(earnings.cashEuro, currency: .euro)),
                caption: "Bar (EUR)",
                emphasis: true
            ))
        }
        if earnings.fiverrUSD > 0 {
            chips.append(InfoSummaryChip(
                symbol: "dollarsign.circle",
                value: .text(MoneyFormatting.string(earnings.fiverrUSD, currency: .usDollar)),
                caption: "Fiverr (USD)",
                emphasis: true
            ))
        }
        if earnings.cashUSD > 0 {
            chips.append(InfoSummaryChip(
                symbol: "dollarsign.circle",
                value: .text(MoneyFormatting.string(earnings.cashUSD, currency: .usDollar)),
                caption: "Bar (USD)",
                emphasis: true
            ))
        }
        chips.append(InfoSummaryChip(
            symbol: "square.stack.3d.up",
            value: .text(client.projects.isEmpty ? "keine" : "\(client.projects.count)"),
            caption: activeProjects > 0 ? "Projekte · \(activeProjects) aktiv" : "Projekte"
        ))
        chips.append(InfoSummaryChip(
            symbol: "doc.on.doc",
            value: .text(client.invoices.isEmpty ? "keine" : "\(client.invoices.count)"),
            caption: "Rechnungen"
        ))
        chips.append(InfoSummaryChip(
            symbol: "doc",
            value: .folderStats(key: sizeKey, pick: .fileCount),
            caption: "Dateien"
        ))

        var timeRows: [InfoSummaryRow] = []
        if let firstProject {
            timeRows.append(InfoSummaryRow(
                label: "Erstes Projekt",
                value: .text("\(dayString(firstProject.effectiveDate)) (\(relativeString(firstProject.effectiveDate)))"),
                symbol: "flag"
            ))
        }
        if let lastProject, client.projects.count > 1 {
            timeRows.append(InfoSummaryRow(
                label: "Letztes Projekt",
                value: .text(dayString(lastProject.effectiveDate)),
                symbol: "clock.arrow.circlepath"
            ))
        }
        if let lastInvoice {
            timeRows.append(InfoSummaryRow(
                label: "Letzte Rechnung",
                value: .text(dayString(lastInvoice.date)),
                symbol: "doc.badge.clock"
            ))
        }

        var scopeRows: [InfoSummaryRow] = [
            InfoSummaryRow(
                label: "Gesamtgröße",
                value: .folderStats(key: sizeKey, pick: .totalSize),
                symbol: "internaldrive"
            ),
        ]
        if !client.tags.isEmpty {
            scopeRows.append(InfoSummaryRow(
                label: "Tags",
                value: .text(client.tags.map(\.displayName).joined(separator: ", ")),
                symbol: "tag"
            ))
        }

        return InfoSummary(
            title: client.name,
            subtitle: "Kunde",
            symbol: "person.crop.circle",
            hero: InfoSummaryHero(
                value: .text(MoneyFormatting.string(euroTotal, currency: .euro)),
                caption: earnings.cashEuro > 0
                    ? "Eingenommen in Euro · Rechnungen + bar"
                    : "Eingenommen aus Rechnungen",
                emphasis: euroTotal > 0
            ),
            chips: chips,
            groups: [
                InfoSummaryGroup(title: "Zeit", rows: timeRows),
                InfoSummaryGroup(title: "Umfang", rows: scopeRows),
            ]
        )
    }

    // MARK: - Helfer

    private static func dayString(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    private static func relativeString(_ date: Date) -> String {
        relativeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .full
        return formatter
    }()

    /// „in 5 Tagen“ bzw. „seit 3 Tagen überfällig“ – die Fälligkeit ergibt
    /// sich aus Rechnungsdatum + Zahlungsziel (ein eigenes Feld dafür gibt
    /// es nicht).
    private static func dueString(for invoice: Invoice) -> String {
        let dueDate = Calendar.current.date(byAdding: .day, value: invoice.dueInDays, to: invoice.date) ?? invoice.date
        let days = Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: dueDate)
        ).day ?? 0

        switch days {
        case ..<0: return "seit \(abs(days)) Tag\(abs(days) == 1 ? "" : "en") überfällig (\(dayString(dueDate)))"
        case 0: return "heute fällig"
        default: return "in \(days) Tag\(days == 1 ? "" : "en") (\(dayString(dueDate)))"
        }
    }

    private static func durationString(_ duration: TimeInterval) -> String {
        let total = Int(duration)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours == 0 { return "\(minutes) min" }
        return "\(hours) h \(minutes) min"
    }
}
