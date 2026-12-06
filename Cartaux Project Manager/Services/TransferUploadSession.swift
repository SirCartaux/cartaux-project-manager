import AppKit
import Observation
import WebKit

/// NEU (transfer.it-Upload-Feature): EINE laufende Upload-Session – also
/// genau eine `WKWebView` samt der Datei, die dort hochgeladen werden soll.
/// Lebt in `TransferUploadManager.sessions` und damit unabhängig davon, ob
/// `ProjectDetailView` gerade existiert oder das Panel sichtbar ist.
///
/// Bewusst KEIN `NSObject`-Subclass trotz `WKNavigationDelegate`/
/// `WKUIDelegate`-Bedarf: Die Delegate-Rolle übernimmt der kleine
/// `WebViewDelegateProxy` unten (reines AppKit-Objekt, hält nur Closures).
/// Damit bleibt diese Klasse eine saubere `@Observable`-Swift-Klasse
/// (gleiches Muster wie `ProjectManager`), ohne dass die
/// Observation-Makros mit der `NSObject`-Vererbung interagieren müssen.
@MainActor
@Observable
final class TransferUploadSession: Identifiable {

    /// Grober Fortschritt dieser Session – rein für die Anzeige in
    /// `TransferUploadPaneView` (kleine Statuszeile über der WebView).
    enum Phase: Equatable {
        /// transfer.it wird geladen.
        case loading
        /// Seite ist fertig geladen, wir warten auf das Erscheinen der
        /// Ablage-Fläche ("Dateien hinzufügen") – siehe `probeScript`
        /// unten. Ohne dieses Warten läuft ein zu früher Drop ins Leere,
        /// weil transfer.it sein eigenes Upload-JS zu diesem Zeitpunkt
        /// noch nicht fertig initialisiert hat.
        case waitingForDropZone
        /// Ablage-Fläche war da, der simulierte Drop wurde ausgelöst (Weg A).
        case dropSimulated
        /// Die Seite hat auf den simulierten Drop reagiert (echtes
        /// DOM-`drop`-Event beobachtet) – ab hier läuft der Upload in der
        /// Seite selbst, wir mischen uns nicht mehr ein.
        case uploading
        /// Weg A hat nichts ausgelöst, es lief der Fallback über das
        /// `<input type="file">` der Seite (siehe `runFileInputFallback`).
        case fallbackUsed
        /// Der "Übertragen"-Button (Bestätigungs-Bildschirm) wurde
        /// automatisch angeklickt – die Seite verarbeitet den Upload.
        case finalizing
        /// Der Upload ist fertig, der große "Link kopieren"-Button wurde
        /// automatisch angeklickt – wir warten jetzt darauf, dass die
        /// Seite den fertigen Freigabe-Link ins Textfeld schreibt.
        case awaitingLink
        /// Der Link wurde erfolgreich in die native Zwischenablage
        /// geschrieben – Endzustand.
        case completed
        /// Seite konnte nicht geladen werden.
        case failed(String)
    }

    // MARK: - Identität

    /// `Identifiable` über die Projekt-ID – pro Projekt gibt es per
    /// Definition höchstens eine Session (siehe
    /// `TransferUploadManager.canBeginUpload`).
    var id: UUID { projectID }

    let projectID: UUID
    /// Aktuell nur informativ mitgeführt (z.B. für spätere Logs/Anzeige
    /// "Kunde X – Projekt Y lädt hoch"), bewusst jetzt schon dabei, damit
    /// die Session nicht später nachträglich um Kontext erweitert werden
    /// muss.
    let clientID: UUID

    /// ENTSCHEIDUNG (offene Frage 1): genau EINE Datei pro Session.
    let fileURL: URL

    // MARK: - Zustand

    let webView: WKWebView

    /// Nur die SICHTBARKEIT der rechten Hälfte – niemals ein Grund, die
    /// WebView zu zerstören (siehe `TransferItWebView`).
    var isPanelOpen: Bool = true

    private(set) var phase: Phase = .loading

    /// Wird aufgerufen, sobald der fertige Link erfolgreich NATIV in die
    /// Zwischenablage geschrieben wurde (siehe `handleProbeMessage`,
    /// Fall `"linkReady"`). `TransferUploadManager` hängt hier die
    /// App-weite Erfolgsmeldung (grünes Toast) ein – bewusst als Closure
    /// statt einer direkten Abhängigkeit auf den Manager, damit diese
    /// Klasse den Manager nicht kennen muss.
    var onLinkCopied: ((String) -> Void)?

    /// Verhindert, dass der native Drop MEHRFACH ausgelöst wird – sowohl
    /// wenn `dropZoneReady` und der Sicherheitsnetz-Timer (siehe
    /// `scheduleDropZoneFallback`) fast gleichzeitig feuern, als auch wenn
    /// die Seite intern navigiert und dadurch ein zweites `didFinish`
    /// auslöst.
    private var didAttemptDrop = false

    /// Security-Scope für die hochzuladende Datei: Sie liegt im "Overall
    /// Folder" des Nutzers, auf den die App nur über den gespeicherten
    /// Bookmark zugreifen darf. `ProjectDetailView` hält den Zugriff zwar
    /// für ihre Lebensdauer offen – die Session überlebt die View aber
    /// bewusst, deshalb hier ein EIGENER, session-eigener Zugriff mit
    /// passendem Gegenstück in `teardown()`.
    private var isAccessingSecurityScope = false

    /// Sicherheitsnetz: Meldet die Seite die Ablage-Fläche nicht innerhalb
    /// dieser Zeit über `dropZoneReady` (z.B. weil sich das Markup der
    /// Seite geändert hat), wird trotzdem versucht – lieber ein zu später
    /// Drop als gar keiner.
    private var dropZoneFallbackTask: Task<Void, Never>?

    /// Automatischer Fallback: Zeigt die Seite ein paar Sekunden nach dem
    /// simulierten Drop keinerlei Reaktion, wird auf Weg C umgeschaltet.
    /// Als `Task` statt `DispatchWorkItem`, damit die Fortsetzung sauber
    /// auf dem MainActor landet (die Klasse ist `@MainActor`-isoliert).
    private var fallbackTask: Task<Void, Never>?

    /// MUSS stark gehalten werden: `WKWebView.navigationDelegate`/
    /// `.uiDelegate` sind beide `weak`.
    private let delegateProxy: WebViewDelegateProxy

    // MARK: - Init

    init(projectID: UUID, clientID: UUID, fileURL: URL) {
        self.projectID = projectID
        self.clientID = clientID
        self.fileURL = fileURL

        let proxy = WebViewDelegateProxy()
        self.delegateProxy = proxy

        let configuration = WKWebViewConfiguration()

        // NEU: Eine Kette von Beobachtungen, die Swift jeweils GENAU DANN
        // informieren, wenn der nächste automatische Schritt sicher
        // ausgeführt werden kann – statt fest verdrahteter Wartezeiten:
        //
        // 1. "Dateien hinzufügen" (Ablage-Fläche) da -> nativer Drop wird
        //    ausgelöst (siehe `beginSimulatedDropIfNeeded` in Swift).
        // 2. Echter `drop`/`change` beobachtet -> Upload läuft, ab jetzt
        //    wird auf den "Übertragen"-Button gewartet.
        // 3. "Übertragen"-Button aktionsfähig -> anklicken, ab jetzt wird
        //    auf den großen "Link kopieren"-Button gewartet.
        // 4. "Link kopieren"-Button aktionsfähig -> anklicken, ab jetzt
        //    wird auf einen befüllten Link im Textfeld gewartet.
        // 5. Link-Textfeld hat einen Wert -> nach kurzer Verzögerung wird
        //    der Link an Swift gemeldet (dort NATIV in die Zwischenablage
        //    geschrieben, siehe unten) und zusätzlich der kleine
        //    Kopier-Icon-Button der Seite mitgeklickt.
        //
        // WICHTIG (Bugfix "Klick auf 'Übertragen' tat nichts"): Manche
        // Seiten rendern spätere Bildschirme schon VORAB im DOM (nur
        // versteckt/deaktiviert). Ein naiver `querySelector`-Fund würde
        // dann sofort beim Laden treffen und auf einen zu diesem
        // Zeitpunkt noch deaktivierten/unsichtbaren Button klicken – das
        // verpufft folgenlos. Deshalb mehrschichtig abgesichert:
        // - Jede Stufe startet ihre Suche erst, nachdem die VORHERIGE
        //   Stufe tatsächlich abgeschlossen wurde (nicht alle gleichzeitig
        //   ab Seitenstart).
        // - `isActionable(...)` verlangt sichtbar UND nicht deaktiviert.
        // - `MutationObserver` beobachtet zusätzlich Attribut-Änderungen
        //   (`disabled`/`class`/`style`/`aria-disabled`), PLUS ein
        //   Polling-Fallback alle 400ms als Sicherheitsnetz (deckt auch
        //   per JS-Property gesetzte Werte ab, z.B. `input.value = ...`,
        //   die keine beobachtbare DOM-Mutation auslösen).
        // - Jeder Klick wird als vollständige Event-Sequenz simuliert
        //   (`pointerdown`/`mousedown`/`pointerup`/`mouseup`/`click`),
        //   nicht nur `.click()`.
        //
        // Der eigentliche Zwischenablage-Schreibvorgang für den fertigen
        // Link passiert BEWUSST NICHT über einen simulierten Klick,
        // sondern nativ in Swift (siehe `copyLinkToPasteboard`): Web-
        // Clipboard-APIs verlangen üblicherweise eine "trusted"
        // Nutzergeste, die ein synthetischer Klick nicht zuverlässig
        // erfüllt – der zusätzliche Klick auf den kleinen Kopier-Button
        // unten ist nur für ein eventuelles visuelles "Kopiert!"-Feedback
        // der Seite selbst, nicht der garantierte Weg.
        let probeScript = WKUserScript(
            source: """
            (function () {
              const notify = (name, payload) => {
                try {
                  const message = payload === undefined ? { name: name } : { name: name, payload: payload };
                  window.webkit.messageHandlers.transferUploadProbe.postMessage(message);
                } catch (e) { /* Handler (noch) nicht da – bewusst ignorieren */ }
              };

              // NEU (Bugfix "Watcher laufen nach dem Schließen weiter"):
              // ALLE Watcher-Ressourcen (Observer + Timer) landen in einer
              // globalen Liste. `teardown()` kann sie darüber von außen mit
              // EINEM Aufruf abräumen – ohne diese Liste liefen die
              // 400ms-Intervalle und die MutationObserver nach dem Schließen
              // der Session unbegrenzt weiter: `removeAllUserScripts()`
              // betrifft nur ZUKÜNFTIG geladene Seiten, und `stopLoading()`
              // beendet bereits laufendes JavaScript nicht.
              window.__cartauxProbeResources = { observers: [], intervals: [], timeouts: [] };
              window.__cartauxProbeCleanup = function () {
                try {
                  const resources = window.__cartauxProbeResources;
                  if (!resources) return;
                  for (const observer of resources.observers) {
                    try { observer.disconnect(); } catch (e) {}
                  }
                  for (const id of resources.intervals) { try { clearInterval(id); } catch (e) {} }
                  for (const id of resources.timeouts) { try { clearTimeout(id); } catch (e) {} }
                  resources.observers = [];
                  resources.intervals = [];
                  resources.timeouts = [];
                } catch (e) {}
              };

              // Bequemer Ersatz für `setTimeout`, der die ID gleich in der
              // Aufräum-Liste registriert (siehe `__cartauxProbeCleanup`).
              function trackedTimeout(fn, ms) {
                const id = setTimeout(fn, ms);
                window.__cartauxProbeResources.timeouts.push(id);
                return id;
              }

              // Generischer Watcher: MutationObserver (inkl. Attribut-
              // Änderungen) PLUS periodisches Nachpollen, ruft `onFound`
              // GENAU EINMAL auf, sobald `finder()` etwas liefert.
              function watchUntil(finder, onFound, timeoutMs) {
                let done = false;
                function attempt() {
                  if (done) return;
                  const el = finder();
                  if (el) {
                    done = true;
                    cleanup();
                    onFound(el);
                  }
                }
                const observer = new MutationObserver(attempt);
                observer.observe(document.documentElement, {
                  childList: true,
                  subtree: true,
                  attributes: true,
                  attributeFilter: ['disabled', 'class', 'style', 'aria-disabled']
                });
                const intervalId = setInterval(attempt, 400);
                // NEU: in der globalen Aufräum-Liste registrieren.
                const resources = window.__cartauxProbeResources;
                resources.observers.push(observer);
                resources.intervals.push(intervalId);
                // BUGFIX ("Link kopieren"-Button wird nicht automatisch
                // geklickt): `timeoutMs` ist jetzt optional. Stufen, die auf
                // den TATSÄCHLICHEN Datei-Upload zur transfer.it-Seite
                // warten (Stufe 4/5, ab Klick auf "Übertragen"), dürfen
                // KEIN kurzes, festes Timeout haben – ein Upload kann je
                // nach Dateigröße/Verbindung mehrere Minuten dauern. Bisher
                // liefen `observer`/`intervalId` nach 30s fest in
                // `cleanup()`, obwohl die Seite zu dem Zeitpunkt oft noch
                // gar nicht fertig war ("Abgeschlossen!" + Button kamen
                // dann später – aber niemand hat mehr zugesehen). Wird kein
                // `timeoutMs` übergeben, läuft die Beobachtung unbegrenzt
                // weiter, bis `onFound` greift (oder die Seite/Session
                // beendet wird).
                const timeoutId = (timeoutMs == null) ? null : setTimeout(() => { done = true; cleanup(); }, timeoutMs);
                if (timeoutId !== null) resources.timeouts.push(timeoutId);
                function cleanup() {
                  observer.disconnect();
                  clearInterval(intervalId);
                  if (timeoutId !== null) clearTimeout(timeoutId);
                }
                attempt();
              }

              function isActionable(el) {
                if (!el || el.disabled || el.getAttribute('aria-disabled') === 'true') return false;
                const style = window.getComputedStyle(el);
                if (style.display === 'none' || style.visibility === 'hidden' || parseFloat(style.opacity) === 0) return false;
                const rect = el.getBoundingClientRect();
                return rect.width > 0 && rect.height > 0;
              }

              function simulateClick(el) {
                const rect = el.getBoundingClientRect();
                const x = rect.left + rect.width / 2;
                const y = rect.top + rect.height / 2;
                const opts = { bubbles: true, cancelable: true, composed: true, clientX: x, clientY: y, view: window };
                ['pointerdown', 'mousedown', 'pointerup', 'mouseup', 'click'].forEach((type) => {
                  const EventCtor = type.startsWith('pointer') && window.PointerEvent ? PointerEvent : MouseEvent;
                  el.dispatchEvent(new EventCtor(type, opts));
                });
              }

              // Stufe 1: Ablage-Fläche.
              watchUntil(
                () => Array.from(document.querySelectorAll('span')).find(
                  (el) => el.textContent.trim() === 'Dateien hinzufügen'
                ),
                () => notify('dropZoneReady'),
                20000
              );

              // Stufe 3: "Übertragen"-Button – Suche startet erst nach
              // Stufe 2 (echter drop/change, siehe Event-Listener unten).
              let transferButtonWatchStarted = false;
              function watchForTransferButton() {
                if (transferButtonWatchStarted) return;
                transferButtonWatchStarted = true;

                watchUntil(
                  () => {
                    const btn = document.querySelector('button.js-get-link-button');
                    return isActionable(btn) ? btn : null;
                  },
                  (button) => {
                    trackedTimeout(() => {
                      simulateClick(button);
                      notify('transferButtonClicked');
                      watchForCopyLinkButton();
                    }, 400);
                  },
                  30000
                );
              }

              // Stufe 4: großer "Link kopieren"-Button – Suche startet
              // erst nach dem Klick auf "Übertragen".
              //
              // BUGFIX (Button wird nicht automatisch geklickt): Verlässt
              // sich nicht mehr NUR auf `button.js-copy-link`. Beobachtet
              // wird ab jetzt zusätzlich die Überschrift "Abgeschlossen!",
              // die laut Beobachtung GENAU in dem Moment erscheint, in dem
              // auch der Button einsatzbereit wird – das ist das
              // zuverlässigste Signal für "Fertig-Screen ist jetzt da".
              // Erst wenn diese Überschrift im DOM steht, wird überhaupt
              // nach dem Button gesucht (verhindert außerdem, dass ein
              // gleich benannter/klassiger, aber noch nicht gemeinter
              // Button aus einem früheren Zwischenzustand fälschlich
              // getroffen wird). Zusätzlich zur Klasse gibt es einen
              // Text-Fallback ("Link kopieren"), falls die Klasse allein
              // mal nicht (mehr) zuverlässig auf das richtige Element
              // zeigt.
              let copyLinkButtonWatchStarted = false;
              function watchForCopyLinkButton() {
                if (copyLinkButtonWatchStarted) return;
                copyLinkButtonWatchStarted = true;

                function completedHeadingVisible() {
                  return Array.from(document.querySelectorAll('h4')).some(
                    (el) => el.textContent.trim() === 'Abgeschlossen!'
                  );
                }

                function findCopyLinkButton() {
                  const byClass = document.querySelector('button.js-copy-link');
                  if (isActionable(byClass)) return byClass;
                  const byText = Array.from(document.querySelectorAll('button')).find(
                    (el) => el.textContent.trim() === 'Link kopieren' && isActionable(el)
                  );
                  return byText || null;
                }

                // Kein Timeout (siehe Kommentar bei `watchUntil`): Ab hier
                // wird auf den ECHTEN Server-Upload gewartet, dessen Dauer
                // wir nicht kennen.
                watchUntil(
                  () => {
                    if (!completedHeadingVisible()) return null;
                    return findCopyLinkButton();
                  },
                  (button) => {
                    trackedTimeout(() => {
                      simulateClick(button);
                      notify('copyLinkButtonClicked');
                      watchForLinkValue();
                    }, 400);
                  },
                  null
                );
              }

              // Stufe 5: befülltes Link-Textfeld – Suche startet erst
              // nach dem Klick auf den großen "Link kopieren"-Button.
              let linkValueWatchStarted = false;
              function watchForLinkValue() {
                if (linkValueWatchStarted) return;
                linkValueWatchStarted = true;

                // Auch hier kein Timeout – das Textfeld füllt die Seite
                // erst, nachdem der Upload wirklich abgeschlossen ist.
                watchUntil(
                  () => {
                    const input = document.querySelector('input[name="lrb-link"]');
                    return (input && input.value && input.value.trim().length > 0) ? input : null;
                  },
                  (input) => {
                    const link = input.value.trim();
                    // Auf ausdrücklichen Wunsch: kurze Verzögerung, bevor
                    // überhaupt irgendetwas kopiert wird.
                    trackedTimeout(() => {
                      const copyIconButton = document.querySelector('button.js-copy-to-clipboard');
                      if (isActionable(copyIconButton)) {
                        simulateClick(copyIconButton);
                      }
                      // Der garantierte Schreibvorgang passiert nativ in
                      // Swift, siehe Kommentar bei `probeScript` oben.
                      notify('linkReady', link);
                    }, 500);
                  },
                  null
                );
              }

              window.addEventListener('drop', () => {
                notify('drop');
                watchForTransferButton();
              }, true);
              window.addEventListener('change', (e) => {
                if (e.target && e.target.type === 'file') {
                  notify('change');
                  watchForTransferButton();
                }
              }, true);
            })();
            """,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        configuration.userContentController.addUserScript(probeScript)

        // WICHTIG (zwei Fallen auf einmal):
        // 1. `WKWebView` KOPIERT seine Configuration beim Erzeugen –
        //    Skript und Message-Handler müssen deshalb VORHER registriert
        //    sein, spätere Änderungen an `configuration` verpuffen.
        // 2. `WKUserContentController` hält seinen Message-Handler STARK.
        //    Ohne den Weak-Proxy hielte die WebView ihre eigene Session am
        //    Leben (Retain-Cycle), `endSession` gäbe nichts frei.
        configuration.userContentController.add(
            WeakScriptMessageHandler(proxy),
            name: "transferUploadProbe"
        )

        self.webView = WKWebView(frame: .zero, configuration: configuration)

        delegateProxy.onDidFinish = { [weak self] in self?.handlePageLoaded() }
        delegateProxy.onDidFail = { [weak self] message in self?.handleLoadFailure(message) }
        delegateProxy.onProbeMessage = { [weak self] name, payload in self?.handleProbeMessage(name, payload: payload) }
        // Weg C automatisch statt manuell: Klickt die Seite (bzw. unser
        // Fallback-Skript) ihr `<input type="file">` an, öffnet WebKit
        // normalerweise einen NSOpenPanel. Wir beantworten ihn direkt mit
        // der zu übertragenden Datei – der Nutzer sieht also gar keinen
        // Dateidialog, der Fallback bleibt damit vollautomatisch.
        delegateProxy.onOpenPanel = { [weak self] in
            guard let self else { return [] }
            return [self.fileURL]
        }

        webView.navigationDelegate = delegateProxy
        webView.uiDelegate = delegateProxy
    }

    // MARK: - Ablauf

    func start() {
        isAccessingSecurityScope = fileURL.startAccessingSecurityScopedResource()
        phase = .loading
        webView.load(URLRequest(url: TransferUploadConstants.transferURL))
    }

    /// Endgültiges Abräumen (X-Button / App-Ende). Bewusst symmetrisch zu
    /// `init`/`start`: Delegates lösen, Message-Handler entfernen,
    /// Security-Scope schließen.
    func teardown() {
        dropZoneFallbackTask?.cancel()
        dropZoneFallbackTask = nil
        fallbackTask?.cancel()
        fallbackTask = nil

        // NEU (Bugfix "WebView arbeitet nach dem Schließen weiter"):
        // ZUERST die im gerade geladenen Dokument noch laufenden Watcher
        // stoppen (MutationObserver + 400ms-Polling-Intervalle, siehe den
        // Probe-Script oben). `removeAllUserScripts()` unten betrifft nur
        // ZUKÜNFTIG geladene Seiten, und `stopLoading()` beendet bereits
        // laufendes JavaScript nicht – ohne diesen Aufruf liefen die Timer
        // bis zum endgültigen Freigeben der `WKWebView` weiter und haben
        // dabei permanent den Main-Thread mit `postMessage`-Rückrufen
        // beschäftigt.
        //
        // Reihenfolge bewusst VOR `stopLoading()`: Beide Aufrufe gehen als
        // Nachrichten an denselben Web-Content-Prozess und werden dort in
        // Sende-Reihenfolge abgearbeitet.
        webView.evaluateJavaScript("window.__cartauxProbeCleanup && window.__cartauxProbeCleanup();")

        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeAllUserScripts()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "transferUploadProbe")

        if isAccessingSecurityScope {
            fileURL.stopAccessingSecurityScopedResource()
            isAccessingSecurityScope = false
        }
    }

    // MARK: - Seiten-Callbacks

    private func handlePageLoaded() {
        // Ignoriert ein zweites `didFinish` (z.B. weil die Seite intern
        // navigiert oder ein Redirect folgt) – ab `waitingForDropZone`
        // läuft der eigentliche Ablauf bereits.
        guard phase == .loading else { return }
        phase = .waitingForDropZone
        scheduleDropZoneFallback()
    }

    private func handleLoadFailure(_ message: String) {
        dropZoneFallbackTask?.cancel()
        dropZoneFallbackTask = nil
        fallbackTask?.cancel()
        fallbackTask = nil
        phase = .failed(message)
    }

    private func handleProbeMessage(_ name: String, payload: String?) {
        switch name {
        case "dropZoneReady":
            // Die Ablage-Fläche ist da – jetzt darf der native Drop los.
            beginSimulatedDropIfNeeded()

        case "drop", "change":
            // Die Seite hat auf den simulierten Drop (oder auf den
            // Fallback-Input) reagiert – ab hier ist nichts mehr zu tun.
            fallbackTask?.cancel()
            fallbackTask = nil
            if phase != .fallbackUsed {
                phase = .uploading
            }

        case "transferButtonClicked":
            // Der "Übertragen"-Button wurde bereits IN JS geklickt (siehe
            // `probeScript`) – hier wird nur noch der Status nachgezogen.
            phase = .finalizing

        case "copyLinkButtonClicked":
            // Der große "Link kopieren"-Button wurde bereits IN JS
            // geklickt – wir warten jetzt auf den befüllten Link.
            phase = .awaitingLink

        case "linkReady":
            // Der GARANTIERTE Schreibvorgang: nativ, unabhängig davon, ob
            // der zusätzliche simulierte Klick auf den kleinen
            // Kopier-Button der Seite selbst etwas bewirkt hat.
            if let payload, !payload.isEmpty {
                copyLinkToPasteboard(payload)
                phase = .completed
                onLinkCopied?(payload)
            } else {
                phase = .failed("Kein Link im Textfeld gefunden.")
            }

        default:
            break
        }
    }

    /// Schreibt den fertigen Freigabe-Link nativ in die allgemeine
    /// macOS-Zwischenablage. Bewusst NICHT über die Web-Clipboard-API der
    /// Seite (siehe ausführliche Begründung beim `probeScript` oben).
    private func copyLinkToPasteboard(_ link: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(link, forType: .string)
    }

    // MARK: - Weg A: nativen Datei-Drop auf die WebView simulieren

    /// Sicherheitsnetz für `waitingForDropZone`: Meldet die Seite
    /// "dropZoneReady" nicht innerhalb dieser Zeit (z.B. weil sich das
    /// Markup geändert hat), wird trotzdem versucht.
    private func scheduleDropZoneFallback() {
        dropZoneFallbackTask?.cancel()
        dropZoneFallbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled else { return }
            self?.beginSimulatedDropIfNeeded()
        }
    }

    /// Einziger Einstiegspunkt für den ersten `attemptSimulatedDrop`-Aufruf
    /// – über `didAttemptDrop` dagegen abgesichert, dass `dropZoneReady`
    /// und der Sicherheitsnetz-Timer sich nicht gegenseitig doppelt
    /// auslösen.
    private func beginSimulatedDropIfNeeded() {
        guard !didAttemptDrop else { return }
        didAttemptDrop = true

        dropZoneFallbackTask?.cancel()
        dropZoneFallbackTask = nil

        attemptSimulatedDrop(remainingRetries: 5)
    }

    /// Ruft von Hand exakt die Sequenz auf, die AppKit sonst beim echten
    /// Ziehen einer Datei über die WebView auslöst. `WKWebView`
    /// implementiert das Ziel-Ende (`NSDraggingDestination`) nativ und
    /// erzeugt daraus die DOM-Events `dragenter`/`dragover`/`drop` – wir
    /// lösen also nur den bereits vorhandenen, nativen Pfad aus, statt ihn
    /// nachzubauen.
    ///
    /// ACHTUNG (bewusst benannt): Das ist kein dokumentiertes API-Feature.
    /// Deshalb gibt es weiter unten den automatischen Fallback über das
    /// `<input type="file">` der Seite – schlägt die Simulation fehl,
    /// merkt der Nutzer im Idealfall nichts davon.
    ///
    /// NICHT über `didAttemptDrop` abgesichert (das übernimmt bereits
    /// `beginSimulatedDropIfNeeded`) – hier laufen die reinen
    /// Wiederholungsversuche, falls die WebView noch nicht in einem
    /// Fenster hängt.
    private func attemptSimulatedDrop(remainingRetries: Int) {
        guard let window = webView.window, webView.bounds.width > 1 else {
            guard remainingRetries > 0 else {
                scheduleFallback(after: 0)
                return
            }
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                self?.attemptSimulatedDrop(remainingRetries: remainingRetries - 1)
            }
            return
        }

        // `NSDraggingInfo.draggingLocation` ist laut Doku in
        // FENSTER-Koordinaten angegeben – nicht in denen der Ziel-View.
        let centerInWebView = NSPoint(x: webView.bounds.midX, y: webView.bounds.midY)
        let locationInWindow = webView.convert(centerInWebView, to: nil)

        let info = SimulatedFileDraggingInfo(
            fileURLs: [fileURL],
            destinationWindow: window,
            locationInWindow: locationInWindow
        )

        let didDrop = performDrop(info: info, on: webView)

        phase = .dropSimulated

        // Auch wenn `performDragOperation` `true` meldet, heißt das noch
        // nicht, dass die SEITE etwas damit angefangen hat. Der echte
        // Beweis ist erst das DOM-`drop`-Event (siehe `probeScript`) –
        // bleibt es aus, übernimmt der Fallback.
        scheduleFallback(after: didDrop ? 3.0 : 0.5)
    }

    /// Probiert die WebView selbst und – falls die den Drop nicht annimmt –
    /// ihre Unter-Views (WebKit schiebt die eigentliche Content-View je
    /// nach Systemversion unterschiedlich tief in die Hierarchie).
    private func performDrop(info: SimulatedFileDraggingInfo, on root: NSView) -> Bool {
        for candidate in Self.dropCandidates(in: root) {
            // Über das Protokoll statt direkt auf `NSView` aufgerufen: die
            // Drag-Methoden sind in ObjC optional, der Umweg über
            // `NSDraggingDestination` ist der klar definierte Weg.
            guard let target = candidate as? NSDraggingDestination else { continue }

            let entered = target.draggingEntered?(info) ?? []
            guard !entered.isEmpty else { continue }

            _ = target.draggingUpdated?(info)
            guard target.prepareForDragOperation?(info) ?? true else {
                target.draggingExited?(info)
                continue
            }
            let performed = target.performDragOperation?(info) ?? false
            target.concludeDragOperation?(info)
            if performed { return true }
        }
        return false
    }

    /// Tiefste Views zuerst – das entspricht der Reihenfolge, in der AppKit
    /// beim echten Drag ein Ziel suchen würde.
    private static func dropCandidates(in root: NSView) -> [NSView] {
        var result: [NSView] = []
        for subview in root.subviews {
            result.append(contentsOf: dropCandidates(in: subview))
        }
        result.append(root)
        return result
    }

    // MARK: - Weg C: Fallback über das Datei-Feld der Seite

    private func scheduleFallback(after delay: TimeInterval) {
        fallbackTask?.cancel()
        fallbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.runFileInputFallback()
        }
    }

    /// Sucht das (sichtbare oder versteckte) Datei-Feld der Seite und
    /// klickt es an. Den daraufhin von WebKit angeforderten Datei-Dialog
    /// beantwortet `delegateProxy.onOpenPanel` direkt mit `fileURL` – es
    /// erscheint also kein Dialog, der Nutzer muss nichts bestätigen.
    private func runFileInputFallback() {
        fallbackTask = nil
        phase = .fallbackUsed

        let js = """
        (function () {
          const input = document.querySelector('input[type=file]');
          if (!input) return false;
          input.click();
          return true;
        })();
        """
        webView.evaluateJavaScript(js) { result, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if (result as? Bool) != true {
                    self.phase = .failed("Kein Datei-Feld auf der Seite gefunden.")
                }
            }
        }
    }
}

// MARK: - Delegate-Proxy

/// Hält die WebKit-Delegate-Rollen für `TransferUploadSession`, damit diese
/// selbst kein `NSObject` sein muss (siehe Kommentar am Typ oben). Reine
/// Weiterleitung, enthält keinerlei eigene Logik.
private final class WebViewDelegateProxy: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    var onDidFinish: (() -> Void)?
    var onDidFail: ((String) -> Void)?
    /// `name` = der Nachrichtentyp (z.B. "dropZoneReady"), `payload` =
    /// optionale Nutzlast (aktuell nur beim fertigen Link befüllt, siehe
    /// `"linkReady"` in `handleProbeMessage`).
    var onProbeMessage: ((_ name: String, _ payload: String?) -> Void)?
    /// Liefert die Dateien, mit denen ein von der Seite angeforderter
    /// Datei-Dialog OHNE Nutzerinteraktion beantwortet wird.
    var onOpenPanel: (() -> [URL])?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onDidFinish?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        onDidFail?(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        onDidFail?(error.localizedDescription)
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let urls = onOpenPanel?() ?? []
        completionHandler(urls.isEmpty ? nil : urls)
    }

    /// Der JS-Teil (`probeScript`) schickt immer ein Objekt der Form
    /// `{ name: "...", payload: "..." }` (bzw. ganz ohne `payload`, wenn
    /// keine Nutzlast nötig ist) – kein einfacher String mehr.
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let name = body["name"] as? String else { return }
        let payload = body["payload"] as? String
        onProbeMessage?(name, payload)
    }
}

/// `WKUserContentController` hält Message-Handler STARK – dieser Proxy
/// bricht den daraus entstehenden Retain-Cycle auf (Standard-Muster bei
/// WKWebView).
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
