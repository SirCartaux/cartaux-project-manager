//
//  ZipArchiveError.swift
//  Cartaux Project Manager
//


import Foundation
import Compression

// MARK: - ZIP-Feature: Writer (reines Swift, keine Subprozesse)

/// NEU (ZIP-Feature): Schreibt ZIP-Archive komplett in Swift.
///
/// WARUM SELBST GESCHRIEBEN und nicht `/usr/bin/zip` bzw. `ditto` per
/// `Process` aufgerufen: Die App ist sandboxed, und im gesamten bisherigen
/// Code existiert kein einziger `Process`/`NSTask`-Aufruf. Ein Kindprozess
/// erbt unsere Security-Scoped-Rechte am "Overall Folder" NICHT – er würde
/// die Quelldateien also gar nicht lesen können, obwohl WIR sie dürfen.
/// Deshalb: Archiv hier selbst bauen, Kompression über Apples
/// `Compression`-Framework (`COMPRESSION_ZLIB` liefert dort RAW DEFLATE,
/// also exakt ZIP-Methode 8). Keine Drittanbieter-Abhängigkeit.
///
/// SCOPE/GRENZEN (bewusst, siehe Feature-Plan §10):
/// - Kein ZIP64: Archive bzw. Einzeldateien >= 4 GiB werden mit
///   `.tooLargeForZip32` abgelehnt, statt ein kaputtes Archiv zu schreiben.
/// - Keine Verschlüsselung.
/// - Alles wird gestreamt (256-KiB-Blöcke); es landet NIE eine ganze Datei
///   im RAM, auch nicht bei 20-GB-Videos.

enum ZipArchiveError: Error {
    case unreadableSource(URL)
    case writeFailed(underlying: Error)
    case compressionFailed
    /// Einzeldatei/-block >= 4 GiB. Wird NUR beim Packen geworfen – der
    /// Reader kann ZIP64 inzwischen LESEN (siehe ZipEntryInfo.swift).
    case tooLargeForZip32
    case cancelled
    // Nur vom Reader verwendet:
    case corruptArchive
    case unsupportedCompression(UInt16)
    /// NEU: Das Archiv ist passwortgeschützt (General-Purpose-Flag Bit 0).
    /// Ohne Passwort-Unterstützung ist das für den Nutzer die wichtigste
    /// Unterscheidung zu "kaputt" – die Datei ist in Ordnung, sie ist nur
    /// verschlüsselt.
    case encryptedArchive
    /// NEU: Prüfsumme eines Eintrags stimmt nicht mit dem Inhalt überein.
    /// Eigener Fall, damit die Meldung den konkreten Eintrag nennen kann
    /// statt nur "kaputtes Archiv".
    case crcMismatch(entry: String)
    /// NEU: Der Projekt-/Overall-Ordner ist nicht auflösbar (z. B. Overall
    /// Folder in den Einstellungen gelöscht oder nicht erreichbar).
    case folderUnavailable
}

/// NEU (Wunsch: aussagekräftige Warnung statt bloßem Fehlerton): Lesbare
/// deutsche Beschreibung aller ZIP-Fehler, damit die Oberfläche dem Nutzer
/// sagen kann, WAS schiefgelaufen ist (und ob es überhaupt etwas mit der
/// Datei zu tun hat).
extension ZipArchiveError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unreadableSource:
            return "Die Datei konnte nicht gelesen werden."
        case .writeFailed:
            return "Die Datei konnte nicht geschrieben werden."
        case .compressionFailed:
            return "Beim Komprimieren ist ein Fehler aufgetreten."
        case .tooLargeForZip32:
            return "Die Datei ist zu groß für ein ZIP-Archiv (mehr als 4 GB pro Datei beim Packen)."
        case .cancelled:
            return "Der Vorgang wurde abgebrochen."
        case .corruptArchive:
            return "Das ZIP-Archiv ist beschädigt oder hat ein nicht unterstütztes Format."
        case .unsupportedCompression(let method):
            return "Das ZIP-Archiv nutzt das nicht unterstützte Kompressionsverfahren „\(Self.compressionMethodName(method))“ (Methode \(method))."
        case .encryptedArchive:
            return "Das ZIP-Archiv ist passwortgeschützt."
        case .crcMismatch(let entry):
            return "Der Eintrag „\(entry)“ ist beschädigt (Prüfsumme stimmt nicht)."
        case .folderUnavailable:
            return "Der Projektordner ist nicht erreichbar."
        }
    }

    var failureReason: String? {
        switch self {
        case .corruptArchive:
            return "Die Datei ist unvollständig heruntergeladen, wurde nachträglich verändert oder verwendet ein ZIP-Sonderformat, das diese App noch nicht kennt."
        case .unsupportedCompression:
            return "Das Archiv wurde mit einem anderen Packprogramm erstellt (z. B. 7-Zip mit LZMA oder Deflate64)."
        case .encryptedArchive:
            return "Zum Entpacken wäre das Passwort nötig – Passwort-Archive werden nicht unterstützt."
        case .crcMismatch:
            return "Der Inhalt der Datei stimmt nicht mit der im Archiv hinterlegten Prüfsumme überein."
        case .folderUnavailable:
            return "Der „Overall Folder“ ist in den Einstellungen möglicherweise nicht (mehr) korrekt gesetzt."
        default:
            return nil
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .corruptArchive:
            return "Das Archiv erneut herunterladen und falls es dann weiterhin fehlschlägt mit dem Finder entpacken."
        case .unsupportedCompression, .encryptedArchive:
            return "Das Archiv mit dem Finder oder einem anderen Entpackprogramm öffnen und die entpackten Dateien anschließend in das Projekt ziehen."
        default:
            return nil
        }
    }

    /// Für die Meldung: Klarname statt nur der Nummer.
    private static func compressionMethodName(_ method: UInt16) -> String {
        switch method {
        case 0: return "unkomprimiert"
        case 8: return "Deflate"
        case 9: return "Deflate64"
        case 12: return "BZip2"
        case 14: return "LZMA"
        case 93: return "Zstandard"
        case 95: return "XZ"
        case 98: return "PPMd"
        default: return "unbekannt"
        }
    }
}

/// Ein zu packender Eintrag. `relativePath` ist der Pfad IM Archiv
/// (z.B. "Bilder/Logo.png"), `sourceURL` die echte Datei auf der Platte.
/// `sourceURL == nil` markiert einen reinen ORDNER-Eintrag – nötig, damit
/// auch LEERE (virtuelle) Ordner im Archiv erhalten bleiben.
struct ZipEntrySource {
    let relativePath: String
    let sourceURL: URL?

    var isDirectory: Bool { sourceURL == nil }

    init(relativePath: String, sourceURL: URL) {
        self.relativePath = relativePath
        self.sourceURL = sourceURL
    }

    private init(directoryPath: String) {
        self.relativePath = directoryPath.hasSuffix("/") ? directoryPath : directoryPath + "/"
        self.sourceURL = nil
    }

    static func directory(_ path: String) -> ZipEntrySource {
        ZipEntrySource(directoryPath: path)
    }
}

// MARK: - CRC32

/// NEU (ZIP-Feature): Tabellenbasiertes CRC32 (Polynom 0xEDB88320), wie
/// vom ZIP-Format verlangt. Bewusst eigene Implementierung statt zlibs
/// `crc32` – die ist aus Swift ohne Bridging-Header nicht zuverlässig
/// erreichbar, und der Code hier ist kürzer als jede Alternative.
struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var c = UInt32(index)
        for _ in 0..<8 {
            c = (c & 1 == 1) ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private var value: UInt32 = 0xFFFF_FFFF

    mutating func update(_ data: Data) {
        var current = value
        data.withUnsafeBytes { raw in
            for byte in raw.bindMemory(to: UInt8.self) {
                current = CRC32.table[Int((current ^ UInt32(byte)) & 0xFF)] ^ (current >> 8)
            }
        }
        value = current
    }

    var checksum: UInt32 { value ^ 0xFFFF_FFFF }
}

// MARK: - Little-Endian-Helfer

extension Data {
    mutating func appendUInt16LE(_ v: UInt16) {
        append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)])
    }

    mutating func appendUInt32LE(_ v: UInt32) {
        append(contentsOf: [
            UInt8(v & 0xFF),
            UInt8((v >> 8) & 0xFF),
            UInt8((v >> 16) & 0xFF),
            UInt8((v >> 24) & 0xFF)
        ])
    }
}

// MARK: - Deflate (Encode)

/// NEU (ZIP-Feature): Dünner Streaming-Wrapper um `compression_stream`.
/// `COMPRESSION_ZLIB` erzeugt bei Apple RAW DEFLATE (ohne zlib-Header/
/// -Trailer) – genau das, was ZIP-Methode 8 erwartet. Ein zlib-Wrapper
/// würde von Finder/`unzip` als defekt gemeldet.
final class DeflateStream {
    private let streamPointer: UnsafeMutablePointer<compression_stream>
    private let buffer: UnsafeMutablePointer<UInt8>
    private let bufferSize = 256 * 1024
    private var isInitialized = false
    private var isFinished = false

    init() throws {
        streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)

        let status = compression_stream_init(streamPointer, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB)
        guard status == COMPRESSION_STATUS_OK else {
            streamPointer.deallocate()
            buffer.deallocate()
            throw ZipArchiveError.compressionFailed
        }
        isInitialized = true
        streamPointer.pointee.src_size = 0
        streamPointer.pointee.dst_size = 0
    }

    deinit {
        if isInitialized {
            compression_stream_destroy(streamPointer)
        }
        streamPointer.deallocate()
        buffer.deallocate()
    }

    func compress(_ chunk: Data) throws -> Data {
        guard !chunk.isEmpty else { return Data() }
        return try chunk.withUnsafeBytes { raw -> Data in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            return try process(source: base, count: chunk.count, flags: 0)
        }
    }

    /// Schließt den Stream ab (schreibt den letzten Deflate-Block).
    func finish() throws -> Data {
        guard !isFinished else { return Data() }
        isFinished = true
        return try process(source: nil, count: 0, flags: Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
    }

    private func process(source: UnsafePointer<UInt8>?, count: Int, flags: Int32) throws -> Data {
        var output = Data()

        if let source {
            streamPointer.pointee.src_ptr = source
            streamPointer.pointee.src_size = count
        } else {
            streamPointer.pointee.src_size = 0
        }

        while true {
            streamPointer.pointee.dst_ptr = buffer
            streamPointer.pointee.dst_size = bufferSize

            let status = compression_stream_process(streamPointer, flags)
            let produced = bufferSize - streamPointer.pointee.dst_size
            if produced > 0 {
                output.append(buffer, count: produced)
            }

            switch status {
            case COMPRESSION_STATUS_END:
                return output
            case COMPRESSION_STATUS_OK:
                // Quelle vollständig konsumiert UND nichts mehr im Puffer
                // nachgeliefert -> dieser Aufruf ist fertig.
                if streamPointer.pointee.src_size == 0 && produced == 0 {
                    return output
                }
            default:
                throw ZipArchiveError.compressionFailed
            }
        }
    }
}

// MARK: - Writer

final class ZipArchiveWriter {

    /// Endungen, die NICHT deflate-komprimiert werden (bereits komprimierte
    /// Formate). Spart bei Videoprojekten fast die gesamte CPU-Zeit, ohne
    /// messbar Platz zu kosten – der Deflate-Versuch würde die Daten dort
    /// im Schnitt sogar minimal VERGRÖSSERN.
    private static let storeExtensions: Set<String> = [
        "zip", "7z", "rar", "gz", "bz2", "xz",
        "jpg", "jpeg", "png", "heic", "webp", "avif",
        "mp4", "mov", "m4v", "braw", "r3d",
        "mp3", "m4a", "aac"
    ]

    private static let chunkSize = 256 * 1024

    /// Schreibt ein ZIP nach `destinationURL`.
    ///
    /// Läuft SYNCHRON auf dem aufrufenden Thread (Aufrufer muss selbst für
    /// einen Hintergrund-Thread sorgen, siehe `ProjectManager.createZipAsset`).
    /// `progress` liefert 0.0...1.0 und ist bereits gedrosselt (max. 20
    /// Aufrufe/Sekunde). `isCancelled` wird vor jedem Block geprüft.
    ///
    /// WICHTIG: Bei JEDEM Fehler (inkl. Abbruch) wird die halbfertige
    /// Zieldatei gelöscht. Sonst bliebe eine kaputte `.zip` im Projektordner
    /// liegen, die der `ProjectFolderWatcher` anschließend als echtes Asset
    /// aufnehmen würde.
    static func write(
        entries: [ZipEntrySource],
        to destinationURL: URL,
        progress: (Double) -> Void,
        isCancelled: () -> Bool = { false }
    ) throws {

        // 1. Gesamtgröße ermitteln (für den Fortschritt) und ZIP32-Grenze prüfen.
        var totalBytes: UInt64 = 0
        for entry in entries {
            guard let url = entry.sourceURL else { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize else {
                throw ZipArchiveError.unreadableSource(url)
            }
            guard UInt64(size) < UInt64(UInt32.max) else { throw ZipArchiveError.tooLargeForZip32 }
            totalBytes += UInt64(size)
        }
        guard totalBytes < UInt64(UInt32.max) else { throw ZipArchiveError.tooLargeForZip32 }

        // 2. Zieldatei anlegen.
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destinationURL.path) {
            try? fileManager.removeItem(at: destinationURL)
        }
        guard fileManager.createFile(atPath: destinationURL.path, contents: nil) else {
            throw ZipArchiveError.writeFailed(underlying: CocoaError(.fileWriteUnknown))
        }

        let handle: FileHandle
        do {
            handle = try FileHandle(forWritingTo: destinationURL)
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            throw ZipArchiveError.writeFailed(underlying: error)
        }

        do {
            var offset: UInt64 = 0
            var bytesProcessed: UInt64 = 0
            var lastReport = Date.distantPast
            var centralDirectory = Data()
            var entryCount: UInt16 = 0

            func writeOut(_ data: Data) throws {
                guard !data.isEmpty else { return }
                try handle.write(contentsOf: data)
                offset += UInt64(data.count)
            }

            func report(force: Bool = false) {
                let now = Date()
                guard force || now.timeIntervalSince(lastReport) >= 0.05 else { return }
                lastReport = now
                progress(totalBytes == 0 ? 1.0 : min(1.0, Double(bytesProcessed) / Double(totalBytes)))
            }

            report(force: true)

            // 3. Entries schreiben.
            for entry in entries {
                if isCancelled() { throw ZipArchiveError.cancelled }

                let nameData = Data(entry.relativePath.utf8)
                guard nameData.count <= Int(UInt16.max), !nameData.isEmpty else { continue }

                let localHeaderOffset = offset
                guard localHeaderOffset < UInt64(UInt32.max) else { throw ZipArchiveError.tooLargeForZip32 }

                let (dosTime, dosDate) = dosDateTime(from: Date())
                let method: UInt16 = shouldStore(entry) ? 0 : 8

                // --- Local File Header (30 Bytes + Name) ---
                // CRC und beide Größen stehen hier noch auf 0 und werden
                // nach dem Schreiben der Daten nachgetragen (siehe unten).
                // Das ist kompatibler als ein Data Descriptor + Flag-Bit 3.
                var localHeader = Data()
                localHeader.appendUInt32LE(0x0403_4B50)          // Signatur "PK\3\4"
                localHeader.appendUInt16LE(20)                   // version needed
                localHeader.appendUInt16LE(0x0800)               // Flags: Bit 11 = Name ist UTF-8
                localHeader.appendUInt16LE(method)
                localHeader.appendUInt16LE(dosTime)
                localHeader.appendUInt16LE(dosDate)
                localHeader.appendUInt32LE(0)                    // CRC32 (nachgetragen)
                localHeader.appendUInt32LE(0)                    // compressed size (nachgetragen)
                localHeader.appendUInt32LE(0)                    // uncompressed size (nachgetragen)
                localHeader.appendUInt16LE(UInt16(nameData.count))
                localHeader.appendUInt16LE(0)                    // extra field length
                localHeader.append(nameData)
                try writeOut(localHeader)

                var crc = CRC32()
                var uncompressedSize: UInt64 = 0
                var compressedSize: UInt64 = 0

                if let sourceURL = entry.sourceURL {
                    let readHandle: FileHandle
                    do {
                        readHandle = try FileHandle(forReadingFrom: sourceURL)
                    } catch {
                        throw ZipArchiveError.unreadableSource(sourceURL)
                    }
                    defer { try? readHandle.close() }

                    let deflate: DeflateStream? = (method == 8) ? try DeflateStream() : nil

                    while true {
                        if isCancelled() { throw ZipArchiveError.cancelled }

                        let chunk = (try readHandle.read(upToCount: chunkSize)) ?? Data()
                        if chunk.isEmpty { break }

                        // SPEICHER: Gleicher Grund wie beim Entpacken (siehe
                        // `ZipArchiveReader`): Diese Schleife läuft bei einem
                        // großen Archiv über Hunderttausende Durchläufe.
                        // Ohne eigenen Autorelease-Pool pro Durchlauf sammelt
                        // sich alles an, was Foundation in `read`/`write`
                        // autoreleased anlegt. Die Ausgabemenge selbst ist
                        // hier unkritisch (komprimierte Daten sind nie
                        // größer als ihre Eingabe), nur die Menge der
                        // Durchläufe.
                        try autoreleasepool {
                            crc.update(chunk)
                            uncompressedSize += UInt64(chunk.count)

                            let outputChunk = try deflate?.compress(chunk) ?? chunk
                            try writeOut(outputChunk)
                            compressedSize += UInt64(outputChunk.count)

                            bytesProcessed += UInt64(chunk.count)
                            report()
                        }
                    }

                    if let deflate {
                        let tail = try deflate.finish()
                        try writeOut(tail)
                        compressedSize += UInt64(tail.count)
                    }

                    guard compressedSize < UInt64(UInt32.max) else { throw ZipArchiveError.tooLargeForZip32 }

                    // --- Nachtragen von CRC + Größen im Local File Header ---
                    var patch = Data()
                    patch.appendUInt32LE(crc.checksum)
                    patch.appendUInt32LE(UInt32(compressedSize))
                    patch.appendUInt32LE(UInt32(uncompressedSize))
                    try handle.seek(toOffset: localHeaderOffset + 14)
                    try handle.write(contentsOf: patch)
                    try handle.seekToEnd()
                }

                // --- Central Directory Header (46 Bytes + Name) ---
                centralDirectory.appendUInt32LE(0x0201_4B50)     // Signatur "PK\1\2"
                centralDirectory.appendUInt16LE(0x031E)          // version made by (Unix, Spec 3.0)
                centralDirectory.appendUInt16LE(20)              // version needed
                centralDirectory.appendUInt16LE(0x0800)          // Flags (UTF-8)
                centralDirectory.appendUInt16LE(method)
                centralDirectory.appendUInt16LE(dosTime)
                centralDirectory.appendUInt16LE(dosDate)
                centralDirectory.appendUInt32LE(crc.checksum)
                centralDirectory.appendUInt32LE(UInt32(compressedSize))
                centralDirectory.appendUInt32LE(UInt32(uncompressedSize))
                centralDirectory.appendUInt16LE(UInt16(nameData.count))
                centralDirectory.appendUInt16LE(0)               // extra length
                centralDirectory.appendUInt16LE(0)               // comment length
                centralDirectory.appendUInt16LE(0)               // disk number start
                centralDirectory.appendUInt16LE(0)               // internal attributes
                // Unix-Rechte im High Word: 0644 für Dateien, 0755+dir für Ordner
                centralDirectory.appendUInt32LE(entry.isDirectory ? 0x41ED_0000 : 0x81A4_0000)
                centralDirectory.appendUInt32LE(UInt32(localHeaderOffset))
                centralDirectory.append(nameData)

                entryCount = entryCount == UInt16.max ? entryCount : entryCount + 1
            }

            // 4. Central Directory + End of Central Directory.
            let centralDirectoryOffset = offset
            guard centralDirectoryOffset < UInt64(UInt32.max),
                  centralDirectory.count < Int(UInt32.max) else {
                throw ZipArchiveError.tooLargeForZip32
            }
            try writeOut(centralDirectory)

            var eocd = Data()
            eocd.appendUInt32LE(0x0605_4B50)                     // Signatur "PK\5\6"
            eocd.appendUInt16LE(0)                               // this disk
            eocd.appendUInt16LE(0)                               // disk with central directory
            eocd.appendUInt16LE(entryCount)
            eocd.appendUInt16LE(entryCount)
            eocd.appendUInt32LE(UInt32(centralDirectory.count))
            eocd.appendUInt32LE(UInt32(centralDirectoryOffset))
            eocd.appendUInt16LE(0)                               // comment length
            try writeOut(eocd)

            try handle.close()
            report(force: true)

        } catch {
            try? handle.close()
            try? fileManager.removeItem(at: destinationURL)
            throw (error as? ZipArchiveError) ?? ZipArchiveError.writeFailed(underlying: error)
        }
    }

    private static func shouldStore(_ entry: ZipEntrySource) -> Bool {
        if entry.isDirectory { return true }
        let ext = (entry.relativePath as NSString).pathExtension.lowercased()
        return storeExtensions.contains(ext)
    }

    /// ZIP speichert Zeitstempel im MS-DOS-Format (Sekunden nur in
    /// 2-Sekunden-Schritten, Jahre ab 1980).
    static func dosDateTime(from date: Date) -> (time: UInt16, date: UInt16) {
        let calendar = Calendar(identifier: .gregorian)
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, parts.year ?? 1980)
        let time = UInt16(((parts.hour ?? 0) << 11) | ((parts.minute ?? 0) << 5) | ((parts.second ?? 0) / 2))
        let dosDate = UInt16((((year - 1980) & 0x7F) << 9) | ((parts.month ?? 1) << 5) | (parts.day ?? 1))
        return (time, dosDate)
    }
}