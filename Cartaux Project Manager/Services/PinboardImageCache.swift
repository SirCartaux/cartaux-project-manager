import AppKit
// NEU (asynchrones Vorladen, siehe `preload(urls:)` unten): Für das
// erzwungene Dekodieren im Hintergrund via `CGImageSource`.
import ImageIO

/// NEU: Zentraler Cache für bereits von der Platte geladene Pinnwand-
/// Bilder (sowohl `PinboardImage`s als auch Hintergründe).
///
/// Hintergrund/Bugfix: `ClientPinboardView.PinboardImageView.body` rief
/// bisher bei JEDER Neuauswertung `NSImage(contentsOfFile:)` auf. Während
/// einer laufenden Verschiebe-Geste ändert sich der rein lokale `@State
/// dragTranslation`-Wert bei JEDEM `mouseDragged`-Event (siehe
/// PinboardImageInteractionView) – das wertet `body` entsprechend oft neu
/// aus und hat damit die Bilddatei bei jeder einzelnen Mausbewegung neu
/// von der Platte gelesen UND dekodiert. Bei normal großen Fotos war das
/// teuer genug, um das Verschieben spürbar (~8fps) ruckeln zu lassen.
///
/// Mit diesem Cache passiert das Lesen+Dekodieren nur noch EINMAL pro
/// Datei; alle weiteren `image(at:)`-Aufrufe für dieselbe Datei sind ein
/// simpler Dictionary-Lookup.
///
/// NEU (Bugfix "Ruckler beim Anklicken eines Kunden"): Beim ALLERERSTEN
/// Anzeigen einer Pinnwand war der Cache zwangsläufig noch leer – das
/// Lesen+Dekodieren ALLER Bilder dieses Kunden passierte dadurch
/// synchron auf dem Main Thread, mitten im ersten Layout-/Render-Durchlauf
/// nach dem Kundenklick. Genau das war der sichtbare kurze Hänger beim
/// Umschalten. Deshalb gibt es jetzt zusätzlich `preload(urls:)`, das
/// dieselbe Arbeit vorab und ASYNCHRON auf einer Hintergrund-Queue
/// erledigt – `ClientPinboardView` zeigt solange nur ein Lade-Overlay und
/// baut die eigentliche Leinwand erst danach auf (siehe dort
/// `pinboardCanvas`/`pinboardLoadingOverlay`).
nonisolated final class PinboardImageCache: @unchecked Sendable {
    static let shared = PinboardImageCache()

    /// Obergrenze für die dekodierten Bitmaps (Bytes). 384 MB reichen für
    /// eine übliche Pinnwand locker aus und halten den Speicherbedarf
    /// trotzdem im Rahmen.
    private static let cacheByteLimit = 384 * 1024 * 1024

    /// `decodeOverride` ist ausschließlich für Tests: Damit lässt sich ein
    /// Decode kontrolliert blockieren, um die Generationenprüfung zu prüfen.
    init(store: DecodedImageStore = DecodedImageStore(costLimit: PinboardImageCache.cacheByteLimit),
         decodeOverride: (@Sendable (URL) -> NSImage?)? = nil) {
        self.store = store
        self.decodeOverride = decodeOverride
    }

    private let decodeOverride: (@Sendable (URL) -> NSImage?)?

    private func decodeImage(at url: URL) -> DecodedImage? {
        if let decodeOverride {
            guard let image = decodeOverride(url) else { return nil }
            return DecodedImage(image: image, byteCost: Self.cost(of: image))
        }
        return Self.loadFromDisk(at: url)
    }

    private static func cost(of image: NSImage) -> Int {
        if let rep = image.representations.first {
            return max(1, rep.pixelsWide * rep.pixelsHigh * 4)
        }
        return max(1, Int(image.size.width * image.size.height) * 4)
    }

    /// Begrenzter Speicher. Bewusst KEIN `NSCache`: Dessen Verdrängung ist
    /// nicht deterministisch (Speicherdruck), und der Cache-Vertrag
    /// (Treffer nach dem Vorladen) wäre damit nicht prüfbar. Die harte
    /// Byte-Grenze erfüllt dieselbe Aufgabe nachvollziehbar.
    private let store: DecodedImageStore

    // NEU: Eigene, serielle Queue fürs Dekodieren. Seriell statt parallel,
    // damit bei einem Kunden mit vielen Bildern nicht gleichzeitig ein
    // Dutzend großer Bitmaps entsteht (Speicherspitzen).
    private let preloadQueue = DispatchQueue(label: "com.cartaux.pinboardImageCache.preload", qos: .userInitiated)

    /// Synchronisiert Negativliste, Generationen und Zusammenlegung.
    private let stateLock = NSLock()

    /// Pro Pfad eine Generation. `invalidate` erhöht sie; ein Decode, der
    /// für eine ÄLTERE Generation läuft, darf weder cachen noch als
    /// aktueller Stand gelten.
    private var generations: [String: UInt64] = [:]
    /// Negativliste mit Generation: Ein alter Fehlschlag darf einen
    /// inzwischen ersetzten Pfad nicht erneut blockieren.
    private var failedGeneration: [String: UInt64] = [:]

    private struct FlightKey: Hashable {
        let path: String
        let generation: UInt64
    }

    private var inFlight: [FlightKey: [CheckedContinuation<NSImage?, Never>]] = [:]

    private static let failedPathLimit = 4096

    /// Diagnosezähler: Wie viele echte Dekodiervorgänge liefen? Damit lässt
    /// sich prüfen, dass ein Body-Lookup NIE dekodiert und dass parallele
    /// identische Anfragen sich die Arbeit teilen.
    private var decodeCountStorage = 0
    var decodeCount: Int { stateLock.lock(); defer { stateLock.unlock() }; return decodeCountStorage }

    /// Zählt Invalidierungen. Ansichten, deren Dateiname sich beim Ersetzen
    /// NICHT ändert (feste Hintergrund-Dateinamen), binden ihre Lade-Task an
    /// diesen Wert und versuchen es nach einer Invalidierung erneut.
    private var invalidationCountStorage = 0
    var invalidationCount: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return invalidationCountStorage
    }

    // MARK: - Reiner Speicher-Lookup (NIE Dateisystem)

    /// Liefert das bereits dekodierte Bild – ausschließlich aus dem
    /// Speicher. Diese Methode ist die EINZIGE, die aus einem `body`
    /// heraus aufgerufen werden darf: kein Dateizugriff, keine Dekodierung,
    /// kein Warten.
    func cachedImage(at url: URL) -> NSImage? {
        store.image(for: url.path)
    }

    /// Cache-only readiness check for the first frame of a customer switch.
    /// Never reads files or queues decoding; an empty board is ready too.
    func containsAll(_ urls: [URL]) -> Bool {
        urls.allSatisfy { store.image(for: $0.path) != nil }
    }

    /// Ist bekannt, dass die Datei in ihrer AKTUELLEN Generation nicht
    /// ladbar ist? Verhindert, dass jeder Body-Durchlauf denselben
    /// gescheiterten Decode erneut auslöst. `invalidate(url:)` macht den
    /// Zustand wieder unbekannt.
    func isKnownFailure(at url: URL) -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        let path = url.path
        return failedGeneration[path] == (generations[path] ?? 0)
    }

    // MARK: - Asynchrones Laden

    /// Lädt und dekodiert ein Bild auf der seriellen Hintergrund-Queue.
    /// Identische parallele Anfragen teilen sich die Arbeit; ein negatives
    /// Ergebnis wird für die aktuelle Generation gecacht. Der Aufrufer darf
    /// die zurückgegebene `NSImage` anschließend im Speicher halten und in
    /// seinem eigenen `@State` anzeigen.
    func loadImage(at url: URL) async -> NSImage? {
        let path = url.path
        if let cached = store.image(for: path) { return cached }

        return await withCheckedContinuation { continuation in
            var startDecode = false
            stateLock.lock()
            let generation = generations[path] ?? 0
            // Zweite Prüfung unter dem Lock.
            if let cached = store.image(for: path) {
                stateLock.unlock()
                continuation.resume(returning: cached)
                return
            }
            if failedGeneration[path] == generation {
                stateLock.unlock()
                continuation.resume(returning: nil)
                return
            }
            let key = FlightKey(path: path, generation: generation)
            if inFlight[key] != nil {
                inFlight[key]?.append(continuation)
            } else {
                inFlight[key] = [continuation]
                startDecode = true
                decodeCountStorage &+= 1
            }
            stateLock.unlock()

            if startDecode {
                NavigationSignpost.event("pinboardDecodeRequested")
                preloadQueue.async { [self] in
                    let decoded = decodeImage(at: url)
                    finishDecode(key: key, decoded: decoded)
                }
            }
        }
    }

    private func finishDecode(key: FlightKey, decoded: DecodedImage?) {
        stateLock.lock()
        let waiters = inFlight.removeValue(forKey: key) ?? []
        // Nur ein Decode der AKTUELLEN Generation darf den Cache (und die
        // Negativliste) verändern. Ältere Aufträge schließen ihre Wartenden
        // sauber ab, überschreiben aber nichts.
        let isCurrent = (generations[key.path] ?? 0) == key.generation
        if isCurrent {
            if decoded != nil {
                failedGeneration[key.path] = nil
            } else if failedGeneration.count < Self.failedPathLimit {
                failedGeneration[key.path] = key.generation
            }
        }
        stateLock.unlock()

        if isCurrent, let decoded {
            store.insert(decoded.image, for: key.path, cost: decoded.byteCost)
        }
        for waiter in waiters { waiter.resume(returning: decoded?.image) }
    }

    /// Lädt alle übergebenen Dateien vorab und legt sie im Cache ab.
    /// Bereits gecachte Dateien werden übersprungen, nicht ladbare einfach
    /// (negativ) vermerkt. Läuft über dieselbe Zusammenlegung wie
    /// `loadImage(at:)`, damit Vorladen und Ansicht sich nicht doppeln.
    func preload(urls: [URL]) async {
        guard !urls.isEmpty else { return }
        for url in urls {
            if Task.isCancelled { return }
            if cachedImage(at: url) != nil { continue }
            if isKnownFailure(at: url) { continue }
            _ = await loadImage(at: url)
        }
    }

    /// Entfernt einen einzelnen Eintrag aus Cache UND Negativliste und
    /// erhöht die Generation des Pfads. Ein bereits laufender Decode der
    /// alten Generation kann danach weder das neue Bild überschreiben noch
    /// einen neuen Fehlversuch negativ belegen.
    func invalidate(url: URL) {
        let path = url.path
        store.remove(path)
        stateLock.lock()
        generations[path, default: 0] &+= 1
        failedGeneration[path] = nil
        invalidationCountStorage &+= 1
        stateLock.unlock()
    }

    // MARK: - Laden von der Platte

    /// NEU (herausgezogen aus `image(at:)`, damit `preload(urls:)`
    /// exakt denselben Lade-Weg verwendet).
    ///
    /// WICHTIG – warum `CGImageSource` statt schlicht
    /// `NSImage(contentsOfFile:)`: `NSImage` lädt "faul" (lazy). Der
    /// Initializer liest im Wesentlichen nur die Metadaten; die teure
    /// eigentliche DEKODIERUNG passiert erst, wenn das Bild zum ersten Mal
    /// tatsächlich gezeichnet wird – und das wäre wieder auf dem Main
    /// Thread, also genau der Ruckler, den das Vorladen verhindern soll.
    /// `kCGImageSourceShouldCacheImmediately` erzwingt die Dekodierung
    /// dagegen sofort, hier also noch auf der Hintergrund-Queue.
    ///
    /// Die Punktgröße des erzeugten `NSImage` entspricht der PIXEL-Größe
    /// der Datei. Für die Pinnwand ist das unkritisch: Bilder werden über
    /// `.resizable().aspectRatio(contentMode: .fit)` in einen festen
    /// `frame` gelegt (siehe `PinboardImageView`), der Hintergrund über
    /// `.fill` auf `Pinboard.canvasSize` – in beiden Fällen zählt nur das
    /// Seitenverhältnis, nicht die intrinsische Punktgröße.
    private static func loadFromDisk(at url: URL) -> DecodedImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            // Fallback auf den alten Weg (z.B. Formate, für die ImageIO
            // keine Quelle anlegen kann) – lieber spät dekodiert als gar
            // nicht angezeigt.
            return NSImage(contentsOfFile: url.path).map { DecodedImage(image: $0, byteCost: 0) }
        }

        // NEU (Performance/Speicher): `...ThumbnailAtIndex` statt
        // `...ImageAtIndex`. Trotz des Namens ist das der übliche Weg zum
        // Herunterskalieren beim Dekodieren ("downsampling"): Mit
        // `CreateThumbnailFromImageAlways` liefert ImageIO das VOLLE Bild,
        // aber auf `ThumbnailMaxPixelSize` begrenzt – und dekodiert dabei
        // gar nicht erst in voller Auflösung.
        //
        // Warum das viel ausmacht: Ein Foto aus einer aktuellen Kamera hat
        // gut und gerne 6000×4000 Pixel = ~96 MB dekodiert. Auf der
        // Pinnwand wird ein Bild aber mit maximal 220pt Grundgröße gezeigt
        // (siehe `PinboardImageView`), selbst bei der höchstmöglichen
        // Vergrößerung (30x, siehe `ProjectManager.adjustPinboardImageScale`)
        // also mit 6600pt ≈ 13.200 Pixel auf einem Retina-Display – und
        // dort ist ohnehin die `.drawingGroup()`-Rasterisierung der
        // begrenzende Faktor, nicht die Quellauflösung.
        //
        // 4096 ist bewusst großzügig gewählt (deutlich über der üblichen
        // Anzeigegröße), damit auch starkes Heranzoomen weiterhin scharf
        // aussieht. Wer lieber noch weniger Speicher/Ladezeit möchte: Wert
        // verkleinern (z.B. 2048). Bilder, die ohnehin kleiner sind,
        // werden nie hochskaliert.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOfFile: url.path).map { DecodedImage(image: $0, byteCost: 0) }
        }

        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        return DecodedImage(image: image, byteCost: cgImage.height * cgImage.bytesPerRow)
    }

    /// NEU: Maximale Kantenlänge (in Pixeln), auf die beim Laden
    /// heruntergerechnet wird – siehe ausführliche Begründung in
    /// `loadFromDisk(at:)`.
    private static let maxPixelSize = 4096

    /// NEU: Bild plus die Größe seiner dekodierten Bitmap in Bytes –
    /// Letztere wird als `cost` an `NSCache` durchgereicht, damit
    /// `totalCostLimit` (siehe oben) überhaupt greifen kann.
    private struct DecodedImage {
        let image: NSImage
        let byteCost: Int
    }
}

// MARK: - Deterministischer, begrenzter Bildspeicher

/// Kleiner Speicher mit harter Byte-Grenze und FIFO-Verdrängung.
///
/// Bewusst kein `NSCache`: Dessen Verdrängung hängt von Speicherdruck ab
/// und ist damit weder für die Anzeige noch für Tests ein verlässlicher
/// Vertrag. Die Byte-Grenze hält den Speicherbedarf genauso im Rahmen.
nonisolated final class DecodedImageStore: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: NSImage] = [:]
    private var costs: [String: Int] = [:]
    private var order: [String] = []
    private var head = 0
    private var totalCost = 0
    private let costLimit: Int

    init(costLimit: Int) {
        self.costLimit = max(1, costLimit)
    }

    func image(for key: String) -> NSImage? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    func contains(_ key: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return values[key] != nil
    }

    func insert(_ image: NSImage, for key: String, cost: Int) {
        lock.lock(); defer { lock.unlock() }
        if let oldCost = costs[key] {
            totalCost -= oldCost
            order.removeAll { $0 == key }
            // Nach einem Eingriff in das Präfix ist `head` nicht mehr
            // verlässlich; konservativ neu aufsetzen (der Durchlauf
            // überspringt bereits verdämmte Einträge über `costs`).
            head = 0
        }
        values[key] = image
        costs[key] = max(0, cost)
        totalCost += max(0, cost)
        order.append(key)

        // FIFO-Verdrängung, amortisiert O(1): `head` läuft vorwärts, der
        // Präfix wird erst bei Gelegenheit abgeschnitten.
        while totalCost > costLimit, head < order.count {
            let evicted = order[head]
            head += 1
            guard let cost = costs.removeValue(forKey: evicted) else { continue }
            totalCost -= cost
            values[evicted] = nil
        }
        if head > 1024 && head * 2 > order.count {
            order.removeFirst(head)
            head = 0
        }
    }

    func remove(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        if let cost = costs.removeValue(forKey: key) { totalCost -= cost }
        values[key] = nil
        // Auch den Reihenfolge-Eintrag entfernen: Sonst könnte ein später
        // erneut eingefügter Wert über den alten Eintrag vorzeitig
        // verdrängt werden.
        order.removeAll { $0 == key }
        head = 0
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        values.removeAll()
        costs.removeAll()
        order.removeAll()
        head = 0
        totalCost = 0
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return values.count
    }

    var byteCost: Int {
        lock.lock(); defer { lock.unlock() }
        return totalCost
    }
}
