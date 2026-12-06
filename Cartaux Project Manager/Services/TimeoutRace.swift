//
//  TimeoutRace.swift
//  Cartaux Project Manager
//


//
//  MediaMetadataConcurrency.swift
//  Cartaux Project Manager
//


import Foundation
import os

// MARK: - Timeout-Race

/// NEU (Asset-Info-Tooltip, Phase 5): Lässt eine Operation gegen eine Uhr
/// laufen und liefert, was zuerst fertig ist.
///
/// WARUM KEINE `withThrowingTaskGroup`: Eine Task-Gruppe kehrt erst zurück,
/// wenn ALLE Kinder beendet sind. Steckt die Operation in einem
/// blockierenden Aufruf fest (ImageIO oder `AVAssetReader` auf einem
/// hängenden Netzlaufwerk), reagiert sie nicht auf `cancel()` – die Gruppe
/// würde weiter warten, und der Timeout wäre wirkungslos.
///
/// Hier laufen Operation und Uhr deshalb als UNGEBUNDENE Tasks, die ihr
/// Ergebnis in einen `AsyncStream` schreiben. Der Aufrufer wartet nur auf das
/// ERSTE Element und lässt den Verlierer zurück ("abandoned"): Ein
/// festhängender Task läuft im Hintergrund weiter aus, sein Ergebnis wird
/// verworfen. Damit das keine Threads des Swift-Concurrency-Pools blockiert,
/// gehört blockierende Arbeit in `BlockingWork` (siehe unten).
nonisolated enum TimeoutRace {

    enum Outcome<T: Sendable>: Sendable {
        case value(T)
        case failure(any Error)
        case timedOut
        /// Der AUFRUFENDE Task wurde abgebrochen.
        case cancelled
    }

    static func run<T: Sendable>(
        timeout: Duration,
        operation: @escaping @Sendable () async throws -> T
    ) async -> Outcome<T> {
        let (stream, continuation) = AsyncStream.makeStream(of: Outcome<T>.self)

        let work = Task {
            do {
                continuation.yield(.value(try await operation()))
            } catch {
                continuation.yield(.failure(error))
            }
            continuation.finish()
        }

        let timer = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { continuation.yield(.timedOut) }
            continuation.finish()
        }

        let first: Outcome<T>? = await withTaskCancellationHandler {
            var iterator = stream.makeAsyncIterator()
            return await iterator.next()
        } onCancel: {
            work.cancel()
            timer.cancel()
        }

        // Den Verlierer aufräumen (der Gewinner ist bereits fertig, das
        // Abbrechen also wirkungslos).
        work.cancel()
        timer.cancel()

        if Task.isCancelled { return .cancelled }
        return first ?? .cancelled
    }
}

// MARK: - Blockierende Arbeit

/// NEU (Asset-Info-Tooltip, Phase 5): Führt BLOCKIERENDE Aufrufe
/// (Dateisystem, ImageIO, `AVAssetReader`, VideoToolbox) auf einer
/// GCD-Queue aus – NICHT im Thread-Pool von Swift Concurrency.
///
/// Auch `Task.detached` läuft im kooperativen Pool, der nur etwa so viele
/// Threads hat wie die CPU Kerne. Hängt ein Lesezugriff auf einem toten
/// Netzlaufwerk, blockiert er dort einen dieser Threads – bei ein paar
/// abgelaufenen Timeouts wäre der Pool erschöpft und die GESAMTE App
/// (auch alles Unbeteiligte mit `await`) bliebe stehen. GCD startet bei
/// blockierten Threads dagegen einfach weitere.
///
/// Abbruch wird bewusst NICHT durchgereicht: Ein blockierter Aufruf lässt
/// sich ohnehin nicht unterbrechen. Das Ergebnis wird vom Aufrufer
/// verworfen (siehe `TimeoutRace`).
nonisolated enum BlockingWork {

    private final class Cancellation: Sendable {
        private let flag = OSAllocatedUnfairLock(initialState: false)
        var isCancelled: Bool { flag.withLock { $0 } }
        func cancel() { flag.withLock { $0 = true } }
    }

    private static let queue = DispatchQueue(
        label: "cartaux.mediametadata.blocking",
        qos: .utility,
        attributes: .concurrent
    )

    static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    static func runThrowing<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    /// GCD has no Swift task context. Forward cancellation explicitly for
    /// bounded synchronous sample loops; keep waiting until they actually exit.
    static func runCancellable<T: Sendable>(
        _ work: @escaping @Sendable (@Sendable () -> Bool) -> T
    ) async -> T {
        let cancellation = Cancellation()
        return await withTaskCancellationHandler {
            if Task.isCancelled { cancellation.cancel() }
            return await run { work { cancellation.isCancelled } }
        } onCancel: {
            cancellation.cancel()
        }
    }
}
