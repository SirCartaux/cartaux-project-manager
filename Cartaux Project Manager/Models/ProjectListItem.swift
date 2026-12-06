import Foundation

/// NEU: Gemeinsamer Sum-Type für alles, was in `ProjectListView` (und
/// damit auch in `ActiveProjectsView`/`ContentView`) als Zeile bzw. als
/// Selection auftreten kann: ein Projekt ODER eine Rechnung. Ersetzt an
/// diesen drei Stellen `Project?` als Selection-Binding-Typ (siehe
/// Feature-Plan, Abschnitt 5.1/6).
enum ProjectListItem: Identifiable, Hashable {
    case project(Project)
    case invoice(Invoice)
    // NEU (Geld-eintragen-Feature): Ein erfasster Betrag OHNE Rechnung
    // (Fiverr in US-Dollar / Bargeld in Euro). Bewusst als eigener Fall in
    // dieser gemeinsamen Zeilen-/Auswahl-Typ – nur so taucht die Einnahme
    // in derselben Zeitleiste auf wie die Projekte und Rechnungen des
    // Kunden, und nur so kann sie ausgewählt, geprüft und korrigiert
    // werden (siehe MoneyEntryDetailView).
    case moneyEntry(MoneyEntry)

    var id: UUID {
        switch self {
        case .project(let p): return p.id
        case .invoice(let i): return i.id
        case .moneyEntry(let e): return e.id
        }
    }

    /// A customer click can arrive one update before the old item is cleared.
    /// Do not build that old project's detail view for the new customer.
    func belongs(to client: Client) -> Bool {
        switch self {
        case .project(let project): return client.projects.contains { $0.id == project.id }
        case .invoice(let invoice): return client.invoices.contains { $0.id == invoice.id }
        case .moneyEntry(let entry): return client.moneyEntries.contains { $0.id == entry.id }
        }
    }

    var sortDate: Date {
        switch self {
        case .project(let p): return p.effectiveDate
        case .invoice(let i): return i.date
        case .moneyEntry(let e): return e.date
        }
    }

    var sortName: String {
        switch self {
        case .project(let p): return p.name
        case .invoice(let i): return i.number
        case .moneyEntry(let e): return e.source.displayName
        }
    }

    /// NEU (Einstellungen-Ausbau): Vergleichswert für die Sortierung „Meiste
    /// Dateien zuerst". Rechnungen und Geldeintragungen haben keine Dateien
    /// und bekommen deshalb 0 – sie rutschen bei dieser Sortierung nach
    /// unten, was ihrer Rolle entspricht: Es sind Buchungszeilen, keine
    /// Arbeitsordner.
    ///
    /// Bewusst nur die oberste Ebene (`assets.count`) und nicht rekursiv:
    /// Bei einer Sortierung kommt es auf die Größenordnung an, nicht auf
    /// den letzten Ordner – eine rekursive Zählung über alle Projekte bei
    /// jedem Vergleich wäre dafür deutlich zu teuer.
    var sortCount: Int {
        switch self {
        case .project(let p): return p.assets.count
        case .invoice: return 0
        case .moneyEntry: return 0
        }
    }
}
