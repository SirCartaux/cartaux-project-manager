import SwiftUI

/// NEU: Welcher Zeitraum in den GROSSEN Einnahmen-Kacheln des Dashboards
/// steht. Umgeschaltet wird das durch einen Klick auf die große Zahl selbst.
///
/// Die Wahl wird in den Benutzereinstellungen gespeichert (siehe
/// `DashboardView.earningsPeriod`) und bleibt dadurch über einen Neustart
/// der App UND über jeden Menüwechsel hinweg erhalten.
///
/// Bewusst nur ZWEI Zustände: Die Aufschlüsselung darunter zeigt ohnehin
/// "dieses Jahr" und "letztes Jahr" als eigene Zeilen – in der großen Zahl
/// wären das nur Wiederholungen.
enum DashboardEarningsPeriod: String, CaseIterable, Identifiable {
    /// Gesamtbetrag über ALLE Kunden, ohne zeitliche Einschränkung.
    case allTime
    /// Nur der laufende Kalendermonat, ebenfalls über alle Kunden.
    case thisMonth

    var id: String { rawValue }
}

/// NEU (Dashboard): Was in der Detail-Spalte steht, wenn KEIN Kunde
/// ausgewählt ist – vorher nur der Satz "Wähle einen Kunden aus".
///
/// Zeigt alles, was man ohne konkreten Kunden wissen will: wie viele
/// Kunden/Projekte/Assets es gibt, was dieses Jahr eingenommen wurde und
/// wo man zuletzt gearbeitet hat. Alle Kacheln blenden sich beim Öffnen
/// gestaffelt ein (siehe `DashboardReveal`).
///
/// WÄHRUNGSTRENNUNG (Kernanforderung des Geld-Features): Euro und
/// US-Dollar stehen hier in ZWEI getrennten Karten mit zwei getrennten
/// Monatsverläufen und haben nie eine gemeinsame Summe. Eine Umrechnung
/// fände nur mit einem Kurs statt, den die App nicht kennt (Fiverr rechnet
/// selbst um – zu einem Zeitpunkt und Kurs, die hier niemand sieht); siehe
/// `MoneyEntry.swift`.
struct DashboardView: View {

    @Environment(ProjectManager.self) private var projectManager

    /// Wird gebraucht, um aus den Listen heraus direkt in einen Kunden bzw.
    /// ein Projekt zu springen (siehe `openProject`/`openInvoice`).
    @Binding var selectedClient: Client?
    @Binding var selectedItem: ProjectListItem?

    /// Treibt die gestaffelte Einblend-Animation.
    @State private var revealed = false

    /// NEU: Welcher Zeitraum in den großen Einnahmen-Kacheln steht (siehe
    /// `DashboardEarningsPeriod`) – umgeschaltet durch einen Klick auf die
    /// große Zahl selbst.
    ///
    /// Gespeichert in den Benutzereinstellungen, deshalb bleibt die Wahl
    /// über einen Neustart UND über jeden Menüwechsel hinweg erhalten.
    /// `@AppStorage` ist hier genau richtig: Das ist eine reine
    /// Anzeigevorliebe, sie gehört nicht in die Kundendatenbank und muss
    /// nicht synchronisiert werden. Als `String` gespeichert, weil
    /// `@AppStorage` nur einfache Typen bzw. `RawRepresentable` mit
    /// String-Rohwert direkt unterstützt.
    @AppStorage("dashboardEarningsPeriod") private var earningsPeriod: DashboardEarningsPeriod = .allTime

    private static let headerDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .full
        return formatter
    }()

    /// Nur der Monatsname – für die Beschriftung der großen Zahl
    /// ("Dieser Monat (September)").
    private static let monthNameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.setLocalizedDateFormatFromTemplate("MMMM")
        return formatter
    }()

    @State private var snapshot = DashboardSnapshot(clients: [])

    var body: some View {
        let stats = snapshot

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if projectManager.clients.isEmpty {
                    emptyState
                        .dashboardReveal(revealed, index: 0)
                } else {
                    header
                        .dashboardReveal(revealed, index: 0)

                    kpiGrid(stats)
                        .dashboardReveal(revealed, index: 1)

                    earningsSection(stats)
                        .dashboardReveal(revealed, index: 2)

                    monthlySection(stats)
                        .dashboardReveal(revealed, index: 3)

                    listsSection(stats)
                        .dashboardReveal(revealed, index: 4)

                    footerNote
                        .dashboardReveal(revealed, index: 5)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 26)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle("Übersicht")
        .task(id: projectManager.dataRevision) {
            // Refresh only on model changes and on minute boundaries (running timers/date rollover).
            while !Task.isCancelled {
                snapshot = DashboardSnapshot(clients: projectManager.clients)
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .task {
            // Erst unsichtbar aufbauen, dann in einem eigenen Durchlauf
            // einblenden – sonst würde SwiftUI den Startwert nie als
            // Änderung sehen und es gäbe keine Animation.
            revealed = false
            await Task.yield()
            revealed = true
        }
    }

    // MARK: - Kopf

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Übersicht")
                .font(.appFont(size: 26, weight: .bold))
            Text(Self.headerDateFormatter.string(from: Date()))
                .font(.appFont(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Noch keine Kunden")
                .font(.appFont(size: 22, weight: .bold))
            Text("Lege links in der Seitenleiste deinen ersten Kunden an (⌘C). Sobald es Projekte und Einnahmen gibt, erscheint hier die Übersicht.")
                .font(.appFont(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: 520, alignment: .leading)
        .dashboardCard()
    }

    // MARK: - Kennzahlen

    private func kpiGrid(_ stats: DashboardSnapshot) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 12)],
            alignment: .leading,
            spacing: 12
        ) {
            DashboardKpiTile(
                icon: "person.2.fill",
                title: "Kunden",
                value: Double(stats.clientCount),
                valueFormat: Self.integerFormat,
                caption: stats.clientsWithActiveProject > 0
                    ? "\(stats.clientsWithActiveProject) mit aktivem Projekt"
                    : "kein aktives Projekt",
                accent: .accentColor,
                startDelay: Self.kpiDelay
            )

            DashboardKpiTile(
                icon: "folder.fill",
                title: "Projekte",
                value: Double(stats.projectCount),
                valueFormat: Self.integerFormat,
                caption: stats.activeProjectCount > 0
                    ? "\(stats.activeProjectCount) aktiv"
                    : "keins aktiv",
                accent: .green,
                startDelay: Self.kpiDelay
            )

            DashboardKpiTile(
                icon: "square.grid.2x2.fill",
                title: "Assets",
                value: Double(stats.assetCount),
                valueFormat: Self.integerFormat,
                caption: stats.folderCount > 0 ? "in \(stats.folderCount) Ordnern" : "ohne Ordner",
                accent: .orange,
                startDelay: Self.kpiDelay
            )

            DashboardKpiTile(
                icon: "eurosign.circle.fill",
                title: "Rechnungen",
                value: Double(stats.invoiceCount),
                valueFormat: Self.integerFormat,
                caption: stats.invoiceCount > 0
                    ? "Ø \(MoneyFormatting.compactString(stats.averageInvoiceEuro, currency: .euro))"
                    : "noch keine",
                accent: .blue,
                startDelay: Self.kpiDelay
            )

            // GEÄNDERT (Wunsch 2026-10-06): Diese Kachel zeigte vorher
            // „Ohne Rechnung“ (Anzahl der Fiverr-/Bar-Einträge). Diese Zahl
            // steht weiterhin in der Einnahmen-Aufschlüsselung – dort sogar
            // mit Betrag und getrennt nach Währung; als reine ANZAHL war sie
            // hier die einzige Kachel ohne direkten Bezug zur Arbeit.
            //
            // Was die Zahl bedeutet: getrackte Zeit NUR des heutigen
            // Kalendertages, über alle Projekte und Kunden (siehe
            // `DashboardSnapshot.todayTrackedSeconds`) – also die direkte
            // Antwort auf „wie viel habe ich heute gearbeitet?“. Der laufende
            // Timer zählt dabei mit und wächst bei jedem Neuaufbau der
            // Übersicht weiter, weil `todayTrackedSeconds` das laufende Set
            // jedes Mal frisch aus `timerRunningSince` bis „jetzt“ rechnet.
            DashboardKpiTile(
                icon: "clock.fill",
                title: "Heutige Arbeitszeit",
                value: stats.todayTrackedSeconds,
                valueFormat: { $0.dashboardDuration },
                caption: stats.todayTrackedSeconds > 0
                    ? "über alle Projekte"
                    : "heute noch kein Timer",
                accent: .purple,
                startDelay: Self.kpiDelay
            )

            DashboardKpiTile(
                icon: "timer",
                title: "Projektzeit",
                value: stats.trackedSeconds,
                valueFormat: { $0.dashboardDuration },
                caption: "über alle Projekte",
                accent: .teal,
                startDelay: Self.kpiDelay
            )
        }
    }

    // MARK: - Abschnitts-Verzögerungen
    //
    // Die Zahlen laufen erst hoch, wenn der jeweilige Abschnitt auch
    // eingeblendet ist – sonst würde die Animation im Unsichtbaren
    // ablaufen. Die Werte entsprechen den Verzögerungen der gestaffelten
    // Einblendung (`dashboardReveal(index:)`).
    private static let headerDelay: Double = 0
    private static let kpiDelay: Double = 0.10
    private static let earningsDelay: Double = 0.22
    private static let monthlyDelay: Double = 0.34
    private static let listsDelay: Double = 0.44

    private static let integerFormat: (Double) -> String = { value in
        String(Int(value.rounded()))
    }

    // MARK: - Einnahmen

    private func earningsSection(_ stats: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Einnahmen", subtitle: "Euro und US-Dollar werden getrennt geführt und nie umgerechnet. Ein Klick auf die große Zahl schaltet zwischen Gesamt und diesem Monat um.")

            HStack(alignment: .top, spacing: 12) {
                currencyCard(
                    currency: .euro,
                    allTime: stats.allTime.euro,
                    thisMonth: stats.thisMonthEuro,
                    rows: [
                        ("Rechnungen", stats.allTime.invoiceEuro),
                        ("Bar", stats.allTime.cashEuro),
                        ("Fiverr", stats.allTime.fiverrEuro),
                        ("Dieses Jahr", stats.thisYear.euro),
                        ("Letztes Jahr", stats.previousYear.euro)
                    ]
                )

                currencyCard(
                    currency: .usDollar,
                    allTime: stats.allTime.usDollar,
                    thisMonth: stats.thisMonthUSD,
                    rows: [
                        ("Fiverr", stats.allTime.fiverrUSD),
                        ("Bar", stats.allTime.cashUSD),
                        ("Dieses Jahr", stats.thisYear.usDollar),
                        ("Letztes Jahr", stats.previousYear.usDollar)
                    ]
                )
            }

            Text("Quelle und Währung sind unabhängig: Ein Fiverr-Auftrag landet nur dann in der Dollar-Summe, wenn er auch in Dollar erfasst wurde – im Erfassungsfenster lässt sich die Währung über das Symbol neben dem Betrag umstellen.")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Die kleine Zeile unter der großen Zahl – sie sagt, WAS die Zahl ist.
    private func earningsCaption(for period: DashboardEarningsPeriod) -> String {
        switch period {
        case .allTime:
            return "Gesamt · alle Kunden"
        case .thisMonth:
            return "Dieser Monat (\(Self.monthNameFormatter.string(from: Date()))) · alle Kunden"
        }
    }

    private func currencyCard(
        currency: MoneyCurrency,
        allTime: Double,
        thisMonth: Double,
        rows: [(String, Double)]
    ) -> some View {
        let isMonth = earningsPeriod == .thisMonth

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                CurrencyBadge(currency: currency)
                Spacer(minLength: 0)
            }

            // NEU: Die große Zahl ist ein Knopf. Sie ist die einzige Stelle,
            // an der zwischen Gesamt und diesem Monat umgeschaltet wird –
            // genau dort, wo die Zahl steht, die sich dadurch ändert.
            EarningsHeadline(
                currency: currency,
                amount: isMonth ? thisMonth : allTime,
                caption: earningsCaption(for: isMonth ? .thisMonth : .allTime),
                startDelay: Self.earningsDelay
            ) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                    earningsPeriod = isMonth ? .allTime : .thisMonth
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                // Klarstellung, worauf sich die Zeilen beziehen: Sie zeigen
                // IMMER den Gesamtstand nach Quelle und Jahr, unabhängig
                // davon, welcher Zeitraum oben in der großen Zahl steht.
                Text("Aufschlüsselung (gesamt)")
                    .font(.appFont(size: 9, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)

                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider().opacity(0.4) }
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0)
                            .font(.appFont(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 12)
                        AnimatedAmount(
                            amount: row.1,
                            currency: currency,
                            startDelay: Self.earningsDelay
                        )
                        .font(.appFont(size: 13, weight: .medium))
                    }
                    .padding(.vertical, 5)
                }
            }
        }
        .padding(18)
        // `maxHeight: .infinity` lässt beide Währungskacheln gleich hoch
        // werden: Die Euro-Karte hat eine Aufschlüsselungszeile MEHR als die
        // Dollar-Karte (Rechnungen gibt es nur in Euro), ohne das ständen
        // zwei unterschiedlich hohe Kacheln nebeneinander.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardTile(accent: currency.accentColor)
    }

    // MARK: - Monatsverlauf

    private func monthlySection(_ stats: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Monatsverlauf \(String(stats.year))", subtitle: "Zwei getrennte Verläufe – je Währung einer.")

            HStack(alignment: .top, spacing: 12) {
                monthlyCard(
                    currency: .euro,
                    values: stats.monthlyThisYear.map(\.euro),
                    highlight: stats.bestMonthEuroInYear,
                    total: stats.thisYear.euro
                )

                monthlyCard(
                    currency: .usDollar,
                    values: stats.monthlyThisYear.map(\.usDollar),
                    highlight: stats.bestMonthUSDInYear,
                    total: stats.thisYear.usDollar
                )
            }
        }
    }

    private func monthlyCard(
        currency: MoneyCurrency,
        values: [Double],
        highlight: DashboardMonthHighlight?,
        total: Double
    ) -> some View {
        let maximum = values.max() ?? 0

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                CurrencyBadge(currency: currency, compact: true)
                Spacer(minLength: 0)
                Text("Jahr:")
                    .font(.appFont(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                AnimatedAmount(
                    amount: total,
                    currency: currency,
                    startDelay: Self.monthlyDelay,
                    compact: true
                )
                .font(.appFont(size: 11, weight: .medium))
                .foregroundStyle(currency.accentColor)
            }

            DashboardMonthlyBars(
                values: values,
                currency: currency,
                maximum: maximum,
                highlightedMonth: highlight?.month,
                startDelay: Self.monthlyDelay
            )

            Text(highlight.map {
                "Stärkster Monat: \(MoneyFormatting.shortMonthName($0.month)) (\(MoneyFormatting.string($0.value, currency: currency)))"
            } ?? "Noch keine Einnahmen in dieser Währung.")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dashboardTile(accent: currency.accentColor)
    }

    // MARK: - Listen

    private func listsSection(_ stats: DashboardSnapshot) -> some View {
        HStack(alignment: .top, spacing: 12) {
            recentInvoicesCard(stats)
            activeProjectsCard(stats)
        }
    }

    private func recentInvoicesCard(_ stats: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Letzte Rechnungen", subtitle: nil)

            if stats.recentInvoices.isEmpty {
                Text("Noch keine Rechnungen erstellt.")
                    .font(.appFont(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(stats.recentInvoices) { item in
                        Button {
                            open(invoice: item)
                        } label: {
                            DashboardListRow(
                                title: "Rechnung \(item.invoice.number)",
                                subtitle: item.clientName,
                                accent: .blue
                            ) {
                                AnimatedAmount(
                                    amount: item.invoice.total,
                                    currency: .euro,
                                    startDelay: Self.listsDelay,
                                    compact: true
                                )
                                .font(.appFont(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard()
    }

    private func activeProjectsCard(_ stats: DashboardSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Aktive Projekte", subtitle: nil)

            if stats.activeProjects.isEmpty {
                Text("Kein Projekt ist gerade als aktiv markiert.")
                    .font(.appFont(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 2) {
                    ForEach(stats.activeProjects) { item in
                        Button {
                            open(project: item)
                        } label: {
                            DashboardListRow(
                                title: item.project.name,
                                subtitle: item.clientName,
                                accent: .green
                            ) {
                                HStack(spacing: 3) {
                                    AnimatedNumber(
                                        value: Double(item.project.assets.count),
                                        startDelay: Self.listsDelay
                                    ) { String(Int($0.rounded())) }
                                    Text("Assets")
                                }
                                .font(.appFont(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard()
    }

    // MARK: - Fußzeile

    private var footerNote: some View {
        Text("Rechnung erstellen mit ⌘R. Beträge ohne Rechnung (Fiverr oder Bar) erfasst du im selben Fenster über das Menü ganz oben – dort wählst du „Geld eintragen...“; die Währung stellst du mit einem Klick auf das Symbol neben dem Betrag um. Die großen Einnahmen-Zahlen zeigen den Gesamtstand über alle Kunden – ein Klick darauf schaltet auf den laufenden Monat um.")
            .font(.appFont(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Bausteine

    private func sectionTitle(_ title: String, subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.appFont(size: 15, weight: .semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Navigation

    private func open(project item: DashboardProject) {
        guard let client = projectManager.clients.first(where: { $0.id == item.clientId }) else { return }
        selectedItem = nil
        selectedClient = client
        selectedItem = .project(item.project)
    }

    private func open(invoice item: DashboardInvoice) {
        guard let client = projectManager.clients.first(where: { $0.id == item.clientId }) else { return }
        selectedItem = nil
        selectedClient = client
        selectedItem = .invoice(item.invoice)
    }
}

// MARK: - Einblend-Animation

/// NEU (Dashboard): Blendet einen Abschnitt beim Öffnen von unten ein.
///
/// Die Verzögerung wächst mit dem Index, dadurch "laufen" die Kacheln
/// nacheinander herein, statt alle gleichzeitig zu erscheinen. Rein über
/// `opacity`/`offset` – also eine Render-Transformation ohne Neuberechnung
/// des Layouts.
private struct DashboardReveal: ViewModifier {
    let revealed: Bool
    let index: Int

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed ? 0 : 16)
            .animation(.easeOut(duration: 0.42).delay(Double(index) * 0.07), value: revealed)
    }
}

private extension View {
    func dashboardReveal(_ revealed: Bool, index: Int) -> some View {
        modifier(DashboardReveal(revealed: revealed, index: index))
    }
}

// MARK: - Karten-Hintergrund

/// NEU: Einheitlicher Karten-Look OHNE Hover – für die beiden Listen am
/// unteren Rand. Dort sind die ZEILEN interaktiv (sie haben ihren eigenen
/// Hover), ein zusätzliches Anheben der ganzen Karte würde mit ihnen
/// konkurrieren und unruhig wirken.
private extension View {
    func dashboardCard(accent: Color? = nil) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(accent?.opacity(0.28) ?? Color.gray.opacity(0.18), lineWidth: 1)
            )
    }

    /// NEU: Kachel MIT Hover-Animation – für die Kennzahl-Kacheln, die
    /// beiden Währungs-Kacheln und die Monatsverläufe.
    func dashboardTile(accent: Color? = nil) -> some View {
        modifier(DashboardTileModifier(accent: accent))
    }
}

/// NEU: Der Hover-Effekt der Dashboard-Kacheln.
///
/// Der Effekt ist bewusst zurückhaltend, aber in vier Dingen GLEICHZEITIG
/// spürbar – das ist es, was ihn "lebendig" statt nur "vergrößert" wirken
/// lässt:
///   * die Kachel hebt sich ein paar Punkt an (`offset`)
///   * ein weicher Schatten entsteht darunter (`shadow`)
///   * der Rahmen leuchtet in der Farbe der Kachel auf (`stroke`)
///   * ein Hauch dieser Farbe legt sich über die Fläche (`overlay`)
///
/// Anders als eine Liste, bei der nur die Zeile unter dem Zeiger reagiert,
/// sind hier ALLE Flächen Kacheln – der Effekt läuft also über die ganze
/// Breite und macht das Dashboard insgesamt greifbarer.
///
/// WICHTIG: Es sind ausschließlich Render-Transformationen (`scaleEffect`,
/// `offset`, `shadow`). Das Layout der Nachbarn bleibt unangetastet, es wird
/// also nichts verschoben – und der Effekt federt statt linear zu laufen.
private struct DashboardTileModifier: ViewModifier {

    let accent: Color?

    @State private var isHovering = false

    private var tint: Color { accent ?? .accentColor }

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(tint.opacity(isHovering ? 0.05 : 0))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        isHovering
                            ? tint.opacity(0.55)
                            : (accent?.opacity(0.28) ?? Color.gray.opacity(0.18)),
                        lineWidth: isHovering ? 1.5 : 1
                    )
            )
            .shadow(
                color: .black.opacity(isHovering ? 0.14 : 0),
                radius: isHovering ? 9 : 0,
                y: isHovering ? 5 : 0
            )
            .scaleEffect(isHovering ? 1.015 : 1)
            .offset(y: isHovering ? -2 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isHovering)
            .onHover { isHovering = $0 }
    }
}

// MARK: - Bausteine (Views)

/// NEU: Kennzahl-Kachel.
///
/// Die große Zahl läuft beim Erscheinen von 0 hoch (siehe `AnimatedNumber`).
private struct DashboardKpiTile: View {
    let icon: String
    let title: String
    let value: Double
    /// Formatierung der hochzählenden Zahl – sie muss pro Zwischenschritt
    /// aufgerufen werden können, deshalb als Closure und nicht als fertiger
    /// String.
    let valueFormat: (Double) -> String
    let caption: String
    let accent: Color
    let startDelay: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.appFont(size: 10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
            }

            AnimatedNumber(value: value, startDelay: startDelay, format: valueFormat)
                .font(.appFont(size: 24, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text(caption)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardTile()
    }
}

/// NEU: Die große Einnahmen-Zahl – gleichzeitig die Anzeige UND der
/// Umschalter zwischen den Zeiträumen.
///
/// Eigener kleiner Typ, damit der Hover-Zustand PRO WÄHRUNG existiert: Als
/// `@State` in `DashboardView` wäre er für beide Kacheln derselbe, ein
/// Hover über Euro würde also auch die Dollar-Kachel aufleuchten lassen.
///
/// Die kleine Zeile darunter ist die eigentliche Antwort auf die Frage
/// "was bedeutet diese Zahl?" – sie nennt Zeitraum UND Bezugsgröße
/// ("alle Kunden"), damit klar ist, dass hier nicht nur ein einzelner Kunde
/// gezählt wird.
private struct EarningsHeadline: View {

    let currency: MoneyCurrency
    let amount: Double
    let caption: String
    let startDelay: Double
    let onToggle: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onToggle) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 7) {
                    AnimatedAmount(amount: amount, currency: currency, startDelay: startDelay)
                        .font(.appFont(size: 30, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)

                    // Dreht sich beim Überfahren – ein kleines Zeichen
                    // dafür, dass hier etwas umgeschaltet wird.
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(currency.accentColor.opacity(isHovering ? 1 : 0.35))
                        .rotationEffect(.degrees(isHovering ? 180 : 0))
                }

                Text(caption)
                    .font(.appFont(size: 10, weight: .medium))
                    .foregroundStyle(isHovering ? currency.accentColor : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            // Der Hintergrund reicht über den Inhalt hinaus, damit die Zahl
            // trotz sichtbarer Hervorhebung BÜNDIG mit den Zeilen der
            // Aufschlüsselung darunter bleibt.
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(currency.accentColor.opacity(isHovering ? 0.09 : 0))
                    .padding(.horizontal, -9)
                    .padding(.vertical, -5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.2), value: isHovering)
        .help("Antippen: zwischen Gesamt (alle Kunden) und diesem Monat umschalten")
    }
}

/// NEU: Die zwölf Monatsbalken einer Währung.
///
/// Bewusst von Hand gezeichnet statt mit Swift Charts: Es sind zwölf
/// Rechtecke, und so bleibt die Darstellung exakt im Stil der App (und
/// ohne zusätzliche Abhängigkeit).
///
/// Beim Erscheinen wachsen die Balken von 0 auf ihre Höhe – der Effekt
/// liegt in DIESER View (eigener `@State`), damit das Dashboard dafür nicht
/// bei jedem Zwischenschritt neu gebaut wird.
private struct DashboardMonthlyBars: View {
    let values: [Double]
    let currency: MoneyCurrency
    let maximum: Double
    let highlightedMonth: Int?
    var startDelay: Double = 0

    private let maxBarHeight: CGFloat = 68

    @State private var progress: Double = 0

    private func height(_ value: Double) -> CGFloat {
        guard maximum > 0, value > 0 else { return 2 }
        return max(3, maxBarHeight * CGFloat(value / maximum))
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(0..<12, id: \.self) { index in
                let value = index < values.count ? values[index] : 0
                let isHighlighted = highlightedMonth == index + 1

                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(currency.accentColor.opacity(value > 0 ? (isHighlighted ? 1 : 0.55) : 0.12))
                        .frame(height: max(2, height(value) * progress))

                    Text(MoneyFormatting.shortMonthName(index + 1))
                        .font(.appFont(size: 8))
                        .foregroundStyle(isHighlighted ? currency.accentColor : Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .help("\(MoneyFormatting.shortMonthName(index + 1)): \(MoneyFormatting.string(value, currency: currency))")
            }
        }
        .frame(height: maxBarHeight + 16, alignment: .bottom)
        .task {
            progress = 0
            do { try await Task.sleep(for: .seconds(startDelay)) } catch { return }
            guard !Task.isCancelled else { return }

            // In Schritten wachsen, damit die Balken sichtbar "hochschießen".
            let steps = 18
            for step in 1...steps {
                do { try await Task.sleep(for: .seconds(0.9 / Double(steps))) } catch { return }
                let t = Double(step) / Double(steps)
                progress = 1 - pow(1 - t, 3)
            }
            progress = 1
        }
    }
}

/// NEU: Eine klickbare Zeile in den Dashboard-Listen.
///
/// Der rechte Bereich ist bewusst generisch: mal ist es ein Betrag (der
/// hochzählt), mal eine Asset-Anzahl. Beide bekommen dadurch dieselbe
/// Anordnung, ohne dass diese Zeile die Zahlen selbst kennen muss.
private struct DashboardListRow<Detail: View>: View {
    let title: String
    let subtitle: String
    let accent: Color
    @ViewBuilder let detail: Detail

    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(accent.opacity(0.85))
                .frame(width: 5, height: 5)

            Text(title)
                .font(.appFont(size: 12))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(subtitle)
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 8)

            detail

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .opacity(isHovering ? 1 : 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.gray.opacity(isHovering ? 0.12 : 0))
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
