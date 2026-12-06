import Foundation

// MARK: - Bausteine

/// NEU (Dashboard): Eine Rechnung samt ihrem Kunden – so kann das
/// Dashboard eine Zeile anzeigen und beim Anklicken direkt zum richtigen
/// Kunden springen.
struct DashboardInvoice: Identifiable {
    let invoice: Invoice
    let clientId: UUID
    let clientName: String

    var id: UUID { invoice.id }
}

/// NEU (Dashboard): Ein Projekt samt seinem Kunden (siehe `DashboardInvoice`).
struct DashboardProject: Identifiable {
    let project: Project
    let clientId: UUID
    let clientName: String

    var id: UUID { project.id }
}

/// NEU (Dashboard): Der stärkste Monat einer Währung – bewusst ein eigener
/// kleiner Typ statt eines Tupels, damit er sich sauber als optionaler Wert
/// in einer View halten lässt.
struct DashboardMonthHighlight: Equatable {
    let month: Int          // 1...12
    let value: Double
}

// MARK: - Snapshot

/// NEU (Dashboard): ALLE Kennzahlen, die das Dashboard anzeigt – berechnet
/// in EINEM Durchlauf über die Daten und danach ein reiner Wert.
///
/// Warum als eigener Typ und nicht als `computed properties` in der View:
/// Das Dashboard zeigt über ein Dutzend Zahlen, die alle über alle Kunden,
/// Projekte, Rechnungen und Einträge laufen. Als einzelne computed
/// properties würde bei jedem Zugriff – und bei jeder einzelnen Zahl im
/// Body – die komplette Datenmenge erneut durchlaufen. Hier passiert das
/// genau EINMAL pro Body-Auswertung.
///
/// WICHTIG (Währungstrennung): Jede Summe steckt in einem `EarningsSummary`,
/// also getrennt nach Euro und US-Dollar. Es gibt hier bewusst kein Feld
/// "Gesamtumsatz" – ein solches ließe sich nur mit einem Wechselkurs
/// bilden, den die App nicht kennt (siehe MoneyEntry.swift).
struct DashboardSnapshot {

    // MARK: Kennzahlen

    var clientCount = 0
    var clientsWithActiveProject = 0
    var projectCount = 0
    var activeProjectCount = 0
    /// Alle Assets, Ordnerinhalte EINGESCHLOSSEN (rekursiv gezählt) –
    /// `Project.assets` selbst enthält nur die oberste Ebene.
    var assetCount = 0
    var folderCount = 0
    var invoiceCount = 0
    var moneyEntryCount = 0
    /// Gesamte getrackte Projektzeit über ALLE Projekte und Kunden.
    var trackedSeconds: TimeInterval = 0
    /// NEU (Wunsch 2026-10-06): Getrackte Zeit des HEUTIGEN Kalendertages,
    /// über alle Projekte und Kunden zusammen – die Kachel „Heutige
    /// Arbeitszeit“ (siehe `DashboardView.kpiGrid`).
    var todayTrackedSeconds: TimeInterval = 0

    // MARK: Einnahmen (immer nach Währung getrennt)

    var allTime = EarningsSummary()
    var thisYear = EarningsSummary()
    var previousYear = EarningsSummary()
    /// Nur der laufende Monat – Euro und Dollar getrennt.
    var thisMonthEuro: Double = 0
    var thisMonthUSD: Double = 0
    /// Januar…Dezember des laufenden Jahres (Index 0 = Januar).
    var monthlyThisYear: [EarningsSummary] = Array(repeating: EarningsSummary(), count: 12)
    var averageInvoiceEuro: Double = 0
    var bestMonthEuroInYear: DashboardMonthHighlight?
    var bestMonthUSDInYear: DashboardMonthHighlight?

    // MARK: Listen

    var recentInvoices: [DashboardInvoice] = []
    var activeProjects: [DashboardProject] = []

    // MARK: Berechnung

    /// Der Jahrgang, auf den sich alle "dieses Jahr"-Werte beziehen.
    var year: Int = 0

    init(clients: [Client], now: Date = Date(), calendar: Calendar = .current) {
        year = calendar.component(.year, from: now)
        let month = calendar.component(.month, from: now)
        // Das Tagesfenster für die heutige Arbeitszeit, EINMAL berechnet:
        // Es ist für alle Projekte dasselbe, eine Berechnung pro Projekt wäre
        // bei jedem Dashboard-Aufbau unnötige Arbeit.
        let dayStart = calendar.startOfDay(for: now)

        clientCount = clients.count

        var invoicesSorted: [DashboardInvoice] = []
        var projectsSorted: [DashboardProject] = []

        // Ein einziger Durchlauf über alles. Die Listen werden dabei
        // gleich mitgesammelt, statt die Daten danach noch einmal zu
        // durchlaufen.
        for client in clients {
            var hasActive = false

            for project in client.projects {
                projectCount += 1
                if project.effectiveIsActive {
                    activeProjectCount += 1
                    hasActive = true
                }
                trackedSeconds += project.timerTotalDuration
                todayTrackedSeconds += Self.trackedSecondsToday(
                    in: project.timerSets,
                    runningSince: project.timerRunningSince,
                    from: dayStart,
                    to: now)

                let counts = Self.assetCounts(in: project.assets)
                assetCount += counts.assets
                folderCount += counts.folders

                projectsSorted.append(
                    DashboardProject(project: project, clientId: client.id, clientName: client.name)
                )
            }

            if hasActive { clientsWithActiveProject += 1 }

            for invoice in client.invoices {
                invoiceCount += 1
                allTime.add(invoiceTotal: invoice.total)

                let invoiceYear = calendar.component(.year, from: invoice.date)
                let invoiceMonth = calendar.component(.month, from: invoice.date)

                if invoiceYear == year {
                    thisYear.add(invoiceTotal: invoice.total)
                    monthlyThisYear[invoiceMonth - 1].add(invoiceTotal: invoice.total)
                    if invoiceMonth == month { thisMonthEuro += invoice.total }
                } else if invoiceYear == year - 1 {
                    previousYear.add(invoiceTotal: invoice.total)
                }

                invoicesSorted.append(
                    DashboardInvoice(invoice: invoice, clientId: client.id, clientName: client.name)
                )
            }

            for entry in client.moneyEntries {
                moneyEntryCount += 1
                allTime.add(entry)

                let entryYear = calendar.component(.year, from: entry.date)
                let entryMonth = calendar.component(.month, from: entry.date)

                if entryYear == year {
                    thisYear.add(entry)
                    monthlyThisYear[entryMonth - 1].add(entry)
                    if entryMonth == month {
                        // Währung des Eintrags bestimmt den Topf – siehe
                        // `EarningsSummary.add(_:)`.
                        switch entry.currency {
                        case .euro: thisMonthEuro += entry.amount
                        case .usDollar: thisMonthUSD += entry.amount
                        }
                    }
                } else if entryYear == year - 1 {
                    previousYear.add(entry)
                }
            }
        }

        if invoiceCount > 0 {
            averageInvoiceEuro = allTime.invoiceEuro / Double(invoiceCount)
        }

        // Stärkster Monat – für JEDE Währung getrennt (siehe oben).
        for index in 0..<12 {
            let summary = monthlyThisYear[index]

            if summary.invoiceEuro + summary.cashEuro > 0 {
                let value = summary.euro
                if value > (bestMonthEuroInYear?.value ?? 0) {
                    bestMonthEuroInYear = DashboardMonthHighlight(month: index + 1, value: value)
                }
            }

            if summary.fiverrUSD > 0 {
                let value = summary.fiverrUSD
                if value > (bestMonthUSDInYear?.value ?? 0) {
                    bestMonthUSDInYear = DashboardMonthHighlight(month: index + 1, value: value)
                }
            }
        }

        recentInvoices = invoicesSorted
            .sorted { $0.invoice.date > $1.invoice.date }
            .prefix(5)
            .map { $0 }

        activeProjects = projectsSorted
            .filter { $0.project.effectiveIsActive }
            .sorted { $0.project.effectiveDate > $1.project.effectiveDate }
            .prefix(5)
            .map { $0 }
    }

    /// NEU (Wunsch 2026-10-06): Der Anteil EINES Projekts am heutigen Tag.
    ///
    /// ⚠️ NICHT einfach die Sets von heute aufsummieren
    /// (`sets.filter { heute }.summe`): Ein Set ist die Spanne zwischen zwei
    /// Klicks auf Start und Pause und kann über Mitternacht reichen (Timer
    /// läuft, Rechner bleibt über Nacht an). Ein solches Set gehört nur mit
    /// dem Teil zu „heute“, der auch heute gelaufen ist – deshalb wird jede
    /// Spanne auf das Tagesfenster GESCHNITTEN.
    ///
    /// Obere Grenze ist `now` und nicht das Tagesende: Ein Set mit einem
    /// Endzeitpunkt in der Zukunft (Uhrumstellung, von Hand korrigierte Zeit)
    /// darf heute keine Zeit gutschreiben, die noch gar nicht vergangen ist.
    private static func trackedSecondsToday(
        in sets: [ProjectTimerSet],
        runningSince: Date?,
        from dayStart: Date,
        to now: Date
    ) -> TimeInterval {
        var seconds: TimeInterval = 0
        for set in sets {
            seconds += overlap(from: set.start, to: set.end, dayStart: dayStart, dayEnd: now)
        }
        // Ein GERADE laufendes Set steckt noch NICHT in `sets` – es wird erst
        // beim Pausieren zu einem fertigen `ProjectTimerSet` (siehe
        // ProjectTimerSet.swift). Hier also separat, sonst zählte der gerade
        // laufende Timer heute nicht mit.
        if let runningSince {
            seconds += overlap(from: runningSince, to: now, dayStart: dayStart, dayEnd: now)
        }
        return seconds
    }

    /// Länge des Überschneidungsbereichs zweier Zeitfenster.
    private static func overlap(from start: Date, to end: Date, dayStart: Date, dayEnd: Date) -> TimeInterval {
        let lower = max(start, dayStart)
        let upper = min(end, dayEnd)
        guard upper > lower else { return 0 }
        return upper.timeIntervalSince(lower)
    }

    /// Zählt Dateien UND Ordner rekursiv – `Project.assets` enthält nur
    /// die oberste Ebene, Ordnerinhalte stecken in `children`.
    private static func assetCounts(in assets: [ProjectAsset]) -> (assets: Int, folders: Int) {
        var assetsCount = 0
        var foldersCount = 0
        // Expliziter Stapel statt Rekursion – Assets können in tief
        // verschachtelten Ordnern liegen, und dieser Code läuft bei jedem
        // Dashboard-Aufbau.
        var stack = assets
        while let asset = stack.popLast() {
            assetsCount += 1
            if asset.type == .folder { foldersCount += 1 }
            if let children = asset.children { stack.append(contentsOf: children) }
        }
        return (assetsCount, foldersCount)
    }
}

// MARK: - Hilfsformatierung

extension TimeInterval {
    /// NEU: "12 h 34 m" bzw. "45 m" – für die getrackte Projektzeit im
    /// Dashboard.
    var dashboardDuration: String {
        let totalMinutes = Int((self / 60).rounded())
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours == 0 { return "\(minutes) m" }
        if minutes == 0 { return "\(hours) h" }
        return "\(hours) h \(minutes) m"
    }
}
