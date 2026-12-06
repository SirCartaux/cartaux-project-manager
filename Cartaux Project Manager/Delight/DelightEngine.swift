import Foundation
import Observation
import AppKit

// MARK: - Auswahl

/// Die reine Auswahl-Logik, absichtlich ohne Netzwerk, Timer oder UI –
/// so lässt sie sich testen, ohne die halbe App zu starten.
enum DelightSelection {
    static func choose(
        from items: [DelightItem],
        enabledKinds: Set<DelightKind>,
        seenIDs: Set<UUID>,
        lastKind: DelightKind?,
        lastItemID: UUID? = nil
    ) -> DelightItem? {
        let allowed = items.filter { enabledKinds.contains($0.kind) }
        guard !allowed.isEmpty else { return nil }

        // 1. Ungesehene bevorzugen.
        let unseen = allowed.filter { !seenIDs.contains($0.id) }
        var pool = unseen.isEmpty ? allowed : unseen

        // 2. Nicht exakt dasselbe Item zweimal hintereinander.
        let notLastItem = pool.filter { $0.id != lastItemID }
        if !notLastItem.isEmpty { pool = notLastItem }

        // 3. Nach Möglichkeit einen anderen Typ als zuletzt.
        let differentKind = pool.filter { $0.kind != lastKind }
        if !differentKind.isEmpty { pool = differentKind }

        return pool.randomElement()
    }
}

// MARK: - Der Regisseur

/// Der Alltagsversüßer-Regisseur: entscheidet WANN etwas erscheint, WOHER
/// es kommt und WIE VIEL dafür ausgegeben werden darf.
///
/// Bewusst EIN Singleton für die ganze App: Der Zeitplan, der Vorrat und
/// das Budget sind app-weit, nicht fensterweit. Zwei Fenster dürfen nicht
/// gleichzeitig zwei verschiedene Versüßer planen – und das Monatsbudget
/// darf nicht pro Fenster zweimal gelten.
@MainActor
@Observable
final class DelightEngine {
    static let shared = DelightEngine(
        cacheStore: DelightCacheStore(),
        budget: DelightBudgetStore(),
        service: .shared,
        sound: .shared)

    // MARK: Zustand

    private let cacheStore: DelightCacheStore
    let budget: DelightBudgetStore
    private let service: DeepSeekDelightService
    private let sound: DelightSoundPlayer
    private let now: () -> Date

    private(set) var currentShow: DelightShow?
    private(set) var isGenerating = false
    private(set) var generationStatus: String?
    private(set) var lastGenerationSummary: String?
    private(set) var lastError: String?
    private(set) var toast: String?

    private var schedulerTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var started = false
    private var pendingLaunchGreeting = false
    private var generationFailures = 0
    private var nextGenerationAttempt = Date.distantPast

    // MARK: Init

    init(
        cacheStore: DelightCacheStore,
        budget: DelightBudgetStore,
        service: DeepSeekDelightService,
        sound: DelightSoundPlayer,
        now: @escaping () -> Date = Date.init
    ) {
        self.cacheStore = cacheStore
        self.budget = budget
        self.service = service
        self.sound = sound
        self.now = now
        budget.setCap(cents: AppSettingsStore.shared.data.delight.budgetCents)
    }

    // MARK: Einstellungen (nur lesend)

    private var settings: DelightSettings {
        AppSettingsStore.shared.data.delight
    }

    var enabledKinds: [DelightKind] {
        DelightKind.allCases.filter { !settings.disabledKinds.contains($0) }
    }

    var cache: DelightCacheFile { cacheStore.cache }

    var todayShown: Int {
        cacheStore.cache.todayCount(for: now())
    }

    var dailyLimit: Int {
        settings.frequency.dailyLimit
    }

    var unseenStockCount: Int {
        cacheStore.cache.unseenItems(enabledKinds: Set(enabledKinds)).count
    }

    var totalStockCount: Int {
        cacheStore.cache.items(enabledKinds: Set(enabledKinds)).count
    }

    var galleryItems: [DelightItem] {
        cacheStore.cache.galleryItems
    }

    var favoriteCount: Int {
        cacheStore.cache.favorites.count
    }

    /// Der Token-Status wird EINMAL im Hintergrund geladen und hier
    /// beobachtbar gehalten. Die Views fragen also nie den Schlüsselbund
    /// direkt ab (das könnte den Main-Thread blockieren).
    private(set) var hasToken = false
    private(set) var tokenHint: String?

    // MARK: Lebenszyklus

    /// Wird beim Erscheinen des Hauptfensters aufgerufen. Startet den
    /// Zeitplan und versucht EINMAL, den Vorrat im Hintergrund
    /// aufzufüllen. Bewusst kein Polling und kein Dauerlauf: Es gibt genau
    /// einen schlafenden Timer, der nach dem Aufwachen neu entscheidet.
    func start() {
        guard !started else { return }
        started = true
        budget.setCap(cents: settings.budgetCents)
        budget.refreshMonthIfNeeded()
        cacheStore.mutate { $0.pruneDailyCounts(now: now()) }

        guard settings.isEnabled else { return }

        pendingLaunchGreeting = settings.greetOnLaunch && todayShown == 0
        let initialDelay: TimeInterval
        if pendingLaunchGreeting {
            initialDelay = TimeInterval.random(in: 18...38)
        } else {
            // Auch an Tagen, an denen das Hallo schon vorbei ist, soll
            // nach dem Öffnen nicht erst eine halbe Stunde vergehen.
            // Danach gilt wieder der reguläre Rhythmus.
            initialDelay = TimeInterval.random(in: 90...240)
        }
        scheduleNext(after: initialDelay)

        Task { [weak self] in
            await self?.refreshTokenStatus()
            await self?.generateIfUseful(force: false)
        }
    }

    /// Lädt den Token-Status im Hintergrund. Kann gefahrlos mehrfach
    /// gerufen werden; der eigentliche Schlüsselbund-Zugriff passiert in
    /// `DeepSeekDelightService` off-main.
    func refreshTokenStatus() async {
        let key = await service.loadApiKey()
        hasToken = key?.isEmpty == false
        tokenHint = key.flatMap { value in
            value.count >= 8 ? "…" + String(value.suffix(4)) : nil
        }
    }

    /// Beim Schließen des Fensters. Der bereits erzeugte Vorrat bleibt
    /// erhalten; nur der Zeitplan hält an.
    func stop() {
        started = false
        schedulerTask?.cancel()
        schedulerTask = nil
        pendingLaunchGreeting = false
        // Eine noch sichtbare Karte gehört zu einem Fenster, das gerade
        // verschwunden ist. Beim nächsten Öffnen soll nicht die alte
        // Einblendung mit ihrem alten Zeitstempel auftauchen.
        currentShow = nil
        sound.stop()
        sound.stopSpeaking()
    }

    /// Nach Änderungen in den Einstellungen. `reschedule` ist bei
    /// Häufigkeit, Stummschaltung und Master-Schalter sinnvoll; beim
    /// bloßen Umlegen einzelner Typen würde es den nächsten Auftritt
    /// grundlos nach hinten schieben.
    func settingsDidChange(reschedule: Bool = true) {
        budget.setCap(cents: settings.budgetCents)
        if !settings.isEnabled {
            stop()
            if currentShow != nil { dismiss() }
            return
        }
        if !started {
            start()
            return
        }
        if reschedule {
            scheduleNext(after: max(30, settings.frequency.intervalRange.lowerBound / 3))
        }
    }

    // MARK: Zeitplan

    private func scheduleNext(after seconds: TimeInterval) {
        schedulerTask?.cancel()
        let clamped = max(1, seconds)
        schedulerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(clamped))
            guard !Task.isCancelled else { return }
            self?.fireScheduled()
        }
    }

    private func fireScheduled() {
        guard started, settings.isEnabled else { return }
        budget.refreshMonthIfNeeded()

        if settings.isQuiet(at: now()) {
            scheduleNext(after: 20 * 60)
            return
        }
        if todayShown >= dailyLimit {
            // Heute reicht es. Morgen geht es weiter.
            scheduleNext(after: 60 * 60)
            return
        }
        if !NSApp.isActive {
            // Der Nutzer arbeitet gerade woanders. Nicht in eine
            // Präsentation oder einen Vollbild-Export hineinplatzen.
            scheduleNext(after: 4 * 60)
            return
        }
        if currentShow != nil {
            scheduleNext(after: 2 * 60)
            return
        }

        let reason: DelightShow.Reason = pendingLaunchGreeting ? .launch : .scheduled
        pendingLaunchGreeting = false
        showNext(reason: reason)
        scheduleNext(after: settings.frequency.nextInterval())
    }

    // MARK: Anzeigen

    /// Zeigt sofort einen Versüßer – für den Knopf in den Einstellungen
    /// oder die Galerie. Eine bereits sichtbare Karte wird ersetzt.
    func triggerNow() {
        guard settings.isEnabled else {
            lastError = "Die Alltagsversüßer sind ausgeschaltet."
            showToast("Kritz ist ausgeschaltet – erst in den Einstellungen aktivieren.")
            return
        }
        if currentShow != nil {
            currentShow = nil
        }
        showNext(reason: .manual)
    }

    /// Zeigt gezielt einen Typ (Vorschau in der Galerie).
    func preview(kind: DelightKind) {
        guard settings.isEnabled else {
            lastError = "Die Alltagsversüßer sind ausgeschaltet."
            showToast("Kritz ist ausgeschaltet – erst in den Einstellungen aktivieren.")
            return
        }
        let context = makeContext()
        let existing = cacheStore.cache.items.first { $0.kind == kind }
        let item = existing ?? DelightOfflineLibrary.items(
            for: kind,
            context: context,
            avoiding: Set(cacheStore.cache.seenTexts),
            now: now()).first
        guard let item else {
            lastError = "Für diesen Typ gibt es gerade keinen Versüßer."
            return
        }
        if currentShow != nil { currentShow = nil }
        show(item: item, reason: .manual)
    }

    /// Zeigt ein bestimmtes Item (aus der Galerie).
    func show(item: DelightItem, reason: DelightShow.Reason = .manual) {
        guard currentShow == nil || reason != .scheduled else { return }
        if currentShow != nil { currentShow = nil }
        currentShow = DelightShow(item: item, reason: reason)
        cacheStore.mutate { cache in
            _ = cache.markShown(item, now: now())
            cache.pruneDailyCounts(now: now())
        }
        if settings.playSounds {
            sound.playChime()
        }
        // Nach dem Anzeigen prüfen, ob der Vorrat bald leer ist. Das
        // passiert im Hintergrund und blockiert die Karte nicht.
        Task { [weak self] in
            await self?.generateIfUseful(force: false)
        }
    }

    private func showNext(reason: DelightShow.Reason) {
        let enabled = Set(enabledKinds)
        guard !enabled.isEmpty else {
            lastError = "Alle Versüßer-Typen sind ausgeschaltet. Aktiviere mindestens einen Typ in den Einstellungen."
            return
        }
        let context = makeContext()
        let lastItemID = cacheStore.cache.history.last?.itemID

        let aiChoice = DelightSelection.choose(
            from: cacheStore.cache.items,
            enabledKinds: enabled,
            seenIDs: Set(cacheStore.cache.seenIDs),
            lastKind: cacheStore.cache.lastShownKind,
            lastItemID: lastItemID)

        let item = aiChoice ?? DelightOfflineLibrary.next(
            kinds: enabledKinds,
            context: context,
            avoiding: Set(cacheStore.cache.seenTexts),
            differentFrom: cacheStore.cache.lastShownKind,
            now: now())

        guard let item else {
            lastError = "Kritz hat gerade nichts Passendes gefunden. Beim nächsten Mal wieder."
            return
        }
        show(item: item, reason: reason)
    }

    /// Schließt die aktuelle Karte. `loved` setzt zusätzlich das Herz in
    /// der Merkliste – so kann man einen guten Moment mit einem Klick
    /// behalten, statt ihn nur wegzuklicken.
    func dismiss(reaction: DelightReaction? = nil) {
        guard let show = currentShow else { return }
        if reaction == .loved {
            cacheStore.mutate { cache in
                cache.setReaction(.loved, for: show.item.id)
                if !cache.favorites.contains(show.item.id) {
                    cache.toggleFavorite(show.item)
                }
            }
        }
        sound.stopSpeaking()
        currentShow = nil
    }

    func autoDismiss(showID: UUID) {
        guard currentShow?.id == showID else { return }
        dismiss()
    }

    // MARK: Merkliste

    func toggleFavorite(_ item: DelightItem) {
        let wasFavorite = cacheStore.cache.favorites.contains(item.id)
        cacheStore.mutate { $0.toggleFavorite(item) }
        showToast(wasFavorite ? "Aus der Merkliste entfernt" : "Gemerkt. Kritz freut sich.")
    }

    func isFavorite(_ item: DelightItem) -> Bool {
        cacheStore.cache.favorites.contains(item.id)
    }

    func clearHistory() {
        cacheStore.mutate { $0.clearHistory() }
        showToast("Verlauf geleert.")
    }

    // MARK: Aktionen der Karte

    func speak(_ item: DelightItem) {
        sound.speak(item.plainText)
    }

    func playMelody(_ item: DelightItem) {
        let notes = item.notes.isEmpty ? ["C4", "E4", "G4", "C5"] : item.notes
        sound.play(notes: notes)
    }

    func stopAudio() {
        sound.stop()
        sound.stopSpeaking()
    }

    func copyText(_ item: DelightItem) {
        DelightImageExporter.copyTextToPasteboard(item.plainText)
        showToast("Text kopiert.")
    }

    func copyMeme(_ item: DelightItem, photo: DelightPhotoAsset?) {
        DelightImageExporter.copyImageToPasteboard(item: item, photo: photo)
        showToast("Meme in die Zwischenablage kopiert.")
    }

    func saveMeme(_ item: DelightItem, photo: DelightPhotoAsset?) {
        do {
            let url = try DelightImageExporter.saveToDownloads(item: item, photo: photo)
            showToast("Meme gespeichert: \(url.lastPathComponent)")
        } catch {
            lastError = error.localizedDescription
            showToast("Speichern fehlgeschlagen.")
        }
    }

    // MARK: Erzeugen

    /// Holt eine neue Portion von DeepSeek. `force` überspringt die
    /// Vorrats-Schwelle (für den Knopf in den Einstellungen).
    func generateIfUseful(force: Bool) async {
        guard !isGenerating else { return }
        guard settings.isEnabled else {
            if force {
                lastError = "Die Alltagsversüßer sind ausgeschaltet."
                showToast("Kritz ist ausgeschaltet – erst in den Einstellungen aktivieren.")
            }
            return
        }
        guard !enabledKinds.isEmpty else {
            if force { lastError = "Aktiviere zuerst mindestens einen Versüßer-Typ." }
            return
        }
        let apiKey = await service.loadApiKey()
        await refreshTokenStatus()
        guard let apiKey, !apiKey.isEmpty else {
            if force {
                lastError = "Kein DeepSeek-Token hinterlegt. Kritz nutzt den lokalen Vorrat."
                showToast("Kein DeepSeek-Token hinterlegt – Kritz nutzt den lokalen Vorrat.")
            }
            return
        }

        budget.refreshMonthIfNeeded()
        budget.setCap(cents: settings.budgetCents)

        if budget.isExhausted {
            lastError = "Das Monatsbudget ist aufgebraucht. Kritz nutzt bis zum Monatswechsel den lokalen Vorrat."
            return
        }

        let currentTime = now()
        if !force {
            if unseenStockCount >= 3 { return }
            if currentTime < nextGenerationAttempt { return }
            if let last = cacheStore.cache.lastGeneratedAt,
               currentTime.timeIntervalSince(last) < 20 * 60 {
                return
            }
        }

        let context = makeContext()
        let count = DelightPromptBuilder.batchCount(for: enabledKinds)
        guard count > 0 else { return }
        let prompt = DelightPromptBuilder.makePrompt(context: context, count: count)

        // Harte Budgetprüfung VOR der Anfrage. Die Ausgabelänge wird aus
        // dem Restbudget abgeleitet; mehr als das darf das Modell nicht
        // schreiben. Damit ist die 5-Cent-Grenze keine Absichtserklärung,
        // sondern eine Rechengrenze.
        let affordable = budget.affordableOutputTokens(inputTokens: prompt.estimatedInputTokens)
        let maxOutput = min(2_200, affordable)
        guard maxOutput >= 300 else {
            lastError = "Das Monatsbudget reicht nicht mehr für eine neue KI-Portion. Kritz nutzt den lokalen Vorrat."
            return
        }
        let reservation = budget.reservationMicros(
            inputTokens: prompt.estimatedInputTokens,
            maxOutputTokens: maxOutput)
        guard reservation <= budget.remainingMicros else {
            lastError = "Das Monatsbudget reicht nicht mehr für eine neue KI-Portion. Kritz nutzt den lokalen Vorrat."
            return
        }

        isGenerating = true
        generationStatus = "Kritz denkt nach …"
        lastError = nil
        defer {
            isGenerating = false
            generationStatus = nil
        }

        do {
            let batch = try await service.generate(prompt: prompt, maxOutputTokens: maxOutput)
            let cost = budget.record(
                promptTokens: batch.usage.promptTokens,
                completionTokens: batch.usage.completionTokens,
                cacheHitTokens: batch.usage.cacheHitTokens)

            cacheStore.mutate { cache in
                cache.add(items: batch.items)
                cache.lastGeneratedAt = currentTime
                cache.lastAttemptAt = currentTime
            }
            generationFailures = 0
            nextGenerationAttempt = .distantPast
            lastGenerationSummary = "\(batch.items.count) Versüßer für \(DelightFormat.cents(cost))"
            showToast("\(batch.items.count) neue Versüßer von DeepSeek · \(DelightFormat.cents(cost))")
        } catch {
            generationFailures += 1
            let backoffMinutes: [Double] = [10, 30, 120, 360, 1_440]
            let index = min(generationFailures - 1, backoffMinutes.count - 1)
            nextGenerationAttempt = currentTime.addingTimeInterval(backoffMinutes[index] * 60)
            cacheStore.mutate { $0.lastAttemptAt = currentTime }

            if let delightError = error as? DeepSeekDelightError {
                lastError = delightError.errorDescription
            } else {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Verbindungstest

    func testConnection() async -> String {
        await refreshTokenStatus()
        do {
            let message = try await service.testConnection()
            lastError = nil
            return message
        } catch {
            let message = (error as? DeepSeekDelightError)?.errorDescription ?? error.localizedDescription
            lastError = message
            return message
        }
    }

    func saveToken(_ token: String?) {
        service.save(apiKey: token)
        hasToken = service.hasKey
        tokenHint = service.keyHint
        generationFailures = 0
        nextGenerationAttempt = .distantPast
        lastError = nil
    }

    func clearError() {
        lastError = nil
    }

    // MARK: Toast

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    // MARK: Kontext

    private func makeContext() -> DelightContext {
        DelightContext.current(
            tone: settings.tone,
            enabledKinds: enabledKinds,
            todayCount: todayShown,
            stockCount: unseenStockCount,
            date: now())
    }
}
