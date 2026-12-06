import SwiftUI
import Observation
import AppKit
import ImageIO

/// App-weiter, begrenzter Cache für Kunden-Icons.
///
/// Die Icons liegen als PNG im App-Support-Ordner (kein Security-Scope
/// nötig, siehe `FileSystemService.saveClientIcon`). Der Pfad enthält eine
/// frisch erzeugte UUID – ein ausgetauschtes Icon bekommt also automatisch
/// einen neuen Pfad und damit einen neuen Cache-Schlüssel.
///
/// WICHTIG (Performance): `cachedImage(for:)` ist ein reiner
/// Speicher-Lookup. Dekodiert wird ausschließlich in `loadImage(path:)`
/// (asynchron) bzw. im Start-Vorladen – niemals im `body`.
nonisolated final class ClientIconCache: @unchecked Sendable {

    static let shared = ClientIconCache()

    /// Icons werden nur in der tatsächlich nötigen Auflösung gehalten:
    /// 256 px reichen für die Sidebar und das Start-Overlay auch auf
    /// Retina-Displays deutlich aus und vermeiden, dass ein großes
    /// Ausgangs-PNG in voller Auflösung im Speicher bleibt.
    private static let maxPixelSize = 256
    private static let cacheByteLimit = 64 * 1024 * 1024

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "com.cartaux.clientIconCache", qos: .utility)
    private let stateLock = NSLock()
    private var failedPaths: Set<String> = []
    private var inFlight: [String: [CheckedContinuation<NSImage?, Never>]] = [:]

    /// Diagnosezähler für die Tests (Body-Lookup vs. echter Decode).
    private var decodeCountStorage = 0
    var decodeCount: Int {
        stateLock.lock(); defer { stateLock.unlock() }
        return decodeCountStorage
    }

    init() {
        cache.countLimit = 512
        cache.totalCostLimit = Self.cacheByteLimit
    }

    /// Reiner Speicher-Lookup (kein Dateizugriff). Ein leerer Pfad liefert
    /// sofort `nil`, ohne das Dateisystem zu berühren.
    func cachedImage(for path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        return cache.object(forKey: path as NSString)
    }

    func isKnownFailure(for path: String) -> Bool {
        guard !path.isEmpty else { return true }
        stateLock.lock(); defer { stateLock.unlock() }
        return failedPaths.contains(path)
    }

    /// Lädt und dekodiert ein Icon im Hintergrund. Identische parallele
    /// Anfragen teilen die Arbeit; ein negatives Ergebnis wird gecacht,
    /// damit ein ungültiger Pfad nicht dauerhaft neu versucht wird.
    func loadImage(path: String) async -> NSImage? {
        guard !path.isEmpty else { return nil }
        let key = path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        if isKnownFailure(for: path) { return nil }

        return await withCheckedContinuation { continuation in
            var startDecode = false
            stateLock.lock()
            if let cached = cache.object(forKey: key) {
                stateLock.unlock()
                continuation.resume(returning: cached)
                return
            }
            if failedPaths.contains(path) {
                stateLock.unlock()
                continuation.resume(returning: nil)
                return
            }
            if inFlight[path] != nil {
                inFlight[path]?.append(continuation)
            } else {
                inFlight[path] = [continuation]
                startDecode = true
                decodeCountStorage &+= 1
            }
            stateLock.unlock()

            if startDecode {
                queue.async { [self] in
                    let image = Self.decode(path)
                    finish(path: path, image: image)
                }
            }
        }
    }

    /// Synchrones Vorladen – wird ausschließlich vom `StartupPreloader` auf
    /// einer Hintergrund-Queue aufgerufen. Füllt DENSELBEN Cache, den die
    /// Anzeige liest.
    func warmUp(paths: [String]) {
        for path in paths where !path.isEmpty {
            if cachedImage(for: path) != nil { continue }
            if isKnownFailure(for: path) { continue }
            let image = Self.decode(path)
            if let image {
                stateLock.lock()
                failedPaths.remove(path)
                stateLock.unlock()
                cache.setObject(image, forKey: path as NSString, cost: Self.cost(of: image))
            } else {
                stateLock.lock()
                failedPaths.insert(path)
                stateLock.unlock()
            }
        }
    }

    private func finish(path: String, image: NSImage?) {
        stateLock.lock()
        let waiters = inFlight.removeValue(forKey: path) ?? []
        if image != nil {
            failedPaths.remove(path)
        } else {
            failedPaths.insert(path)
        }
        stateLock.unlock()

        if let image {
            cache.setObject(image, forKey: path as NSString, cost: Self.cost(of: image))
        }
        for waiter in waiters { waiter.resume(returning: image) }
    }

    private static func cost(of image: NSImage) -> Int {
        if let rep = image.representations.first {
            return max(1, rep.pixelsWide * rep.pixelsHigh * 4)
        }
        return max(1, Int(image.size.width * image.size.height) * 4)
    }

    /// Dekodiert das PNG heruntergerechnet auf `maxPixelSize` und erzwingt
    /// die Dekodierung noch auf diesem Worker.
    private static func decode(_ path: String) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOfFile: path)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return NSImage(cgImage: cgImage,
                           size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(contentsOfFile: path)
    }
}

/// Hält das geladene Icon EINER Zeile und veröffentlicht es nur für den
/// Pfad, für den es geladen wurde.
///
/// ⚠️ WARUM EIN EIGENER TYP: Vorher lag das geladene Bild als `@State` in
/// der View. Bei gleicher Zeilenidentität (derselbe Kunde, neues Icon)
/// überlebte es den Pfadwechsel und wurde weiter angezeigt, weil die neue
/// `.task(id:)` bei bereits geladenem Bild sofort zurückkehrte. Hier ist
/// der Pfad Teil des Zustands – und der Pfadwechsel-Fall ist testbar.
@MainActor
@Observable
final class ClientIconLoader {
    private let cache: ClientIconCache
    private(set) var loadedPath: String?
    private(set) var loadedImage: NSImage?
    /// Monotone Anfrage-Generation: Ein verspätetes Ergebnis für einen
    /// früheren Pfad darf den aktuellen Zustand nicht überschreiben.
    private var generation: UInt64 = 0

    init(cache: ClientIconCache = .shared) {
        self.cache = cache
    }

    /// Das anzuzeigende Bild: nur der zum AKTUELLEN Pfad passende lokale
    /// Wert, sonst ein reiner Speicher-Lookup (nie Dateisystem).
    func image(for path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        if loadedPath == path, let loadedImage { return loadedImage }
        return cache.cachedImage(for: path)
    }

    /// Lädt das Icon für `path`. Ein bereits geladenes Bild eines ANDEREN
    /// Pfades wird zuerst verworfen; leere Pfade zeigen sofort den
    /// Fallback.
    func load(path: String) async {
        generation &+= 1
        let request = generation
        if loadedPath != path {
            loadedImage = nil
            loadedPath = nil
        }
        guard !path.isEmpty else { return }
        // Cache-Treffer: sofort übernehmen UND als aktuellen Pfad merken.
        if let cached = image(for: path) {
            loadedImage = cached
            loadedPath = path
            return
        }
        guard let image = await cache.loadImage(path: path) else { return }
        guard Self.shouldPublish(request: request, current: generation,
                                  isCancelled: Task.isCancelled) else { return }
        loadedImage = image
        loadedPath = path
    }

    /// Reine Entscheidung, ob ein Ladeergebnis noch veröffentlicht werden
    /// darf (testbar, ohne Task-Kontext).
    nonisolated static func shouldPublish(request: UInt64, current: UInt64,
                                          isCancelled: Bool) -> Bool {
        !isCancelled && request == current
    }
}

/// Kleines, quadratisches Icon eines Kunden (aus einem vom Nutzer
/// ausgewählten PNG, siehe SidebarView.selectClientIcon /
/// ProjectManager.setClientIcon). Wird in der Sidebar-Zeile VOR den
/// Farb-Tags (TagDotView, siehe ClientTagColor.swift) angezeigt.
///
/// Lädt bewusst direkt aus einer Datei statt über SwiftUIs
/// `Image(_:)`-Asset-Katalog-Initializer, da der Pfad zur Laufzeit aus dem
/// App-Support-Verzeichnis kommt (kein Asset-Katalog-Eintrag).
struct ClientIconView: View {
    let path: String
    var diameter: CGFloat = 16

    /// NEU (2026-10-03): Zeichen, das gezeigt wird, wenn unter `path` KEINE
    /// Datei (mehr) liegt – z. B. der Anfangsbuchstabe des Kundennamens.
    var fallbackLetter: String? = nil

    /// Farbe der Ersatzfläche (die Tag-Farbe des Kunden, siehe `SidebarView`).
    var fallbackColor: Color = .secondary

    /// GEÄNDERT (Performance): Das dekodierte Icon wird asynchron geladen
    /// und lokal gehalten. Der Body liest ausschließlich den Speicher-Cache
    /// – bei einem kalten Cache erscheint sofort die Initiale/Ersatzfläche,
    /// das Icon folgt, sobald es fertig ist.
    @State private var loader = ClientIconLoader()

    /// NEU (Startup-Preload, 2026-09-29): Lädt die übergebenen Icon-Dateien
    /// VORAB in denselben Zwischenspeicher – damit die Seitenleiste direkt
    /// nach dem Start Icons zeigt. Wird vom `StartupPreloader` aus dem
    /// Hintergrund aufgerufen.
    static func warmUp(paths: [String]) {
        ClientIconCache.shared.warmUp(paths: paths)
    }

    var body: some View {
        // ⚠️ Die GRÖSSE steht bewusst AUSSERHALB der Fallunterscheidung: Ein
        // Kunde mit (kaputtem) Bild muss genauso viel Platz einnehmen wie einer
        // ohne – sonst rutscht die ganze Zeile (siehe `fallbackLetter`).
        Group {
            if let nsImage = loader.image(for: path) {
                // Reihenfolge wie zuvor: erst skalieren, dann auf die Zielgröße
                // festlegen, dann beschneiden – nur SO sitzt der abgerundete
                // Rahmen des Symbols exakt auf der Kachel.
                Image(nsImage: nsImage)
                    .smoothlyScaled()
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: diameter, height: diameter)
                    .clipShape(RoundedRectangle(cornerRadius: diameter * 0.2))
            } else {
                fallback
            }
        }
        .frame(width: diameter, height: diameter)
        // Die Task läuft bei JEDEM Pfadwechsel (auch zu leer) und verwirft
        // dabei den lokalen Wert des vorherigen Pfads.
        .task(id: path) {
            await loader.load(path: path)
        }
    }

    /// Ersatz, wenn keine Bilddatei da ist: derselbe Avatar wie bei einem
    /// Kunden ohne eigenes Symbol – Kreis in der Kundenfarbe, darin der
    /// Anfangsbuchstabe (Optik und Maße wie zuvor in `SidebarView`).
    private var fallback: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [fallbackColor, fallbackColor.opacity(0.62)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            if let fallbackLetter, !fallbackLetter.isEmpty {
                Text(fallbackLetter)
                    .font(.appFont(size: diameter * 0.43, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .overlay(
            Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
    }
}
