import SwiftUI
import AppKit

/// Der Einstellungsbereich „Alltagsversüßer“.
///
/// Aufbau wie die übrigen Bereiche: mehrere `Section`s in einem `Form`.
/// Die eigentlichen Einstellungen liegen in `AppSettingsStore`; hier wird
/// nur gebunden. Der Token liegt im Schlüsselbund und wird nach dem
/// Speichern nicht mehr im Klartext angezeigt.
struct DelightSettingsSection: View {
    @State private var settings = AppSettingsStore.shared
    @State private var showingGallery = false

    var body: some View {
        Group {
            DelightIntroSection(settings: settings, onShowGallery: { showingGallery = true })
            DelightRhythmSection(settings: settings)
            DelightAISection(settings: settings, onShowGallery: { showingGallery = true })
            DelightKindsSection(settings: settings)
            DelightAboutSection()
        }
        .sheet(isPresented: $showingGallery) {
            DelightGalleryView()
        }
        .onChange(of: settings.data.delight.budgetCents) { _, newValue in
            DelightEngine.shared.budget.setCap(cents: newValue)
        }
    }
}

// MARK: - Vorstellung

private struct DelightIntroSection: View {
    @Bindable var settings: AppSettingsStore
    var onShowGallery: () -> Void
    @State private var engine = DelightEngine.shared

    var body: some View {
        Section {
            HStack(alignment: .center, spacing: 15) {
                KritzMascot(
                    mood: .happy,
                    palette: DelightKind.speech.defaultPalette.map { Color(hex: $0) },
                    size: 78,
                    animated: settings.data.delight.isEnabled)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Kritz, der Kritzelgeist")
                        .font(.appFont(size: 16, weight: .semibold))
                    Text("Er wohnt in deinem Fenster und taucht gelegentlich mit einem kleinen Fundstück auf. Mal ein Meme, mal ein Rätsel, mal nur ein Satz.")
                        .font(.appFont(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $settings.data.delight.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help(settings.data.delight.isEnabled ? "Alltagsversüßer ausschalten" : "Alltagsversüßer einschalten")
            }
            .padding(.vertical, 4)

            SettingsToggleRow(
                title: "Beim Start kurz Hallo sagen",
                isOn: $settings.data.delight.greetOnLaunch,
                help: "Einmal pro Tag, ein paar Sekunden nach dem Öffnen – der einzige Auftritt, der nicht auf den regulären Zufall wartet.")

            HStack(spacing: 8) {
                Button {
                    engine.triggerNow()
                } label: {
                    Label("Jetzt zeigen", systemImage: "sparkles")
                }
                Button {
                    onShowGallery()
                } label: {
                    Label("Sammlung…", systemImage: "square.grid.2x2")
                }
                Spacer()
                Text("\(engine.todayShown) von \(engine.dailyLimit) heute")
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Label("Alltagsversüßer", systemImage: "sparkles")
        } footer: {
            Text("Kritz erscheint nur, während Cartaux aktiv ist, respektiert die Nachtruhe und hält ein Tageslimit ein. Einblendungen erscheinen im Projektfenster, nicht im Einstellungsfenster.")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
        }
        .onChange(of: settings.data.delight.isEnabled) { _, _ in
            engine.settingsDidChange()
        }
        .onChange(of: settings.data.delight.greetOnLaunch) { _, _ in
            engine.settingsDidChange(reschedule: true)
        }
    }
}

// MARK: - Rhythmus

private struct DelightRhythmSection: View {
    @Bindable var settings: AppSettingsStore
    @State private var engine = DelightEngine.shared

    var body: some View {
        Section {
            SettingsPickerRow(
                title: "Häufigkeit",
                selection: $settings.data.delight.frequency,
                options: DelightFrequency.allCases,
                label: { $0.displayName },
                help: "\(settings.data.delight.frequency.summary). Das Tageslimit gilt zusätzlich – auch im Dauerbetrieb bleibt es begrenzt.")
            SettingsPickerRow(
                title: "Ton",
                selection: $settings.data.delight.tone,
                options: DelightTone.allCases,
                label: { $0.displayName },
                help: "Geht als einzige Stilvorgabe an DeepSeek. Der Ton färbt alle Typen, nicht nur die Sprüche.")

            SettingsRow(
                title: "Nachtruhe",
                help: "Zwischen diesen Stunden zeigt Kritz nichts – auch nicht, wenn der Zeitplan gerade feuern würde.") {
                    HStack(spacing: 7) {
                        Toggle("", isOn: $settings.data.delight.quietHoursEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        hourPicker(selection: $settings.data.delight.quietFromHour)
                        Text("bis")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                        hourPicker(selection: $settings.data.delight.quietToHour)
                        Text("Uhr")
                            .font(.appFont(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

            SettingsToggleRow(
                title: "Foto-Hintergründe herunterladen",
                isOn: $settings.data.delight.downloadPhotos,
                help: "Für Memes lädt Kritz ein Foto und zeigt den Bildnachweis am Meme. Ausschalten spart Netzwerk; die Memes werden dann lokal illustriert.")

            if settings.data.delight.downloadPhotos {
                SettingsPickerRow(
                    title: "Fotoquelle",
                    selection: $settings.data.delight.photoSource,
                    options: DelightPhotoSource.allCases,
                    label: { $0.displayName },
                    help: settings.data.delight.photoSource.subtitle,
                    width: 230)
            }

            SettingsToggleRow(
                title: "Leise Töne",
                isOn: $settings.data.delight.playSounds,
                help: "Ein kurzer Begrüßungston und automatisch angespielte Melodien. Standardmäßig aus – die Melodien lassen sich trotzdem jederzeit per Knopf hören.")
        } header: {
            Label("Rhythmus & Stimmung", systemImage: "metronome")
        } footer: {
            Text("Die Häufigkeit ist ein Zufallsfenster, kein fester Takt. Kritz prüft beim Aufwachen, ob du gerade aktiv bist, und verschiebt den Auftritt sonst.")
                .font(.appFont(size: 11))
                .foregroundStyle(.secondary)
        }
        .onChange(of: settings.data.delight.frequency) { _, _ in
            engine.settingsDidChange(reschedule: true)
        }
        .onChange(of: settings.data.delight.tone) { _, _ in
            // Der Ton wird erst bei der nächsten KI-Portion wirksam.
            engine.settingsDidChange(reschedule: false)
        }
        .onChange(of: settings.data.delight.quietHoursEnabled) { _, _ in
            engine.settingsDidChange(reschedule: true)
        }
        .onChange(of: settings.data.delight.quietFromHour) { _, _ in
            engine.settingsDidChange(reschedule: true)
        }
        .onChange(of: settings.data.delight.quietToHour) { _, _ in
            engine.settingsDidChange(reschedule: true)
        }
    }

    private func hourPicker(selection: Binding<Int>) -> some View {
        Picker("", selection: selection) {
            ForEach(0..<24, id: \.self) { hour in
                Text(String(format: "%02d:00", hour))
                    .tag(hour)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(width: 78)
    }
}

// MARK: - DeepSeek & Budget

private struct DelightAISection: View {
    @Bindable var settings: AppSettingsStore
    var onShowGallery: () -> Void
    @State private var engine = DelightEngine.shared

    @State private var tokenInput = ""
    @State private var keyStatus: String?
    @State private var keyStatusIsError = false
    @State private var isTestingKey = false
    @State private var confirmClearHistory = false

    var body: some View {
        Section {
            SettingsRow(
                title: "DeepSeek-Token",
                help: "Wird ausschließlich im macOS-Schlüsselbund gespeichert, nie in der Einstellungsdatei. Nach dem Speichern zeigt Kritz nur noch die letzten vier Zeichen.") {
                    HStack(spacing: 7) {
                        SecureField(tokenPlaceholder, text: $tokenInput)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 226)
                        Button("Speichern") { saveToken() }
                            .disabled(trimmedToken.isEmpty)
                        Button("Testen") { testToken() }
                            .disabled(isTestingKey || (trimmedToken.isEmpty && !engine.hasToken))
                        if engine.hasToken {
                            Button("Entfernen", role: .destructive) { removeToken() }
                                .buttonStyle(.borderless)
                        }
                    }
                }

            if isTestingKey {
                HStack(spacing: 8) {
                    Spacer().frame(width: 190)
                    ProgressView().controlSize(.small)
                    Text("Verbindung wird geprüft …")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else if let keyStatus {
                HStack(alignment: .top, spacing: 8) {
                    Spacer().frame(width: 190)
                    Image(systemName: statusIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statusTint)
                        .padding(.top, 1)
                    Text(keyStatus)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }

            if !engine.hasToken {
                SettingsInfoRow(
                    text: "Ohne Token läuft der lokale Vorrat: Kritz zeigt weiterhin Einblendungen, sie sind nur nicht frisch von der KI.",
                    icon: "internaldrive")
            }

            SettingsPickerRow(
                title: "Monatslimit",
                selection: $settings.data.delight.budgetCents,
                options: Array(1...5),
                label: { "\($0),00 ct" },
                help: "Höchstens 5,00 ct pro Monat. Vom Limit bleiben immer 0,50 ct als Sicherheitspuffer unangetastet.",
                width: 110)

            DelightBudgetMeter(engine: engine)

            HStack(spacing: 8) {
                Button {
                    Task { await engine.generateIfUseful(force: true) }
                } label: {
                    Label("Neue Portion holen", systemImage: "sparkles")
                }
                .disabled(engine.isGenerating || !engine.hasToken || engine.budget.isExhausted)

                Button {
                    engine.triggerNow()
                } label: {
                    Label("Jetzt zeigen", systemImage: "eye")
                }

                Button {
                    onShowGallery()
                } label: {
                    Label("Sammlung…", systemImage: "square.grid.2x2")
                }

                Spacer()

                Button("Verlauf leeren…", role: .destructive) {
                    confirmClearHistory = true
                }
                .buttonStyle(.borderless)
                .font(.appFont(size: 11))
            }

            if engine.isGenerating {
                HStack(spacing: 8) {
                    Spacer().frame(width: 190)
                    ProgressView().controlSize(.small)
                    Text(engine.generationStatus ?? "Kritz denkt nach …")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            } else if let summary = engine.lastGenerationSummary {
                HStack(alignment: .top, spacing: 8) {
                    Spacer().frame(width: 190)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color(hex: "#3D9970"))
                        .padding(.top, 1)
                    Text("Zuletzt: \(summary)")
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }

            if let error = engine.lastError {
                HStack(alignment: .top, spacing: 8) {
                    Spacer().frame(width: 190)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)
                    Text(error)
                        .font(.appFont(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Ausblenden") { engine.clearError() }
                        .buttonStyle(.borderless)
                        .font(.appFont(size: 10.5))
                    Spacer(minLength: 0)
                }
            }

            Link(
                "DeepSeek-Token anlegen ↗",
                destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                .font(.appFont(size: 11))
        } header: {
            Label("DeepSeek & Monatsbudget", systemImage: "brain.head.profile")
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text("Kritz fragt in einer Portion mehrere Versüßer auf einmal ab und legt sie lokal ab. Dadurch teilen sich viele Einblendungen eine einzige Anfrage – das ist der wichtigste Kostenhebel.")
                Text("Gerechnet wird konservativ: alle Eingabe-Token zum Cache-Miss-Preis. Das Monatslimit ist hart; ein Sicherheitspuffer von 0,50 ct bleibt immer unangetastet.")
            }
            .font(.appFont(size: 11))
            .foregroundStyle(.secondary)
        }
        .confirmationDialog(
            "Verlauf wirklich leeren?",
            isPresented: $confirmClearHistory,
            titleVisibility: .visible) {
                Button("Verlauf leeren", role: .destructive) {
                    engine.clearHistory()
                }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Der Vorrat und die Merkliste bleiben erhalten. Es wird nur vergessen, was bereits gezeigt wurde.")
            }
        .onAppear {
            // Der Schlüsselbund wird nie auf dem Main-Thread gelesen;
            // deshalb hier nur anstoßen und das Ergebnis abwarten.
            Task {
                await engine.refreshTokenStatus()
                if engine.hasToken {
                    keyStatus = "Token hinterlegt \(engine.tokenHint ?? "")."
                }
            }
        }
    }

    private var trimmedToken: String {
        tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tokenPlaceholder: String {
        if let hint = engine.tokenHint {
            return "Token \(hint) – neuen eingeben"
        }
        return "sk-…"
    }

    private var statusIcon: String {
        guard keyStatus != nil else { return "info.circle" }
        return keyStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
    }

    private var statusTint: Color {
        guard keyStatus != nil else { return .secondary }
        return keyStatusIsError ? .orange : Color(hex: "#3D9970")
    }

    private func saveToken() {
        let trimmed = trimmedToken
        guard trimmed.count >= 8 else {
            keyStatus = "Der Token sieht zu kurz aus. Bitte vollständig einfügen."
            keyStatusIsError = true
            return
        }
        engine.saveToken(trimmed)
        tokenInput = ""
        keyStatus = "Gespeichert. Kritz kann jetzt unter „Neue Portion holen“ loslegen."
        keyStatusIsError = false
    }

    private func testToken() {
        if !trimmedToken.isEmpty {
            engine.saveToken(trimmedToken)
            tokenInput = ""
        }
        guard engine.hasToken else {
            keyStatus = "Kein Token hinterlegt."
            keyStatusIsError = true
            return
        }
        isTestingKey = true
        keyStatus = nil
        Task {
            let message = await engine.testConnection()
            keyStatus = message
            keyStatusIsError = !message.localizedCaseInsensitiveContains("erfolgreich")
            isTestingKey = false
        }
    }

    private func removeToken() {
        engine.saveToken(nil)
        tokenInput = ""
        keyStatus = "Token entfernt. Kritz nutzt bis auf Weiteres den lokalen Vorrat."
        keyStatusIsError = false
    }
}

/// Die Budgetanzeige. Zeigt bewusst nicht nur den Verbrauch, sondern auch
/// den unangetasteten Puffer – so ist auf einen Blick klar, warum bei
/// 4,50 ct Schluss ist, obwohl 5,00 ct eingestellt sind.
private struct DelightBudgetMeter: View {
    let engine: DelightEngine

    private var budget: DelightBudgetStore { engine.budget }
    private var capCents: Int { budget.capCents }
    private var usableMicros: Int { budget.usableLimitMicros }
    private var fraction: Double {
        guard usableMicros > 0 else { return 1 }
        return min(1, Double(budget.spentMicros) / Double(usableMicros))
    }
    private var tint: Color {
        if fraction > 0.9 { return Color(hex: "#D1495B") }
        if fraction > 0.65 { return Color(hex: "#E09F3E") }
        return Color(hex: "#3D9970")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Diesen Monat")
                    .font(.appFont(size: 12, weight: .semibold))
                Spacer()
                Text("\(DelightFormat.cents(budget.spentMicros)) von \(capCents),00 ct")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.72), tint],
                                startPoint: .leading,
                                endPoint: .trailing))
                        .frame(width: max(fraction > 0 ? 5 : 0, geometry.size.width * fraction))
                }
            }
            .frame(height: 6)
            .animation(.easeOut(duration: 0.35), value: fraction)

            HStack(spacing: 10) {
                Text("Noch \(DelightFormat.cents(budget.remainingMicros)) verfügbar")
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("Puffer 0,50 ct")
                    .font(.appFont(size: 10.5))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("\(budget.ledger.generations) Portionen · \(DelightFormat.number(budget.ledger.promptTokens + budget.ledger.completionTokens)) Tokens")
                    .font(.appFont(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(tint.opacity(0.18), lineWidth: 1))
        )
    }
}

// MARK: - Typen

private struct DelightKindsSection: View {
    @Bindable var settings: AppSettingsStore
    @State private var engine = DelightEngine.shared

    var body: some View {
        Group {
            Section {
                HStack(spacing: 8) {
                    Button("Alle aktivieren") {
                        settings.data.delight.disabledKinds = []
                        engine.settingsDidChange(reschedule: false)
                    }
                    Button("Alle deaktivieren") {
                        settings.data.delight.disabledKinds = DelightKind.allCases
                        engine.settingsDidChange(reschedule: false)
                    }
                    Spacer()
                    Text("\(settings.data.delight.enabledKindCount) von \(DelightKind.allCases.count) aktiv")
                        .font(.appFont(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                if settings.data.delight.enabledKindCount == 0 {
                    SettingsInfoRow(
                        text: "Es ist kein Typ aktiv. Kritz kann so nichts zeigen – aktiviere mindestens einen Eintrag.",
                        icon: "exclamationmark.triangle.fill")
                }
            } header: {
                Label("Was darf erscheinen?", systemImage: "square.grid.2x2")
            } footer: {
                Text("Jeder Typ hat seine eigene Bühne: Sprechblasen unten links, Memes in der Mitte, Zettel oben rechts, Rätsel unten. Die Auswahl wirkt sich auch auf den lokalen Vorrat aus.")
                    .font(.appFont(size: 11))
                    .foregroundStyle(.secondary)
            }

            ForEach(DelightKindGroup.allCases) { group in
                Section {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                        alignment: .leading,
                        spacing: 7) {
                        ForEach(group.kinds) { kind in
                            Toggle(isOn: binding(for: kind)) {
                                HStack(spacing: 7) {
                                    Image(systemName: kind.icon)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 16, alignment: .center)
                                    Text(kind.title)
                                        .font(.appFont(size: 12))
                                        .lineLimit(1)
                                }
                            }
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .help(kind.subtitle)
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text(group.title)
                } footer: {
                    Text(group.subtitle)
                        .font(.appFont(size: 10.5))
                }
            }
        }
    }

    private func binding(for kind: DelightKind) -> Binding<Bool> {
        Binding(
            get: { !settings.data.delight.disabledKinds.contains(kind) },
            set: { isOn in
                var disabled = settings.data.delight.disabledKinds
                if isOn {
                    disabled.removeAll { $0 == kind }
                } else if !disabled.contains(kind) {
                    disabled.append(kind)
                }
                settings.data.delight.disabledKinds = disabled
                engine.settingsDidChange(reschedule: false)
            })
    }
}

// MARK: - Transparenz

private struct DelightAboutSection: View {
    var body: some View {
        Section {
            SettingsInfoRow(
                text: "An DeepSeek gehen ausschließlich Tageszeit, Wochentag, Jahreszeit, der gewählte Ton und die Liste der aktiven Typen. Niemals Kunden-, Projekt-, Datei- oder Rechnungsdaten.",
                icon: "hand.raised.fill")
            SettingsInfoRow(
                text: "DeepSeek erzeugt Texte und Noten, keine Bilder. Für Memes sucht Kritz ein frei lizenziertes Foto bei Openverse (oder als Ausweichlösung bei Picsum) und zeigt den Bildnachweis direkt am Meme sowie auf dem gespeicherten PNG.",
                icon: "photo.on.rectangle")
            SettingsInfoRow(
                text: "Ohne Token, ohne Netz oder bei ausgeschöpftem Budget greift Kritz auf den lokalen Vorrat zurück. Die Einblendungen hören also nicht auf – sie sind dann nur nicht frisch erfunden.",
                icon: "internaldrive")
            SettingsInfoRow(
                text: "Das Monatslimit lässt sich höchstens auf 5,00 ct stellen. Ein Puffer von 0,50 ct bleibt immer unangetastet; die tatsächliche Abrechnung kann durch Cache-Treffer nur günstiger ausfallen.",
                icon: "eurosign.circle")
        } header: {
            Label("Transparenz", systemImage: "checkmark.shield")
        } footer: {
            Text("Preisannahme: deepseek-chat, 0,27 USD pro Million Eingabe-Token (Cache-Miss) und 1,10 USD pro Million Ausgabe-Token. DeepSeek rechnet in US-Dollar ab; „ct“ meint hier US-Cent.")
                .font(.appFont(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }
}
