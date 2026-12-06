import SwiftUI

// MARK: - Ein einzelnes Rad

/// NEU (globales Datums-Auswahlmenü): Ein Eintrag einer Rad-Säule.
struct WheelOption: Identifiable, Hashable {
    let value: Int
    let text: String

    var id: Int { value }
}

/// NEU: Eine EINZELNE scrollbare Auswahlsäule ("Rad") – OHNE Beschriftung.
///
/// Die Beschriftung sitzt bewusst nicht hier, sondern in einer eigenen
/// Kopfzeile von `WheelDatePicker`. GRUND: Das Auswahlband liegt in einem
/// `ZStack` zusammen mit den Säulen und wird darin vertikal zentriert.
/// Läge die Beschriftung mit in diesem `ZStack`, würde das Band um deren
/// halbe Höhe nach oben wandern und nicht mehr auf der ausgewählten Zeile
/// sitzen.
///
/// Aufbau: eine gewöhnliche `ScrollView` mit `LazyVStack`, deren Einträge
/// über `.scrollTargetLayout()` als Rastziele angemeldet werden. Mit
/// `.scrollTargetBehavior(.viewAligned)` rastet die Liste nach dem Loslassen
/// auf den nächsten Eintrag ein – das ergibt genau das Rad-Gefühl, ohne
/// eine einzige Zeile eigene Gestenlogik. Das eigentliche Scrollen macht
/// das System, also inklusive Trägheit, Trackpad-Unterstützung und
/// Gummiband.
///
/// ZENTRIERUNG: Damit die Auswahl in der MITTE stehen bleibt (statt oben
/// am Rand), bekommt der Inhalt über `.contentMargins(.vertical, …)` genau
/// eine halbe Höhe weniger Rand als das Sichtfenster hoch ist. Die
/// Einrast-Kante des Systems liegt damit exakt auf der Mittellinie.
///
/// ZUSÄTZLICH ANTIPPBar: Jeder Eintrag lässt sich auch direkt anklicken.
/// Das ist nicht nur bequemer, sondern auch die Absicherung dafür, dass die
/// Auswahl IMMER funktioniert – selbst wenn das Einrasten auf einem System
/// einmal anders greifen sollte.
struct WheelPickerColumn: View {

    let options: [WheelOption]
    @Binding var value: Int

    /// Kantenlänge eines Eintrags.
    var rowHeight: CGFloat = 34

    /// Wie viele Einträge gleichzeitig sichtbar sind (ungerade Zahl, damit
    /// genau einer in der Mitte sitzt).
    var visibleRows: Int = 5

    var width: CGFloat? = nil

    /// Treibt die Scroll-Position. Eigener Zustand, weil die Bindung des
    /// Systems optional sein muss und hier zusätzlich das Rückschreiben in
    /// `value` dazwischenliegt.
    @State private var scrolledID: Int?

    private var viewportHeight: CGFloat { rowHeight * CGFloat(visibleRows) }

    /// Halbe Sichtfensterhöhe minus halbe Zeilenhöhe – siehe Zentrierung.
    private var verticalInset: CGFloat { (viewportHeight - rowHeight) / 2 }

    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(options) { option in
                        let isSelected = option.value == value

                        Text(option.text)
                            .font(isSelected
                                  ? .appFont(size: 15, weight: .semibold)
                                  : .appFont(size: 13))
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .frame(height: rowHeight)
                            .frame(maxWidth: .infinity)
                            .id(option.value)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    value = option.value
                                }
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrolledID)
            .contentMargins(.vertical, verticalInset, for: .scrollContent)
            .frame(height: viewportHeight)
            // Weiches Aus- und Einlaufen an den Rändern – lässt die Liste
            // wie ein Rad wirken statt wie ein abgeschnittenes Fenster.
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.24),
                        .init(color: .black, location: 0.76),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
        .frame(width: width)
        .onChange(of: scrolledID) { _, newValue in
            // Beim Scrollen wird laufend die oberste (= mittige) Zeile
            // gemeldet. Der Vergleich verhindert eine Rückkopplung mit der
            // eigenen `scrollPosition`-Zuweisung weiter unten.
            guard let newValue, newValue != value else { return }
            value = newValue
        }
        .onChange(of: value) { _, newValue in
            guard scrolledID != newValue else { return }
            scrolledID = newValue
        }
        .onAppear {
            // Erst NACH dem ersten Layout setzen – vorher hat die
            // Scroll-Position noch keinen Bezugspunkt. Gleiches
            // Vorsichtsmuster wie bei den Fokus-Zuweisungen im Projekt.
            DispatchQueue.main.async { scrolledID = value }
        }
    }
}

// MARK: - Das komplette Datums-Rad

/// NEU (global): Ersetzt das `DatePicker`-Systemelement der App.
///
/// Warum überhaupt: Apples `DatePicker` bringt je nach Stil sehr
/// unterschiedliches Verhalten und Aussehen mit (`.compact` öffnet ein
/// Kalender-Popover mit eigener Größe, `.graphical` ist ein großer
/// Monatsblock). In den verschiedenen Menüs der App wirkte das
/// uneinheitlich. Hier gibt es stattdessen EIN Element mit EINEM Aussehen:
/// drei (bzw. fünf) scrollbare Säulen, die überall gleich funktionieren.
struct WheelDatePicker: View {

    enum Mode {
        /// Nur Datum – Tag / Monat / Jahr.
        case date
        /// Datum plus Uhrzeit – Tag / Monat / Jahr / Stunde / Minute.
        case dateAndTime
    }

    @Binding var date: Date
    var mode: Mode = .date

    /// Wie weit in die Vergangenheit und Zukunft die Jahres-Säule reicht.
    var yearsBack: Int = 25
    var yearsForward: Int = 10

    private let calendar = Calendar.current
    private let rowHeight: CGFloat = 34
    private let columnSpacing: CGFloat = 4

    private static let headerFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .full
        return formatter
    }()

    private static let monthNames = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun",
                                     "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]

    // MARK: Werte aus dem Datum

    private var currentYear: Int { calendar.component(.year, from: date) }
    private var currentMonth: Int { calendar.component(.month, from: date) }
    private var currentDay: Int { calendar.component(.day, from: date) }
    private var currentHour: Int { calendar.component(.hour, from: date) }
    private var currentMinute: Int { calendar.component(.minute, from: date) }

    private var todayYear: Int { calendar.component(.year, from: Date()) }

    /// Die Anzahl der Tage des AKTUELL gewählten Monats – der Februar hat je
    /// nach Jahr 28 oder 29, deshalb hängt die Tages-Säule vom Jahr ab.
    private var daysInCurrentMonth: Int {
        let firstOfMonth = calendar.date(from: DateComponents(year: currentYear, month: currentMonth, day: 1)) ?? date
        return calendar.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 31
    }

    private var yearOptions: [WheelOption] {
        let lower = min(todayYear - yearsBack, currentYear)
        let upper = max(todayYear + yearsForward, currentYear)
        return (lower...upper).map { WheelOption(value: $0, text: String($0)) }
    }

    private func dayOptions(count: Int) -> [WheelOption] {
        (1...max(1, count)).map { WheelOption(value: $0, text: String($0)) }
    }

    private var monthOptions: [WheelOption] {
        (1...12).map { WheelOption(value: $0, text: Self.monthNames[$0 - 1]) }
    }

    private var hourOptions: [WheelOption] {
        (0...23).map { WheelOption(value: $0, text: String(format: "%02d", $0)) }
    }

    private var minuteOptions: [WheelOption] {
        (0...59).map { WheelOption(value: $0, text: String(format: "%02d", $0)) }
    }

    // MARK: Body

    // MARK: Säulen-Beschreibung
    //
    // EINE Quelle für Beschriftung, Breite, Werte UND Bindung. Kopfzeile und
    // Räder bauen beide daraus auf – dadurch können die Spaltenbreiten gar
    // nicht erst auseinanderlaufen (was bei zwei getrennt gepflegten
    // Zahlenreihen sonst unweigerlich passiert: Das Auswahlband säße nicht
    // mehr über den Werten).
    private struct ColumnSpec: Identifiable {
        let id: String
        let label: String
        let width: CGFloat
        let options: [WheelOption]
        let value: Binding<Int>
    }

    private var columnSpecs: [ColumnSpec] {
        var specs: [ColumnSpec] = [
            ColumnSpec(
                id: "day",
                label: "Tag",
                width: 50,
                options: dayOptions(count: daysInCurrentMonth),
                value: dayBinding
            ),
            ColumnSpec(
                id: "month",
                label: "Monat",
                width: 68,
                options: monthOptions,
                value: monthBinding
            ),
            ColumnSpec(
                id: "year",
                label: "Jahr",
                width: 70,
                options: yearOptions,
                value: yearBinding
            )
        ]

        if mode == .dateAndTime {
            specs.append(ColumnSpec(id: "hour", label: "Std.", width: 48, options: hourOptions, value: hourBinding))
            specs.append(ColumnSpec(id: "minute", label: "Min.", width: 48, options: minuteOptions, value: minuteBinding))
        }

        return specs
    }

    /// Gesamtbreite aller Säulen – bestimmt die Breite des ganzen Menüs.
    private var columnsWidth: CGFloat {
        let specs = columnSpecs
        return specs.reduce(0) { $0 + $1.width } + columnSpacing * CGFloat(max(0, specs.count - 1))
    }

    var body: some View {
        let specs = columnSpecs

        VStack(spacing: 10) {
            // Kopf: das Ergebnis in Worten – dort steht auch der Wochentag,
            // der in den schmalen Säulen keinen Platz hätte.
            Text(Self.headerFormatter.string(from: date))
                .font(.appFont(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            VStack(spacing: 6) {
                // Beschriftungszeile über den Säulen – exakt dieselben
                // Breiten wie die Räder darunter (siehe `ColumnSpec`).
                HStack(spacing: columnSpacing) {
                    ForEach(specs) { spec in
                        Text(spec.label)
                            .fieldLabelStyle()
                            .frame(width: spec.width)
                    }
                }

                ZStack {
                    // Auswahlband HINTER allen Säulen – eine gemeinsame
                    // Fläche statt fünf einzelner Markierungen. Das hält die
                    // Säulen optisch zusammen und zeigt, dass sie EIN Datum
                    // ergeben. Dieser `ZStack` enthält ausschließlich die
                    // Räder, deshalb sitzt das Band genau auf deren
                    // Mittellinie (siehe `WheelPickerColumn`).
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color.accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(Color.accentColor.opacity(0.28), lineWidth: 1)
                        )
                        .frame(height: rowHeight)

                    HStack(alignment: .top, spacing: columnSpacing) {
                        ForEach(specs) { spec in
                            WheelPickerColumn(
                                options: spec.options,
                                value: spec.value,
                                rowHeight: rowHeight,
                                width: spec.width
                            )
                        }
                    }
                }
            }

            HStack(spacing: 12) {
                Button("Heute") { jumpToToday() }
                    .buttonStyle(.borderless)
                    .font(.appFont(size: 12))

                Spacer(minLength: 0)

                Text(mode == .dateAndTime
                     ? "Säulen scrollen oder antippen"
                     : "Tag, Monat und Jahr scrollen oder antippen")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(16)
        .frame(width: columnsWidth + 32)
    }

    // MARK: Bindungen

    private var dayBinding: Binding<Int> {
        Binding(get: { min(currentDay, daysInCurrentMonth) }, set: { set(day: $0) })
    }

    private var monthBinding: Binding<Int> {
        Binding(get: { currentMonth }, set: { set(month: $0) })
    }

    private var yearBinding: Binding<Int> {
        Binding(get: { currentYear }, set: { set(year: $0) })
    }

    private var hourBinding: Binding<Int> {
        Binding(get: { currentHour }, set: { set(hour: $0) })
    }

    private var minuteBinding: Binding<Int> {
        Binding(get: { currentMinute }, set: { set(minute: $0) })
    }

    // MARK: Änderungen

    private func set(year: Int? = nil, month: Int? = nil, day: Int? = nil, hour: Int? = nil, minute: Int? = nil) {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)

        if let year { components.year = year }
        if let month { components.month = month }
        if let day { components.day = day }
        if let hour { components.hour = hour }
        if let minute { components.minute = minute }

        // Der Tag muss im Zielmonat existieren: Wer vom 31. Januar in den
        // Februar wechselt (oder vom 29. Februar in ein Nicht-Schaltjahr),
        // landet sonst auf einem Datum, das es nicht gibt – `Calendar`
        // würde daraus stillschweigend den 1./2. März machen. Deshalb wird
        // hier auf den letzten Tag des Monats begrenzt.
        if let year = components.year, let month = components.month {
            let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1))
            if let firstOfMonth,
               let daysInMonth = calendar.range(of: .day, in: .month, for: firstOfMonth)?.count {
                components.day = min(components.day ?? 1, daysInMonth)
            }
        }

        if let newDate = calendar.date(from: components) {
            date = newDate
        }
    }

    /// Setzt nur den Tagesteil auf heute und behält die Uhrzeit bei – bei
    /// einem Datum ohne Uhrzeit ist das ohnehin egal, beim Timer-Set soll
    /// eine bereits eingestellte Uhrzeit aber nicht verloren gehen.
    private func jumpToToday() {
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let today = calendar.dateComponents([.year, .month, .day], from: Date())
        components.year = today.year
        components.month = today.month
        components.day = today.day
        if let newDate = calendar.date(from: components) {
            date = newDate
        }
    }
}

// MARK: - Feld für die Einbindung in Formulare

/// NEU: Das Datum als anklickbares Feld – das, was in den Formularen der App
/// anstelle des `DatePicker` steht. Ein Klick öffnet das Rad als Popover.
///
/// Zwei Stile, weil das Feld an sehr unterschiedlichen Stellen sitzt:
/// * `.field` – mit Rahmen, für normale Formulare (Geld-Eintragen,
///   Timer-Sets, …).
/// * `.plain` – ohne eigenen Rahmen und mit frei wählbarer Schrift/Farbe,
///   für die "Rechnungs-Papier"-Optik in `InvoiceEditorView`. Dort sitzt
///   das Feld auf weißem Papier, dessen Farben nicht vom Erscheinungsbild
///   der App abhängen dürfen.
struct DateField: View {

    enum Style {
        case field
        case plain
    }

    /// Optionales Label links vom Feld (für Zeilen in einem `Form`).
    var label: String? = nil
    @Binding var date: Date
    var mode: WheelDatePicker.Mode = .date
    var style: Style = .field
    var font: Font = .appFont(size: 13)
    /// Textfarbe nur für `.plain` (dort gilt keine Systemfarbe).
    var textColor: Color = .primary

    @State private var isPresented = false
    @State private var isHovering = false

    private static let fieldFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    private static let fieldFormatterWithTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    private var text: String {
        mode == .dateAndTime
            ? Self.fieldFormatterWithTime.string(from: date)
            : Self.fieldFormatter.string(from: date)
    }

    var body: some View {
        if let label {
            HStack {
                Text(label)
                    .font(.appFont(size: 13))
                Spacer(minLength: 12)
                fieldButton
            }
        } else {
            fieldButton
        }
    }

    private var fieldButton: some View {
        Button {
            isPresented = true
        } label: {
            content
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            WheelDatePicker(date: $date, mode: mode)
        }
        .help("Datum auswählen")
    }

    @ViewBuilder
    private var content: some View {
        switch style {
        case .field:
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(font)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(
                        isHovering ? Color.accentColor.opacity(0.6) : Color.gray.opacity(0.35),
                        lineWidth: isHovering ? 1.5 : 1
                    )
            )

        case .plain:
            HStack(spacing: 4) {
                Text(text)
                    .font(font)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(textColor)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(textColor.opacity(isHovering ? 0.7 : 0.35))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(isHovering ? textColor.opacity(0.07) : Color.clear)
            )
            .contentShape(Rectangle())
        }
    }
}
