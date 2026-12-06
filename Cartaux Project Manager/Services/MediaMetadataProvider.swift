//
//  MediaMetadataProvider.swift
//  Cartaux Project Manager
//


import Foundation
import os
import UniformTypeIdentifiers

// MARK: - Provider-Protokoll

/// NEU (Asset-Info-Tooltip, Phase 2): Ein Provider liest EINE Familie von
/// Dateien (AVFoundation, ImageIO, später z.B. MediaInfoLib).
///
/// `base` enthält schon Name, Art und `FileInfo` – der Provider ergänzt
/// nur "seine" Gruppen (`video`, `audio`, `image` …) und gibt den
/// Datensatz zurück. Das Zeitlimit gehört NICHT hierher, sondern in den
/// Service (Phase 5, `TimeoutRace`), damit jeder künftige Provider es
/// gratis bekommt. Blockierende Aufrufe gehören in `BlockingWork`.
nonisolated protocol MediaMetadataProvider: Sendable {
    func canHandle(url: URL, kind: MediaMetadata.Kind) -> Bool
    func loadMetadata(url: URL, base: MediaMetadata) async throws -> MediaMetadata
}

// MARK: - Service

/// NEU (Asset-Info-Tooltip, Phase 2/5): Zentrale Anlaufstelle für Metadaten.
/// Singleton wie `AssetThumbnailProvider.shared`.
///
/// - Cache: Schlüssel = Pfad + Änderungsdatum + Größe. Wird die Datei
///   ersetzt, greift der alte Eintrag automatisch nicht mehr.
/// - Begrenzung: höchstens drei tatsächliche Provider-Läufe gleichzeitig,
///   damit ein Scroll-Sturm keine Ladelawine auslöst.
/// - Security-Scope: Der Aufrufer reicht die Wurzel (Overall Folder) mit,
///   der Service öffnet/schließt den Zugriff selbst. `ProjectDetailView`
///   hält den Scope zwar ohnehin offen, aber so hängt der Service nicht
///   an dieser Annahme (Start/Stop sind referenzgezählt).
/// - PHASE 5, Zeitlimit: Datei-Sonde und Provider-Lauf haben je ein Limit
///   (`timeout`, Standard 3 s). Danach kommt der Basis-Datensatz mit
///   `limitation = .timedOut` zurück – und zwar AUCH dann, wenn der
///   blockierte Aufruf selbst nicht abbrechbar ist (siehe `TimeoutRace`).
/// - PHASE 5, Blockierendes: Dateisystem-Aufrufe laufen über `BlockingWork`
///   (GCD statt Swift-Concurrency-Pool), damit ein hängendes Laufwerk nie
///   den Thread-Pool der App aufbraucht.
actor MediaMetadataService {

    static let shared = MediaMetadataService()

    /// Zeitlimit je Schritt (Sonde bzw. Provider). Siehe Feature-Dokument,
    /// Abschnitt "Langsame/Netzwerk-Laufwerke".
    static let defaultTimeout: Duration = .seconds(3)

    private let providers: [any MediaMetadataProvider]
    private let timeout: Duration

    /// Signposts für Instruments (Template "Points of Interest" bzw.
    /// "SwiftUI"/"Hitches" – die Intervalle "metadata" zeigen, wie lange ein
    /// Ladevorgang dauert und ob er beim Scrollen mit Hitches zusammenfällt).
    private static let signposter = OSSignposter(
        subsystem: "com.cartaux.projectmanager",
        category: "PointsOfInterest"
    )

    // MARK: Cache

    private final class CacheEntry {
        let metadata: MediaMetadata
        init(_ metadata: MediaMetadata) { self.metadata = metadata }
    }

    private let cache = NSCache<NSString, CacheEntry>()

    // MARK: Parallelitäts-Begrenzung

    private let work = CoalescingWorkPool<String, MediaMetadata>(limit: 3)
    private let probes = CoalescingWorkPool<String, FileProbe?>(limit: 3)
    private let providerLoads = CoalescingWorkPool<String, MediaMetadata>(limit: 3)

    /// Provider und Zeitlimit sind injizierbar (Unit-Tests: hängende oder
    /// fehlschlagende Provider, kurzes Limit). Der Singleton nutzt die
    /// Standardwerte.
    init(
        providers: [any MediaMetadataProvider] = [AVMetadataProvider(), ImageMetadataProvider()],
        timeout: Duration = MediaMetadataService.defaultTimeout
    ) {
        self.providers = providers
        self.timeout = timeout
        cache.countLimit = 500
    }

    // MARK: - API

    /// Liefert IMMER einen Datensatz (nie einen Fehler): Bei Problemen
    /// steht in `limitation`, warum nur Basisinfos vorliegen. Wird der
    /// aufrufende Task abgebrochen, kommt der Basis-Datensatz zurück –
    /// der Aufrufer prüft dann selbst `Task.isCancelled`.
    func metadata(for url: URL, securityScopeRoot: URL? = nil) async -> MediaMetadata {
        let key = "\(url.absoluteString)|\(securityScopeRoot?.absoluteString ?? "")"
        return (try? await work.value(for: key) {
            await self.loadMetadata(for: url, securityScopeRoot: securityScopeRoot)
        }) ?? MediaMetadata.basic(for: url)
    }

    private func loadMetadata(for url: URL, securityScopeRoot: URL?) async -> MediaMetadata {
        let signposter = Self.signposter
        let interval = signposter.beginInterval("metadata", id: signposter.makeSignpostID())
        defer { signposter.endInterval("metadata", interval) }

        var base = MediaMetadata.basic(for: url)

        // 1) Datei-Sonde – mit Zeitlimit: Auf einem toten Netzlaufwerk kann
        //    schon `resourceValues` hängen.
        let probeOutcome = await TimeoutRace.run(timeout: timeout) {
            try await self.probe(for: url, securityScopeRoot: securityScopeRoot)
        }

        let probe: FileProbe
        switch probeOutcome {
        case .value(let value):
            guard let value else {
                base.limitation = .fileMissing
                return base
            }
            probe = value
        case .timedOut:
            signposter.emitEvent("probe timeout")
            base.limitation = .timedOut
            return base
        case .failure, .cancelled:
            return base
        }
        base.file = probe.info

        // Cloud-Platzhalter NICHT anfassen – jeder Provider-Zugriff würde
        // einen Download auslösen. Bewusst nicht gecacht: Der Zustand
        // ändert sich, sobald der Nutzer die Datei lädt.
        if probe.isCloudPlaceholder {
            base.limitation = .iCloudPlaceholder
            return base
        }

        let key = Self.cacheKey(for: probe.info) as NSString
        if let hit = cache.object(forKey: key) {
            signposter.emitEvent("cache hit")
            return hit.metadata
        }

        guard let provider = providers.first(where: { $0.canHandle(url: url, kind: base.kind) }) else {
            // Medien-Datei, die kein Provider kennt (MXF, MKV, R3D …).
            // Andere Dateien (PDF, Projektdateien …) bekommen einfach nur
            // die Dateiinfos, ohne Warnhinweis.
            if base.kind != .other { base.limitation = .unsupportedFormat }
            cache.setObject(CacheEntry(base), forKey: key)
            return base
        }

        if Task.isCancelled { return base }

        // 2) Bound both provider work and waiting behind a stalled provider.
        // Timed-out work retains its real slot until it has actually exited.
        let snapshot = base
        let providerKey = "\(key)|\(securityScopeRoot?.absoluteString ?? "")"
        let loads = providerLoads
        let outcome = await TimeoutRace.run(timeout: timeout) {
            try await loads.value(for: providerKey) {
                let access = securityScopeRoot?.startAccessingSecurityScopedResource() ?? false
                defer { if access { securityScopeRoot?.stopAccessingSecurityScopedResource() } }
                return try await provider.loadMetadata(url: url, base: snapshot)
            }
        }

        switch outcome {
        case .value(let result):
            if !Task.isCancelled {
                cache.setObject(CacheEntry(result), forKey: key)
            }
            return result
        case .failure:
            if Task.isCancelled { return base }
            // Fehlschläge werden bewusst NICHT gecacht (könnten
            // vorübergehend sein, z.B. Netzlaufwerk kurz weg).
            base.limitation = .readFailed
            return base
        case .timedOut:
            // Ebenfalls nicht gecacht: Beim nächsten Hover darf es erneut
            // versucht werden.
            signposter.emitEvent("provider timeout")
            base.limitation = .timedOut
            return base
        case .cancelled:
            return base
        }
    }

    /// Für den Tooltip-Controller: Darf diese Datei gefahrlos GELESEN werden
    /// (existiert, ist kein Cloud-Platzhalter, das Laufwerk antwortet)?
    /// Die Vorschau-Anfrage läuft parallel zu den Metadaten – ohne diese
    /// Prüfung würde sie bei einem Platzhalter einen Download anstoßen.
    /// Die Sonde selbst liest nur Dateiattribute und lädt nichts.
    static func isReadableLocally(_ url: URL, securityScopeRoot: URL? = nil) async -> Bool {
        let outcome = await TimeoutRace.run(timeout: defaultTimeout) {
            try await shared.probe(for: url, securityScopeRoot: securityScopeRoot)
        }
        guard case .value(let probe) = outcome, let probe else { return false }
        return !probe.isCloudPlaceholder
    }

    /// Keep the slot and sandbox access until the real blocking call returns,
    /// even when TimeoutRace has already returned to the UI.
    private func probe(for url: URL, securityScopeRoot: URL?) async throws -> FileProbe? {
        let key = "\(url.absoluteString)|\(securityScopeRoot?.absoluteString ?? "")"
        return try await probes.value(for: key) {
            await BlockingWork.run {
                let access = securityScopeRoot?.startAccessingSecurityScopedResource() ?? false
                defer { if access { securityScopeRoot?.stopAccessingSecurityScopedResource() } }
                return Self.readFileProbe(url)
            }
        }
    }

    // MARK: - Datei-Sonde

    private struct FileProbe: Sendable {
        let info: MediaMetadata.FileInfo
        /// iCloud-Platzhalter ODER "Dataless"-Datei eines anderen
        /// Cloud-Anbieters (Dropbox, OneDrive, Google Drive …).
        let isCloudPlaceholder: Bool
    }

    /// `SF_DATALESS` aus `<sys/stat.h>`: Die Datei existiert nur als
    /// Platzhalter, ihr Inhalt liegt beim File-Provider. Jedes Lesen
    /// (auch ein Metadaten-Zugriff eines Providers) lädt sie herunter.
    /// Als Literal, weil das Makro nicht in jedem SDK nach Swift kommt.
    private static let datalessFlag: UInt32 = 0x4000_0000

    private static func cacheKey(for info: MediaMetadata.FileInfo) -> String {
        let mtime = info.modified?.timeIntervalSince1970 ?? 0
        let size = info.byteCount ?? -1
        return "\(info.path)|\(mtime)|\(size)"
    }

    private static func isDataless(_ url: URL) -> Bool {
        // `stat` (nicht `open`/`read`) löst keinen Download aus.
        var status = stat()
        guard stat(url.path, &status) == 0 else { return false }
        return (status.st_flags & datalessFlag) != 0
    }

    /// `nil`, wenn die Datei nicht (mehr) existiert bzw. nicht lesbar ist.
    /// BLOCKIEREND – nur über `BlockingWork` aufrufen.
    private static func readFileProbe(_ url: URL) -> FileProbe? {
        let keys: Set<URLResourceKey> = [
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey,
            .contentTypeKey,
            .ubiquitousItemDownloadingStatusKey
        ]
        var freshURL = url
        freshURL.removeAllCachedResourceValues()
        guard let values = try? freshURL.resourceValues(forKeys: keys) else { return nil }

        let info = MediaMetadata.FileInfo(
            path: url.path,
            byteCount: values.fileSize.map { Int64($0) },
            typeDescription: values.contentType?.localizedDescription,
            fileExtension: url.pathExtension,
            created: values.creationDate,
            modified: values.contentModificationDate
        )
        let isICloudPlaceholder = values.ubiquitousItemDownloadingStatus == .notDownloaded
        return FileProbe(info: info, isCloudPlaceholder: isICloudPlaceholder || isDataless(url))
    }
}
