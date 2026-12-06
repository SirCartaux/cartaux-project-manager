import AppKit
import Foundation

// MARK: - Textformate

nonisolated enum DocumentViewerTextFormat {
    case plain
    case rtf
    case officeOpenXML
    case docFormat
    case openDocument
    case html

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "txt", "text", "md", "markdown", "log", "json", "xml", "plist",
             "yaml", "yml", "swift", "js", "ts", "css", "sh", "ini", "conf":
            self = .plain
        case "rtf":
            self = .rtf
        case "docx", "docm", "dotx":
            self = .officeOpenXML
        case "doc":
            self = .docFormat
        case "odt":
            self = .openDocument
        case "html", "htm":
            self = .html
        default:
            return nil
        }
    }

    var documentType: NSAttributedString.DocumentType {
        switch self {
        case .plain: return .plain
        case .rtf: return .rtf
        case .officeOpenXML: return .officeOpenXML
        case .docFormat: return .docFormat
        case .openDocument: return .openDocument
        case .html: return .html
        }
    }
}

// MARK: - Text-Laden

nonisolated enum DocumentViewerTextLoadResult {
    case plain(String)
    case rich(NSAttributedString)
    case failure(String)
    case quickLook
}

nonisolated enum DocumentViewerTextLoader {

    static let maximumPlainTextBytes = 32 * 1024 * 1024
    static let maximumRichTextBytes = 96 * 1024 * 1024

    static func load(url: URL, format: DocumentViewerTextFormat) -> DocumentViewerTextLoadResult {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0

        switch format {
        case .html:
            // AppKit's HTML importer uses WebKit and is not safe on this
            // background queue. Use the system preview for HTML documents.
            return .quickLook
        case .plain:
            if fileSize > maximumPlainTextBytes {
                return .failure("Diese Textdatei ist zu groß für die Vorschau.")
            }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                return .failure("Diese Datei kann nicht gelesen werden.")
            }
            guard let text = decode(data) else {
                return .failure("Der Text konnte nicht dekodiert werden.")
            }
            return .plain(text)

        default:
            if fileSize > maximumRichTextBytes {
                return .failure("Dieses Dokument ist zu groß für die Vorschau.")
            }
            let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [
                .documentType: format.documentType
            ]
            do {
                let attributed = try NSAttributedString(
                    url: url,
                    options: options,
                    documentAttributes: nil
                )
                return .rich(attributed)
            } catch {
                return .quickLook
            }
        }
    }

    static func decode(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        // Without a BOM, arbitrary legacy text can decode as meaningless
        // UTF-16. Only try it when alternating NULs indicate UTF-16 text.
        if data.prefix(256).contains(0), let text = String(data: data, encoding: .utf16) { return text }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        return nil
    }
}

// MARK: - Text-Viewer

@MainActor
final class DocumentViewerTextContentView: DocumentViewerBaseContentView {

    private let url: URL
    private let token = DocumentViewerLoadToken()
    private let scrollView = DocumentViewerZoomingScrollView()
    // This adapter measures with NSLayoutManager, so choose TextKit 1
    // explicitly instead of switching layout engines halfway through loading.
    private let textView = NSTextView(usingTextLayoutManager: false)
    private let scrollOverlay = DocumentViewerScrollEventOverlay()
    private var quickLookFallback: DocumentViewerQuickLookContentView?
    private var failureHint: DocumentViewerHintContentView?
    private var pendingViewport: DocumentViewerViewportState?
    private var hasLoaded = false
    private var needsTextMeasurement = true

    init(url: URL, format: DocumentViewerTextFormat) {
        self.url = url
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor

        configureScrollView()
        scrollView.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
        configureTextView()
        addSubview(scrollView)
        configureScrollOverlay()

        textView.string = "Wird geladen …"
        textView.textColor = .secondaryLabelColor

        DocumentViewerLoadPipeline.run(token: token, url: url, work: {
            DocumentViewerTextLoader.load(url: url, format: format)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .plain(let text):
                self.applyPlainText(text)
            case .rich(let attributed):
                self.applyAttributedText(attributed)
            case .failure(let message):
                self.showFailure(message)
            case .quickLook:
                self.installQuickLookFallback()
            }
        })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        scrollOverlay.frame = bounds
        // Die Textbreite muss der sichtbaren Breite folgen; die Höhe wächst
        // mit dem Inhalt (kein horizontales Scrollen).
        if bounds.width > 1,
           needsTextMeasurement || abs(textView.frame.width - scrollView.contentSize.width) > 0.5 {
            needsTextMeasurement = false
            resizeTextViewToFitContent()
        }
        quickLookFallback?.view.frame = bounds
        applyPendingViewport()
    }

    private func configureScrollOverlay() {
        scrollOverlay.onScroll = { [weak self] event in
            guard let self else { return }
            if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
                self.scrollView.scrollWheel(with: event)
            } else if event.scrollingDeltaY != 0 {
                self.scrollView.zoom(
                    by: pow(1.12, event.scrollingDeltaY),
                    at: self.scrollView.convert(event.locationInWindow, from: nil)
                )
            }
        }
        scrollOverlay.onMagnify = { [weak self] event in
            guard let self else { return }
            self.scrollView.zoom(
                by: 1 + event.magnification,
                at: self.scrollView.convert(event.locationInWindow, from: nil)
            )
        }
        addSubview(scrollOverlay)
    }

    var isReadOnlySelectableForTesting: Bool {
        textView.isSelectable && !textView.isEditable
    }

    private func configureScrollView() {
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = true
        scrollView.minimumZoom = 0.25
        scrollView.maximumZoom = 6
    }

    private func configureTextView() {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = .labelColor
        scrollView.documentView = textView
    }

    private func applyPlainText(_ text: String) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular),
            .foregroundColor: NSColor.labelColor
        ]
        textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        needsTextMeasurement = true
        resetScrollPosition()
    }

    private func applyAttributedText(_ attributed: NSAttributedString) {
        // Office/RTF documents commonly contain explicit black text and
        // coloured tables. A paper surface preserves their intended contrast
        // even when the surrounding application uses Dark Mode.
        scrollView.appearance = NSAppearance(named: .aqua)
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .white
        textView.drawsBackground = true
        textView.backgroundColor = .white
        textView.textColor = .black
        textView.textStorage?.setAttributedString(attributed)
        needsTextMeasurement = true
        resetScrollPosition()
    }

    /// NSTextView wächst vertikal mit seinem Inhalt. Die Breite bleibt an
    /// die sichtbare Breite gebunden, damit der Text umbricht statt
    /// horizontal zu scrollen.
    private func resizeTextViewToFitContent() {
        guard let container = textView.textContainer,
              let layoutManager = textView.layoutManager else { return }
        if bounds.width > 1 {
            textView.frame.size.width = max(1, scrollView.contentSize.width)
        }
        container.containerSize = NSSize(
            width: max(1, textView.frame.width - textView.textContainerInset.width * 2),
            height: CGFloat.greatestFiniteMagnitude
        )
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container)
        let minimumHeight = max(bounds.height, scrollView.contentSize.height)
        textView.frame.size.height = max(
            minimumHeight,
            used.height + textView.textContainerInset.height * 2
        )
    }

    private func resetScrollPosition() {
        scrollView.magnification = 1
        scrollView.contentView.scroll(to: .zero)
        hasLoaded = true
        needsLayout = true
    }

    override var viewportState: DocumentViewerViewportState? {
        pendingViewport ?? quickLookFallback?.viewportState ?? (hasLoaded ? scrollView.viewportState : nil)
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        if let quickLookFallback { quickLookFallback.restoreViewport(state); return }
        pendingViewport = state
        needsLayout = true
    }

    private func applyPendingViewport() {
        guard hasLoaded, bounds.width > 1, bounds.height > 1, let pendingViewport else { return }
        self.pendingViewport = nil
        scrollView.restoreViewport(pendingViewport)
    }

    private func showFailure(_ message: String) {
        scrollView.removeFromSuperview()
        scrollOverlay.removeFromSuperview()
        let hint = DocumentViewerHintContentView(title: message, detail: url.lastPathComponent)
        hint.frame = bounds
        hint.autoresizingMask = [.width, .height]
        addSubview(hint)
        failureHint = hint
    }

    private func installQuickLookFallback() {
        guard quickLookFallback == nil else { return }
        let fallback = DocumentViewerQuickLookContentView(url: url)
        fallback.view.frame = bounds
        fallback.view.autoresizingMask = [.width, .height]
        addSubview(fallback.view)
        scrollView.removeFromSuperview()
        scrollOverlay.removeFromSuperview()
        quickLookFallback = fallback
        fallback.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
        if let pendingViewport { fallback.restoreViewport(pendingViewport); self.pendingViewport = nil }
    }

    override func teardown() {
        token.cancel()
        failureHint?.removeFromSuperview()
        failureHint = nil
        quickLookFallback?.teardown()
        quickLookFallback?.view.removeFromSuperview()
        quickLookFallback = nil
        textView.textStorage?.setAttributedString(NSAttributedString(string: ""))
        scrollView.documentView = nil
        scrollView.removeFromSuperview()
    }
}

// MARK: - Tabellen (CSV/TSV)

nonisolated struct DocumentViewerTableData {
    var header: [String]
    var rows: [[String]]
    var truncated: Bool
}

nonisolated enum DocumentViewerTableLoadResult {
    case success(DocumentViewerTableData)
    case failure(String)
}

nonisolated enum DocumentViewerTableLoader {

    static let maximumBytes = 64 * 1024 * 1024
    static let maximumRows = 50_000
    static let maximumColumns = 256

    static func load(url: URL) -> DocumentViewerTableLoadResult {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize <= maximumBytes else {
            return .failure("Diese Tabelle ist zu groß für die Vorschau.")
        }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return .failure("Diese Tabelle kann nicht gelesen werden.")
        }
        guard let text = decode(data) else {
            return .failure("Der Tabelleninhalt konnte nicht dekodiert werden.")
        }

        let delimiter = DocumentViewerDelimitedTextParser.detectDelimiter(
            in: text,
            fileExtension: url.pathExtension
        )
        let parsed = DocumentViewerDelimitedTextParser.parse(
            text,
            delimiter: delimiter,
            maximumRows: maximumRows,
            maximumColumns: maximumColumns
        )
        guard !parsed.rows.isEmpty else {
            return .failure("Diese Tabelle enthält keine lesbaren Zeilen.")
        }

        let columnCount = min(
            maximumColumns,
            parsed.rows.map(\.count).max() ?? 0
        )
        let header = (0..<columnCount).map { index in
            index < parsed.rows[0].count ? parsed.rows[0][index] : "Spalte \(index + 1)"
        }
        let body = parsed.rows.dropFirst().map { row in
            (0..<columnCount).map { index in
                index < row.count ? row[index] : ""
            }
        }
        return .success(DocumentViewerTableData(
            header: header,
            rows: body,
            truncated: parsed.truncated
        ))
    }

    private static func decode(_ data: Data) -> String? {
        DocumentViewerTextLoader.decode(data)
    }
}

nonisolated enum DocumentViewerDelimitedTextParser {

    static func detectDelimiter(in text: String, fileExtension: String) -> Character {
        if fileExtension.lowercased() == "tsv" { return "\t" }
        let sample = text.prefix(4096)
        let candidates: [Character] = [",", ";", "\t"]
        var counts: [Character: Int] = [:]
        for character in sample {
            if candidates.contains(character) {
                counts[character, default: 0] += 1
            }
        }
        return counts.max { $0.value < $1.value }?.key ?? ","
    }

    /// Kleiner, aber korrekter Parser für Anführungszeichen und `""`.
    static func parse(
        _ text: String,
        delimiter: Character,
        maximumRows: Int,
        maximumColumns: Int
    ) -> (rows: [[String]], truncated: Bool) {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var truncated = false
        var index = text.startIndex

        func appendRow() {
            guard !(row.isEmpty && field.isEmpty) else { return }
            row.append(field)
            field = ""
            if row.count > maximumColumns {
                row = Array(row.prefix(maximumColumns))
                truncated = true
            }
            rows.append(row)
            row = []
        }

        while index < text.endIndex, rows.count < maximumRows {
            let character = text[index]
            if inQuotes {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else {
                switch character {
                case "\"":
                    inQuotes = true
                case delimiter:
                    row.append(field)
                    field = ""
                    if row.count > maximumColumns {
                        row = Array(row.prefix(maximumColumns))
                        truncated = true
                    }
                case "\n":
                    appendRow()
                case "\r":
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\n" {
                        index = next
                    }
                    appendRow()
                default:
                    field.append(character)
                }
            }
            if rows.count >= maximumRows {
                truncated = true
                break
            }
            index = text.index(after: index)
        }

        if rows.count < maximumRows, !(row.isEmpty && field.isEmpty) {
            appendRow()
        } else if rows.count >= maximumRows {
            truncated = true
        }
        return (rows, truncated)
    }
}

@MainActor
final class DocumentViewerTableContentView: DocumentViewerBaseContentView {

    private let url: URL
    private let token = DocumentViewerLoadToken()
    private let scrollView = DocumentViewerZoomingScrollView()
    private let tableView = NSTableView(frame: .zero)
    private let dataSource = DocumentViewerTableDataSource()
    private let scrollOverlay = DocumentViewerScrollEventOverlay()
    private var fallback: DocumentViewerHintContentView?
    private var pendingViewport: DocumentViewerViewportState?
    private var hasLoaded = false

    init(url: URL) {
        self.url = url
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        configureTableView()
        scrollView.onViewportChanged = { [weak self] in self?.onViewportChanged?() }
        addSubview(scrollView)
        configureScrollOverlay()
        showLoadingState()

        DocumentViewerLoadPipeline.run(token: token, url: url, work: {
            DocumentViewerTableLoader.load(url: url)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let data):
                self.apply(data)
            case .failure(let message):
                self.showFailure(message)
            }
        })
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) wurde nicht implementiert") }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        scrollOverlay.frame = bounds
        fallback?.frame = bounds
        applyPendingViewport()
    }

    private func configureScrollOverlay() {
        scrollOverlay.onScroll = { [weak self] event in
            guard let self else { return }
            if event.hasPreciseScrollingDeltas || !event.momentumPhase.isEmpty {
                self.scrollView.scrollWheel(with: event)
            } else if event.scrollingDeltaY != 0 {
                self.scrollView.zoom(
                    by: pow(1.12, event.scrollingDeltaY),
                    at: self.scrollView.convert(event.locationInWindow, from: nil)
                )
            }
        }
        scrollOverlay.onMagnify = { [weak self] event in
            guard let self else { return }
            self.scrollView.zoom(
                by: 1 + event.magnification,
                at: self.scrollView.convert(event.locationInWindow, from: nil)
            )
        }
        addSubview(scrollOverlay)
    }

    private func configureTableView() {
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.allowsMagnification = true
        scrollView.minimumZoom = 0.35
        scrollView.maximumZoom = 5

        tableView.usesAlternatingRowBackgroundColors = true
        tableView.gridStyleMask = [.solidHorizontalGridLineMask]
        tableView.rowHeight = 22
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.allowsMultipleSelection = true
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.headerView = NSTableHeaderView()
        tableView.dataSource = dataSource
        tableView.delegate = dataSource
        scrollView.documentView = tableView
    }

    private func showLoadingState() {
        let label = NSTextField(labelWithString: "Wird geladen …")
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        loadingLabel = label
    }

    private var loadingLabel: NSTextField?

    private func apply(_ data: DocumentViewerTableData) {
        loadingLabel?.removeFromSuperview()
        loadingLabel = nil

        for column in tableView.tableColumns {
            tableView.removeTableColumn(column)
        }
        for (index, title) in data.header.enumerated() {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("column-\(index)"))
            column.title = title
            column.width = 150
            column.minWidth = 70
            column.resizingMask = .userResizingMask
            tableView.addTableColumn(column)
        }

        dataSource.headerCount = data.header.count
        dataSource.rows = data.rows
        tableView.reloadData()
        hasLoaded = true
        needsLayout = true

        if data.truncated {
            let note = NSTextField(labelWithString: "Große Tabelle – es werden nur die ersten Zeilen angezeigt.")
            note.font = .systemFont(ofSize: 10)
            note.textColor = .secondaryLabelColor
            note.drawsBackground = true
            note.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92)
            note.translatesAutoresizingMaskIntoConstraints = false
            addSubview(note)
            NSLayoutConstraint.activate([
                note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                note.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
            ])
            truncationLabel = note
        }
    }

    private var truncationLabel: NSTextField?

    override var viewportState: DocumentViewerViewportState? {
        pendingViewport ?? (hasLoaded ? scrollView.viewportState : nil)
    }

    override func restoreViewport(_ state: DocumentViewerViewportState) {
        guard state.isValid else { return }
        pendingViewport = state
        needsLayout = true
    }

    private func applyPendingViewport() {
        guard hasLoaded, bounds.width > 1, bounds.height > 1, let pendingViewport else { return }
        self.pendingViewport = nil
        scrollView.layoutSubtreeIfNeeded()
        scrollView.restoreViewport(pendingViewport)
    }

    private func showFailure(_ message: String) {
        loadingLabel?.removeFromSuperview()
        loadingLabel = nil
        scrollView.isHidden = true
        scrollOverlay.isHidden = true
        let hint = DocumentViewerHintContentView(title: message, detail: url.lastPathComponent)
        hint.frame = bounds
        hint.autoresizingMask = [.width, .height]
        addSubview(hint)
        fallback = hint
    }

    override func teardown() {
        token.cancel()
        tableView.dataSource = nil
        tableView.delegate = nil
        dataSource.rows = []
        scrollView.documentView = nil
        scrollOverlay.removeFromSuperview()
        fallback?.removeFromSuperview()
        fallback = nil
        truncationLabel?.removeFromSuperview()
        truncationLabel = nil
        loadingLabel?.removeFromSuperview()
        loadingLabel = nil
    }
}

@MainActor
final class DocumentViewerTableDataSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {

    var rows: [[String]] = []
    var headerCount = 0

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count, let tableColumn,
              let columnIndex = tableView.tableColumns.firstIndex(of: tableColumn),
              columnIndex < rows[row].count else { return nil }

        let identifier = NSUserInterfaceItemIdentifier("DocumentViewerTableCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = identifier
            let field = NSTextField(labelWithString: "")
            field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            field.lineBreakMode = .byTruncatingTail
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(field)
            cell.textField = field
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
                field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
                field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        cell.textField?.stringValue = rows[row][columnIndex]
        return cell
    }
}
