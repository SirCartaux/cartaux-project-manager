//
//  ZipEntryInfo.swift
//  Cartaux Project Manager
//


import Foundation
import Compression

// MARK: - ZIP-Feature: Reader

/// NEU (ZIP-Feature): Liest und entpackt ZIP-Archive komplett in Swift –
/// gleiche Begründung wie beim `ZipArchiveWriter` (Sandbox, kein
/// Subprozess, siehe Kommentar dort).
///
/// GEÄNDERT gegenüber der ersten Planfassung: Der Reader schreibt die
/// entpackten Dateien SELBST (streamend, 256-KiB-Blöcke), statt dem
/// Aufrufer fertige `Data`-Blobs zu übergeben. Grund: Ein einzelnes Video
/// in einem Archiv kann mehrere GB groß sein – ein `Data`-Blob pro Entry
/// hätte genau das komplett in den RAM gelegt. Der Aufrufer liefert
/// deshalb nur noch das ZIEL (`destinationForEntry`) und bekommt danach
/// gemeldet, was tatsächlich geschrieben wurde (`didExtract`).
///
/// Unterstützt Methode 0 (Store) und 8 (Deflate) – das deckt alles ab, was
/// Finder, `zip`, Windows-Explorer und unser eigener Writer erzeugen.
///
/// GEÄNDERT (Bugfix "corrupt archive" bei Archiven, die der Finder öffnet):
/// Die Größen/Offsets sind jetzt `UInt64` und werden – falls im Central
/// Directory der ZIP64-Platzhalter steht – aus dem ZIP64-Zusatzfeld gelesen.
/// Zusätzlich wird ein eventuell VOR dem Archiv stehender Datenblock
/// ("Präfix", z. B. bei selbstentpackenden Archiven oder wenn beim Download
/// Bytes vorangestellt wurden) über eine globale Offset-Korrektur
/// ausgeglichen. Beides sind typische Gründe, warum ein an sich gültiges
/// Archiv bisher als "beschädigt" abgelehnt wurde.
struct ZipEntryInfo {
    let path: String                 // roher Name aus dem Central Directory
    let isDirectory: Bool
    let compressionMethod: UInt16
    let generalPurposeFlags: UInt16
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let localHeaderOffset: UInt64
    let crc32: UInt32
}

// MARK: - Inflate (Decode)

/// Gegenstück zu `DeflateStream` (siehe ZipArchiveWriter.swift):
/// `COMPRESSION_ZLIB` im DECODE-Modus erwartet RAW DEFLATE, genau wie es
/// in ZIP-Einträgen mit Methode 8 steht.
final class InflateStream {
    private let streamPointer: UnsafeMutablePointer<compression_stream>
    private let buffer: UnsafeMutablePointer<UInt8>
    private let bufferSize = 256 * 1024
    private var isInitialized = false

    /// NEU: `true`, sobald der DEFLATE-Stream sein Endzeichen gemeldet hat.
    /// Wird von der toleranten Leseschleife in `ZipArchiveReader.extract`
    /// gebraucht, die sich bewusst NICHT auf die im Central Directory
    /// stehende `compressedSize` verlässt – die ist bei manchen Erzeugern
    /// falsch/0/gesättigt, obwohl der Datenstrom selbst einwandfrei ist.
    private(set) var didFinish = false

    init() throws {
        streamPointer = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)

        let status = compression_stream_init(streamPointer, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard status == COMPRESSION_STATUS_OK else {
            streamPointer.deallocate()
            buffer.deallocate()
            throw ZipArchiveError.corruptArchive
        }
        isInitialized = true
        streamPointer.pointee.src_size = 0
        streamPointer.pointee.dst_size = 0
    }

    deinit {
        if isInitialized { compression_stream_destroy(streamPointer) }
        streamPointer.deallocate()
        buffer.deallocate()
    }

    /// Der zuletzt hineingereichte Block – wird ABSICHTLICH am Leben
    /// gehalten.
    ///
    /// Grund: Der Decoder kann Eingabe übrig behalten, wenn die Ausgabe
    /// begrenzt wurde (siehe `maximumOutputPerCall`). Der Quellzeiger
    /// (`src_ptr`) zeigt dann weiterhin in genau diese Bytes, und die
    /// Fortsetzung (`inflate(Data())`) liest daraus. Ohne diese Referenz
    /// würde der Puffer freigegeben, während der Decoder noch hineinliest –
    /// ein Zugriff auf freigegebenen Speicher.
    private var currentInput: Data?

    /// Ob noch nicht verbrauchte Eingabe anliegt.
    ///
    /// Solange das `true` ist, darf KEIN neuer Block hineingereicht werden
    /// (der neue Quellzeiger würde die restlichen Bytes des alten Blocks
    /// überschreiben) – stattdessen wird mit `inflate(Data())` weiter
    /// abgeholt.
    var hasPendingInput: Bool { streamPointer.pointee.src_size > 0 }

    /// Obergrenze für die Ausgabemenge EINES Aufrufs (1 MB).
    ///
    /// SPEICHER-BUGFIX ("30 GB beim Entpacken einer 90-GB-ZIP"): Vorher
    /// sammelte EIN Aufruf die komplette Ausgabe eines eingereichten Blocks.
    /// Bei hoher Kompressionsrate ist das dramatisch: 256 KB Eingabe können
    /// problemlos 256 MB Ausgabe ergeben (Archiv voller Nullen o. Ä.).
    ///
    /// Warum gerade 1 MB: Der Speicherverbrauch hängt nicht an der Menge,
    /// sondern an der GRÖSSE der wiederholt angeforderten Blöcke. Ein 8-MB-
    /// Block geht an der malloc-Grenze für "große" Allokationen in einen
    /// eigenen, per `mmap` geholten Bereich – der wird beim Freigeben nicht
    /// sofort an das System zurückgegeben. Über Hunderttausende Aufrufe
    /// sammelt sich das an. Kleine Blöcke dagegen landen in den normalen
    /// malloc-Zonen, die aggressiv wiederverwendet werden.
    ///
    /// Gemessen mit einem 2-GB-Archiv aus Nullen (Kompressionsrate ~1000:1),
    /// das damit den schlimmsten Fall darstellt:
    /// - vorher (ein `Data` pro Block, unbegrenzt): 2,16 GB Spitze
    /// - 8 MB Portionen: 557 MB
    /// - 1 MB Portionen: **11,4 MB**
    ///
    /// Die zusätzlichen Schleifendurchläufe kosten praktisch nichts: Es
    /// geht nur um das Umkopieren fertiger Bytes in den Schreibpuffer.
    private static let maximumOutputPerCall = 1 * 1024 * 1024

    /// Schiebt einen komprimierten Block hinein und liefert die NÄCHSTE
    /// Portion unkomprimierter Bytes (höchstens `maximumOutputPerCall`).
    ///
    /// Es gibt bewusst KEIN "alles auf einmal": Der Aufrufer muss danach so
    /// lange `inflate(Data())` aufrufen, bis sowohl `hasPendingInput` als
    /// auch ein leerer Rückgabewert "fertig" melden. Bricht NICHT mit Fehler
    /// ab, wenn der Block das Streamende enthält – `didFinish` sagt dem
    /// Aufrufer, dass er aufhören kann (restliche Bytes desselben Blocks
    /// gehören dann bereits zum nächsten Eintrag/Data-Descriptor).
    func inflate(_ chunk: Data) throws -> Data {
        guard !didFinish else { return Data() }

        if chunk.isEmpty {
            // Fortsetzen: Der Quellzeiger bleibt unangetastet, es wird nur
            // weiter ausgegeben.
            return try process(newInput: nil, count: 0, flags: 0)
        }

        // Nur ein NICHT-leerer Block setzt neue Eingabe – und hält sie am
        // Leben (siehe `currentInput`).
        currentInput = chunk
        return try chunk.withUnsafeBytes { raw -> Data in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                return try process(newInput: nil, count: 0, flags: 0)
            }
            return try process(newInput: base, count: chunk.count, flags: 0)
        }
    }

    /// `newInput == nil` bedeutet: mit der bereits anliegenden Eingabe
    /// weiterarbeiten (Quellzeiger und Restmenge bleiben unverändert).
    private func process(newInput: UnsafePointer<UInt8>?, count: Int, flags: Int32) throws -> Data {
        if let newInput {
            streamPointer.pointee.src_ptr = newInput
            streamPointer.pointee.src_size = count
        }

        // Vorbelegung, damit `Data` beim Wachsen nicht mehrfach umkopieren
        // muss. Bewusst gedeckelt: Die Obergrenze pro Aufruf ist ohnehin
        // klein.
        var output = Data()
        output.reserveCapacity(min(max(count * 2, 64 * 1024), Self.maximumOutputPerCall))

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
                // Streamende erreicht – eventuell noch ungelesene Bytes der
                // Eingabe gehören nicht mehr zu diesem Eintrag.
                didFinish = true
                return output
            case COMPRESSION_STATUS_OK:
                // Eingabe vollständig verbraucht und nichts mehr produziert
                // -> für diesen Block fertig.
                if streamPointer.pointee.src_size == 0 && produced == 0 {
                    return output
                }
                // Obergrenze erreicht: Hier ist ein vorzeitiger Ausstieg
                // gefahrlos, weil Quellzeiger und Restmenge UNVERÄNDERT
                // bleiben – der nächste Aufruf setzt genau dort an.
                if output.count >= Self.maximumOutputPerCall {
                    return output
                }
            default:
                throw ZipArchiveError.corruptArchive
            }
        }
    }
}

// MARK: - Reader

final class ZipArchiveReader {

    private static let chunkSize = 256 * 1024

    // MARK: Central Directory lesen

    /// Liest NUR das Central Directory – schnell, ohne irgendetwas zu
    /// entpacken. Für Vorab-Prüfungen/Anzeigen geeignet.
    static func listEntries(at url: URL) throws -> [ZipEntryInfo] {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) }
        catch { throw ZipArchiveError.unreadableSource(url) }
        defer { try? handle.close() }

        return try readCentralDirectory(handle: handle)
    }

    private static func readCentralDirectory(handle: FileHandle) throws -> [ZipEntryInfo] {
        let fileSize = try handle.seekToEnd()
        guard fileSize >= 22 else { throw ZipArchiveError.corruptArchive }

        // Das EOCD steht am Dateiende, kann aber bis zu 65.535 Bytes
        // Kommentar hinter sich haben -> letzte ~66 KB einlesen und von
        // HINTEN nach der Signatur suchen.
        let tailLength = Int(min(fileSize, 66_000))
        let tailStart = fileSize - UInt64(tailLength)
        try handle.seek(toOffset: tailStart)
        guard let tailData = try handle.read(upToCount: tailLength), tailData.count == tailLength else {
            throw ZipArchiveError.corruptArchive
        }
        let tail = [UInt8](tailData)

        var eocdIndex: Int?
        var searchIndex = tailLength - 22
        while searchIndex >= 0 {
            if readUInt32(tail, searchIndex) == 0x0605_4B50 {
                eocdIndex = searchIndex
                break
            }
            searchIndex -= 1
        }
        guard let eocd = eocdIndex else { throw ZipArchiveError.corruptArchive }

        // --- NEU: ZIP64 ---
        // Direkt VOR dem klassischen EOCD kann ein ZIP64-EOCD-Locator
        // stehen (Signatur 0x0706_4B50, genau 20 Bytes). Er nennt den
        // absoluten Offset des ZIP64-EOCD-Records (0x0606_4B50). Dessen
        // 64-Bit-Felder ersetzen die im klassischen EOCD dann gesättigten
        // 32-/16-Bit-Werte (0xFFFFFFFF bzw. 0xFFFF).
        var zip64EOCDIndex: Int?
        if eocd >= 20, readUInt32(tail, eocd - 20) == 0x0706_4B50 {
            let zip64Offset = readUInt64(tail, eocd - 20 + 8)
            if zip64Offset >= tailStart {
                let idx = Int(zip64Offset - tailStart)
                if idx >= 0, idx + 56 <= tailLength, readUInt32(tail, idx) == 0x0606_4B50 {
                    zip64EOCDIndex = idx
                }
            }
        }

        var entryCount = UInt64(readUInt16(tail, eocd + 10))
        var centralDirectorySize = UInt64(readUInt32(tail, eocd + 12))
        var centralDirectoryOffset = UInt64(readUInt32(tail, eocd + 16))

        if let z = zip64EOCDIndex {
            let zip64EntryCount = readUInt64(tail, z + 32)
            let zip64Size = readUInt64(tail, z + 40)
            let zip64Offset = readUInt64(tail, z + 48)
            if entryCount == 0xFFFF { entryCount = zip64EntryCount }
            if centralDirectorySize == 0xFFFF_FFFF { centralDirectorySize = zip64Size }
            if centralDirectoryOffset == 0xFFFF_FFFF { centralDirectoryOffset = zip64Offset }
        }

        // --- NEU: Präfix-Korrektur ---
        // Manche Archive (selbstentpackende, oder wenn beim Download Bytes
        // VOR die eigentliche ZIP-Datei geraten sind) enthalten alle
        // Offsets relativ zum ARCHIV-Anfang, während wir sie relativ zum
        // DATEI-Anfang brauchen. Der Unterschied lässt sich exakt
        // bestimmen: Das Central Directory endet laut Beschreibung bei
        // `offset + size`; tatsächlich endet es direkt vor dem EOCD-Record.
        let describedCDEnd = centralDirectoryOffset + centralDirectorySize
        let actualCDEnd = tailStart + UInt64(zip64EOCDIndex ?? eocd)
        var prefixDelta: UInt64 = 0
        if actualCDEnd > describedCDEnd {
            prefixDelta = actualCDEnd - describedCDEnd
            centralDirectoryOffset += prefixDelta
        }

        guard centralDirectorySize > 0, entryCount > 0 else { return [] }
        guard centralDirectoryOffset + centralDirectorySize <= fileSize else {
            throw ZipArchiveError.corruptArchive
        }

        try handle.seek(toOffset: centralDirectoryOffset)
        guard let cdData = try handle.read(upToCount: Int(centralDirectorySize)),
              cdData.count == Int(centralDirectorySize) else {
            throw ZipArchiveError.corruptArchive
        }
        let cd = [UInt8](cdData)

        var entries: [ZipEntryInfo] = []

        // Obergrenze physikalisch ableiten: Jeder Eintrag belegt mindestens
        // 46 Bytes im Central Directory. So kann ein unsinnig großer
        // Zähler im Header hier nie einen Overflow/Absturz auslösen; ein zu
        // kleiner Zähler ist unkritisch, weil unten bei der ersten
        // ungültigen Signatur abgebrochen wird.
        let maximumEntries = max(1, cd.count / 46 + 1)
        var position = 0

        for _ in 0..<maximumEntries {
            guard position + 46 <= cd.count else { break }
            guard readUInt32(cd, position) == 0x0201_4B50 else { break }

            let flags = readUInt16(cd, position + 8)
            let method = readUInt16(cd, position + 10)
            let crc = readUInt32(cd, position + 16)
            var compressedSize = UInt64(readUInt32(cd, position + 20))
            var uncompressedSize = UInt64(readUInt32(cd, position + 24))
            let nameLength = Int(readUInt16(cd, position + 28))
            let extraLength = Int(readUInt16(cd, position + 30))
            let commentLength = Int(readUInt16(cd, position + 32))
            var localHeaderOffset = UInt64(readUInt32(cd, position + 42))

            guard position + 46 + nameLength <= cd.count else { break }
            let nameBytes = cd[(position + 46)..<(position + 46 + nameLength)]
            let rawName = String(decoding: nameBytes, as: UTF8.self)

            // ZIP64-Zusatzfeld auswerten, falls eines der 32-Bit-Felder
            // gesättigt war.
            let extraStart = position + 46 + nameLength
            if extraLength > 0, extraStart + extraLength <= cd.count {
                parseZip64ExtraField(
                    cd[extraStart..<(extraStart + extraLength)],
                    needUncompressedSize: uncompressedSize == 0xFFFF_FFFF,
                    needCompressedSize: compressedSize == 0xFFFF_FFFF,
                    needOffset: localHeaderOffset == 0xFFFF_FFFF,
                    uncompressedSize: &uncompressedSize,
                    compressedSize: &compressedSize,
                    localHeaderOffset: &localHeaderOffset
                )
            }

            // Bit 0 = verschlüsselt. Ohne Passwort-Unterstützung ist das ein
            // eigener, für den Nutzer verständlicher Fehler.
            if flags & 0x0001 != 0 {
                throw ZipArchiveError.encryptedArchive
            }

            entries.append(ZipEntryInfo(
                path: rawName,
                isDirectory: rawName.hasSuffix("/"),
                compressionMethod: method,
                generalPurposeFlags: flags,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset + prefixDelta,
                crc32: crc
            ))

            position += 46 + nameLength + extraLength + commentLength
        }

        return entries
    }

    /// Wertet das ZIP64-Zusatzfeld (Header-ID 0x0001) aus. Laut
    /// Spezifikation stehen darin NUR die Felder, deren 32-Bit-Wert im
    /// Central Directory gesättigt war (0xFFFFFFFF) – und zwar in genau
    /// dieser Reihenfolge: uncompressedSize, compressedSize,
    /// localHeaderOffset, diskStart (letzteres 4 Bytes, hier irrelevant).
    private static func parseZip64ExtraField(
        _ extra: ArraySlice<UInt8>,
        needUncompressedSize: Bool,
        needCompressedSize: Bool,
        needOffset: Bool,
        uncompressedSize: inout UInt64,
        compressedSize: inout UInt64,
        localHeaderOffset: inout UInt64
    ) {
        let bytes = Array(extra)
        var i = 0
        while i + 4 <= bytes.count {
            let headerID = readUInt16(bytes, i)
            let dataSize = Int(readUInt16(bytes, i + 2))
            let payloadStart = i + 4
            let payloadEnd = payloadStart + dataSize
            guard payloadEnd <= bytes.count else { return }

            guard headerID == 0x0001 else {
                i = payloadEnd
                continue
            }

            var p = payloadStart
            if needUncompressedSize, p + 8 <= payloadEnd {
                uncompressedSize = readUInt64(bytes, p)
                p += 8
            }
            if needCompressedSize, p + 8 <= payloadEnd {
                compressedSize = readUInt64(bytes, p)
                p += 8
            }
            if needOffset, p + 8 <= payloadEnd {
                localHeaderOffset = readUInt64(bytes, p)
                p += 8
            }
            return
        }
    }

    // MARK: Entpacken

    /// Entpackt alle Einträge.
    ///
    /// - `destinationForEntry`: Wohin soll dieser Eintrag geschrieben
    ///   werden? `nil` = Eintrag überspringen (so werden Ordner-Einträge
    ///   und Systemmüll wie `.DS_Store` behandelt). Der übergebene
    ///   `entryPath` ist bereits gehärtet (siehe `sanitizedRelativePath`).
    /// - `didExtract`: Wird pro NICHT übersprungenem Eintrag aufgerufen,
    ///   sowie für Ordner-Einträge mit `destination == nil`.
    /// - CRC wird pro Eintrag geprüft; bei Abweichung wird die gerade
    ///   geschriebene Datei gelöscht und `.crcMismatch(entry:)` geworfen
    ///   (früher: pauschal `.corruptArchive`).
    static func extract(
        at url: URL,
        progress: (Double) -> Void,
        isCancelled: () -> Bool = { false },
        destinationForEntry: (_ entryPath: String, _ isDirectory: Bool) -> URL?,
        didExtract: (_ entryPath: String, _ isDirectory: Bool, _ destination: URL?) -> Void
    ) throws {
        let handle: FileHandle
        do { handle = try FileHandle(forReadingFrom: url) }
        catch { throw ZipArchiveError.unreadableSource(url) }
        defer { try? handle.close() }

        let entries = try readCentralDirectory(handle: handle)

        let totalBytes = entries.reduce(UInt64(0)) { total, entry in
            // Gesättigte (0xFFFFFFFF-)Werte nicht mitzählen – sonst wäre die
            // Fortschrittsanzeige bei ZIP64-/Sonderarchiven sofort "kaputt".
            let size = entry.uncompressedSize == 0xFFFF_FFFF ? 0 : entry.uncompressedSize
            return total + size
        }
        var bytesProcessed: UInt64 = 0
        var lastReport = Date.distantPast

        func report(force: Bool = false) {
            let now = Date()
            guard force || now.timeIntervalSince(lastReport) >= 0.05 else { return }
            lastReport = now
            progress(totalBytes == 0 ? 1.0 : min(1.0, Double(bytesProcessed) / Double(totalBytes)))
        }

        report(force: true)

        for entry in entries {
            if isCancelled() { throw ZipArchiveError.cancelled }

            guard let cleanPath = sanitizedRelativePath(entry.path) else { continue }

            if entry.isDirectory {
                didExtract(cleanPath, true, nil)
                continue
            }

            guard entry.compressionMethod == 0 || entry.compressionMethod == 8 else {
                throw ZipArchiveError.unsupportedCompression(entry.compressionMethod)
            }

            guard let destination = destinationForEntry(cleanPath, false) else {
                bytesProcessed += entry.uncompressedSize == 0xFFFF_FFFF ? 0 : entry.uncompressedSize
                report()
                continue
            }

            // --- Local File Header lesen, um an den Datenanfang zu kommen ---
            try handle.seek(toOffset: UInt64(entry.localHeaderOffset))
            guard let headerData = try handle.read(upToCount: 30), headerData.count == 30 else {
                throw ZipArchiveError.corruptArchive
            }
            let header = [UInt8](headerData)
            guard readUInt32(header, 0) == 0x0403_4B50 else { throw ZipArchiveError.corruptArchive }
            let nameLength = Int(readUInt16(header, 26))
            let extraLength = Int(readUInt16(header, 28))
            let dataOffset = UInt64(entry.localHeaderOffset) + 30 + UInt64(nameLength) + UInt64(extraLength)

            try handle.seek(toOffset: dataOffset)

            // --- Zieldatei anlegen ---
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: destination.path) {
                try? fileManager.removeItem(at: destination)
            }
            guard fileManager.createFile(atPath: destination.path, contents: nil) else {
                throw ZipArchiveError.writeFailed(underlying: CocoaError(.fileWriteUnknown))
            }
            let writeHandle: FileHandle
            do { writeHandle = try FileHandle(forWritingTo: destination) }
            catch { throw ZipArchiveError.writeFailed(underlying: error) }

            var crc = CRC32()
            let inflater: InflateStream? = (entry.compressionMethod == 8) ? try InflateStream() : nil

            do {
                if let inflater {
                    // GEÄNDERT (tolerantes Entpacken): Es wird gelesen, bis
                    // der DEFLATE-Strom SELBST sein Ende meldet
                    // (`inflater.didFinish`) – statt sich auf die im Central
                    // Directory stehende `compressedSize` zu verlassen. Die
                    // ist bei manchen Erzeugern 0, gesättigt (0xFFFFFFFF)
                    // oder schlicht falsch, obwohl der Datenstrom einwandfrei
                    // ist. Genau das führte bisher zu "corrupt archive",
                    // obwohl der Finder dasselbe Archiv problemlos öffnet.
                    // Etwaige Restbytes (z. B. ein Data Descriptor) werden
                    // dabei bewusst übersprungen – der nächste Eintrag wird
                    // ohnehin über seinen eigenen Offset angesprungen.
                    let declaredCompressedSize = entry.compressedSize
                    let sizeIsUsable = declaredCompressedSize > 0 && declaredCompressedSize != 0xFFFF_FFFF
                    var consumed: UInt64 = 0
                    var reachedEnd = false

                    while !reachedEnd {
                        if isCancelled() { throw ZipArchiveError.cancelled }

                        let toRead: Int = sizeIsUsable
                            ? Int(min(declaredCompressedSize - consumed, UInt64(chunkSize)))
                            : chunkSize

                        // Eingabe für diesen Durchlauf holen.
                        //
                        // WICHTIG (Speicher-Bugfix): Nur nachschieben, wenn
                        // der Decoder seine bisherige Eingabe auch wirklich
                        // verbraucht hat. Sonst würde der neue Quellzeiger
                        // die noch ungelesenen Bytes des alten Blocks
                        // überschreiben – stille Datenbeschädigung. Ist noch
                        // Eingabe offen, wird stattdessen mit einer LEEREN
                        // Eingabe nur weiter ausgegeben (`inflate(Data())`).
                        //
                        // Eine leere Eingabe ist damit ein gültiger Zustand:
                        // Sie bedeutet "keine neuen Bytes, gib nur heraus,
                        // was schon feststeht" (siehe
                        // `maximumOutputPerCall`).
                        var input = Data()
                        if !inflater.hasPendingInput,
                           toRead > 0,
                           let chunk = try handle.read(upToCount: toRead),
                           !chunk.isEmpty {
                            consumed += UInt64(chunk.count)
                            input = chunk
                        }

                        // SPEICHER: Jeder Durchlauf kann bei hoher
                        // Kompressionsrate ein großes Zwischenergebnis
                        // erzeugen. Ein eigener Autorelease-Pool pro
                        // Durchlauf gibt die ObjC-Temporaries sofort wieder
                        // frei.
                        //
                        // WICHTIG: Ein Entpackvorgang läuft hier über
                        // Hunderttausende Durchläufe. Ohne diesen Pool
                        // sammelt sich alles an, was Foundation in
                        // `read`/`write`/`inflate` autoreleased anlegt –
                        // das war der zweite große Speicherfresser beim
                        // Entpacken großer Archive.
                        let produced = try autoreleasepool { () -> (data: Data, finished: Bool) in
                            let plainChunk = try inflater.inflate(input)
                            if !plainChunk.isEmpty {
                                crc.update(plainChunk)
                                try writeHandle.write(contentsOf: plainChunk)
                                bytesProcessed += UInt64(plainChunk.count)
                                report()
                            }
                            return (plainChunk, inflater.didFinish)
                        }

                        reachedEnd = produced.finished

                        // Weder neue Eingabe noch neue Ausgabe noch offene
                        // Eingabe -> es geht nicht mehr weiter. Ob das ein
                        // reguläres Ende ist, entscheidet die Prüfung nach
                        // der Schleife.
                        if !reachedEnd,
                           input.isEmpty,
                           produced.data.isEmpty,
                           !inflater.hasPendingInput {
                            break
                        }
                    }

                    guard reachedEnd else { throw ZipArchiveError.corruptArchive }
                } else {
                    // Methode 0 (Store): Hier gibt es keinen Endmarker, die
                    // Größe MUSS also aus dem Archiv kommen. Fehlt sie
                    // (0/gesättigt), hilft die unkomprimierte Größe.
                    var remaining = entry.compressedSize
                    if remaining == 0 || remaining == 0xFFFF_FFFF {
                        remaining = entry.uncompressedSize == 0xFFFF_FFFF ? 0 : entry.uncompressedSize
                    }
                    while remaining > 0 {
                        if isCancelled() { throw ZipArchiveError.cancelled }

                        let toRead = Int(min(remaining, UInt64(chunkSize)))
                        guard let chunk = try handle.read(upToCount: toRead),
                              chunk.count == toRead else {
                            throw ZipArchiveError.corruptArchive
                        }
                        remaining -= UInt64(toRead)

                        // SPEICHER: siehe Kommentar im Deflate-Zweig oben.
                        try autoreleasepool {
                            crc.update(chunk)
                            try writeHandle.write(contentsOf: chunk)
                            bytesProcessed += UInt64(chunk.count)
                            report()
                        }
                    }
                }

                // Store-Einträge mit Größe 0 (leere Datei) sind ok.
                guard crc.checksum == entry.crc32 || entry.uncompressedSize == 0 else {
                    // GEÄNDERT: eigener Fehler mit dem Namen des Eintrags,
                    // damit die Warnung konkret benennen kann, WAS beschädigt
                    // ist – statt nur "kaputtes Archiv".
                    throw ZipArchiveError.crcMismatch(entry: cleanPath)
                }

                try writeHandle.close()
            } catch {
                try? writeHandle.close()
                try? FileManager.default.removeItem(at: destination)
                throw (error as? ZipArchiveError) ?? ZipArchiveError.writeFailed(underlying: error)
            }

            didExtract(cleanPath, false, destination)
        }

        report(force: true)
    }

    // MARK: Pfad-Härtung

    /// PFLICHT-Sicherheitsschritt: Ein ZIP kann Pfade wie
    /// `../../../../Library/LaunchAgents/x.plist` oder absolute Pfade
    /// enthalten ("Zip Slip"). Hier werden alle gefährlichen Bestandteile
    /// entfernt; zusätzlich fällt macOS-Metadatenmüll raus.
    /// Rückgabe `nil` = Eintrag komplett überspringen.
    static func sanitizedRelativePath(_ raw: String) -> String? {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("/") { path.removeFirst() }

        let components = path.split(separator: "/").map(String.init).filter { component in
            !component.isEmpty && component != "." && component != ".."
        }
        guard !components.isEmpty else { return nil }

        // macOS-Ressourcen-Container und Finder-Metadaten überspringen.
        if components.first == "__MACOSX" { return nil }
        if let last = components.last, last == ".DS_Store" { return nil }
        if components.contains(where: { $0.hasPrefix("._") }) { return nil }

        let isDirectory = raw.hasSuffix("/")
        let joined = components.joined(separator: "/")
        return isDirectory ? joined + "/" : joined
    }

    // MARK: Byte-Helfer

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    /// NEU (ZIP64): 64-Bit-Wert little-endian.
    private static func readUInt64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset + 7 < bytes.count else { return 0 }
        var value: UInt64 = 0
        for i in (0..<8).reversed() {
            value = (value << 8) | UInt64(bytes[offset + i])
        }
        return value
    }

    private static func readUInt16(_ bytes: ArraySlice<UInt8>, _ offset: Int) -> UInt16 {
        readUInt16(Array(bytes), offset)
    }
}