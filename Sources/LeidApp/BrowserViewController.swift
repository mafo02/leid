import AppKit
import OSLog

@MainActor
final class BrowserViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
                                  NSControlTextEditingDelegate, NSTextFieldDelegate {
    private let logger = Logger(subsystem: "com.mafo02.leid", category: "Browser")
    private let applicationStart: ContinuousClock.Instant
    private let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    private var browserState: BrowserState
    private var history: NavigationHistory { browserState.history }
    private let sortPreferenceStore = SortPreferenceStore()
    private var sortState: BrowserSortState
    private var items: [FileItem] = []
    private var previewResourceURLs: [URL] = []
    private var selectedURLs: Set<URL> { browserState.selectedURLs }
    private var showsHiddenItems: Bool { browserState.showsHiddenItems }
    private var statusMessage: String?
    private var navigationTask: Task<Void, Never>?
    private var pathEditing = PathEditingState()
    private var isRestoringSelection = false
    private var imagePreviewController: ImagePreviewController?
    private var ownerWindowCloseObserver: NSObjectProtocol?
    private var hasReportedStartupReady = false

    private let backButton = NSButton(image: NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")!, target: nil, action: nil)
    private let forwardButton = NSButton(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")!, target: nil, action: nil)
    private let parentButton = NSButton(image: NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Parent Directory")!, target: nil, action: nil)
    private let refreshButton = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh")!, target: nil, action: nil)
    private let hiddenButton = NSButton(checkboxWithTitle: "Show Hidden", target: nil, action: nil)
    private let pathField = NSTextField(string: "")
    private let locationLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let emptyLabel = NSTextField(labelWithString: "This folder is empty")
    private let tableView = BrowserTableView()
    private var scrollView: NSScrollView!

    init(applicationStart: ContinuousClock.Instant = ContinuousClock.now) {
        self.applicationStart = applicationStart
        browserState = BrowserState(current: homeDirectory)
        let preference = sortPreferenceStore.load()
        sortState = BrowserSortState(column: preference.column, ascending: preference.ascending)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        configureControls()
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = tableView

        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        emptyLabel.isHidden = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        locationLabel.textColor = .secondaryLabelColor
        locationLabel.font = .systemFont(ofSize: 11)
        locationLabel.lineBreakMode = .byTruncatingMiddle
        locationLabel.translatesAutoresizingMaskIntoConstraints = false

        let toolbar = NSStackView(views: [backButton, forwardButton, parentButton, refreshButton, pathField, hiddenButton])
        toolbar.orientation = .horizontal
        toolbar.alignment = .centerY
        toolbar.distribution = .fill
        toolbar.spacing = 8
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        pathField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let footer = NSStackView(views: [spinner, statusLabel, NSView(), locationLabel])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 7
        footer.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(toolbar)
        root.addSubview(scrollView)
        root.addSubview(emptyLabel)
        root.addSubview(footer)
        NSLayoutConstraint.activate([
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            toolbar.heightAnchor.constraint(equalToConstant: 30),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            scrollView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            footer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            footer.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
        view = root
        updatePresentation()
        loadDirectory(homeDirectory, direction: .new, selectsFirstItem: true)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard ownerWindowCloseObserver == nil, let window = view.window else { return }
        ownerWindowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.imagePreviewController?.dismiss() }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        imagePreviewController?.dismiss()
        if let ownerWindowCloseObserver {
            NotificationCenter.default.removeObserver(ownerWindowCloseObserver)
            self.ownerWindowCloseObserver = nil
        }
    }

    private func configureControls() {
        for button in [backButton, forwardButton, parentButton, refreshButton] {
            button.bezelStyle = .toolbar
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        backButton.target = self
        backButton.action = #selector(goBack)
        backButton.toolTip = "Back"
        forwardButton.target = self
        forwardButton.action = #selector(goForward)
        forwardButton.toolTip = "Forward"
        parentButton.target = self
        parentButton.action = #selector(goToParent)
        parentButton.toolTip = "Parent Directory"
        refreshButton.target = self
        refreshButton.action = #selector(refresh)
        refreshButton.toolTip = "Refresh"
        hiddenButton.target = self
        hiddenButton.action = #selector(toggleHiddenItems)

        pathField.placeholderString = "Enter a path"
        pathField.focusRingType = .default
        pathField.delegate = self
        pathField.target = self
        pathField.action = #selector(submitPath)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowSizeStyle = .default
        tableView.doubleAction = #selector(openSelectedItem)
        tableView.target = self
        tableView.browserController = self

        let nameColumn = NSTableColumn(identifier: .name)
        nameColumn.title = "Name"
        nameColumn.width = 170
        nameColumn.minWidth = 120
        let sizeColumn = NSTableColumn(identifier: .size)
        sizeColumn.title = "Size"
        sizeColumn.width = 80
        sizeColumn.minWidth = 60
        let modifiedColumn = NSTableColumn(identifier: .modified)
        modifiedColumn.title = "Modified"
        modifiedColumn.width = 140
        modifiedColumn.minWidth = 110
        tableView.addTableColumn(nameColumn)
        tableView.addTableColumn(sizeColumn)
        tableView.addTableColumn(modifiedColumn)
        nameColumn.sortDescriptorPrototype = NSSortDescriptor(key: BrowserSortColumn.name.rawValue, ascending: true)
        sizeColumn.sortDescriptorPrototype = NSSortDescriptor(key: BrowserSortColumn.size.rawValue, ascending: true)
        modifiedColumn.sortDescriptorPrototype = NSSortDescriptor(key: BrowserSortColumn.modified.rawValue, ascending: true)
        tableView.sortDescriptors = [NSSortDescriptor(key: sortState.column.rawValue, ascending: sortState.ascending)]
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let descriptor = tableView.sortDescriptors.first else { return }
        let sortStart = ContinuousClock.now
        let oldPreference = sortState.preference
        sortState.update(columnKey: descriptor.key, ascending: descriptor.ascending)
        if oldPreference != sortState.preference { sortPreferenceStore.save(sortState.preference) }
        updateSortedItems()
        reloadAndRestoreSelection()
        logger.info("browser_sort_presented column=\(descriptor.key ?? "unknown", privacy: .public) ascending=\(descriptor.ascending) item_count=\(self.items.count) elapsed_ms=\(self.elapsedMilliseconds(since: sortStart), privacy: .public)")
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        guard let identifier = tableColumn?.identifier else { return nil }
        if identifier == .name {
            let cellID = NSUserInterfaceItemIdentifier("BrowserNameCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView) ?? makeNameCell(identifier: cellID)
            cell.textField?.stringValue = item.displayName
            cell.imageView?.image = NSWorkspace.shared.icon(forFile: item.url.path)
            cell.imageView?.image?.size = NSSize(width: 16, height: 16)
            return cell
        }
        let cellID = identifier == .size ? NSUserInterfaceItemIdentifier("BrowserSizeCell") : NSUserInterfaceItemIdentifier("BrowserModifiedCell")
        let cell: NSTableCellView
        if let existing = tableView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView {
            cell = existing
        } else {
            cell = NSTableCellView()
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingTail
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
                text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -5),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            cell.identifier = cellID
        }
        if identifier == .size {
            cell.textField?.stringValue = item.isBrowsableDirectory ? "—" : item.fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        } else {
            cell.textField?.stringValue = item.modificationDate.map(Self.dateFormatter.string(from:)) ?? "—"
        }
        return cell
    }

    private func makeNameCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyDown
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(icon)
        cell.addSubview(text)
        cell.imageView = icon
        cell.textField = text
        cell.identifier = identifier
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            text.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -5),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isRestoringSelection else { return }
        let urls = Set(tableView.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0].url : nil })
        browserState.updateSelection(urls)
        updateStatus()
    }

    @objc func openSelectedItem() {
        guard tableView.selectedRowIndexes.count == 1,
              let row = tableView.selectedRowIndexes.first,
              items.indices.contains(row) else { return }
        let item = items[row]
        if item.isBrowsableDirectory {
            navigate(to: item.url)
        } else if !NSWorkspace.shared.open(item.url) {
            statusMessage = "Could not open \(item.displayName)."
            updateStatus()
        }
    }

    @objc func goBack() {
        guard let destination = history.backDestination else { return }
        loadDirectory(destination, direction: .back, selectsFirstItem: true)
    }

    @objc func goForward() {
        guard let destination = history.forwardDestination else { return }
        loadDirectory(destination, direction: .forward, selectsFirstItem: true)
    }

    @objc func goToParent() {
        let parent = normalizedFileURL(history.current.deletingLastPathComponent())
        guard !sameFileLocation(parent, history.current) else { return }
        navigate(to: parent)
    }

    @objc func refresh() {
        loadDirectory(history.current, direction: nil, selectsFirstItem: false)
    }

    @objc func toggleHiddenItems() {
        let currentRequestVisibility = browserState.activeRequest?.showsHiddenItems ?? showsHiddenItems
        let requestedVisibility = !currentRequestVisibility
        hiddenButton.state = showsHiddenItems ? .on : .off
        loadDirectory(history.current, direction: nil, selectsFirstItem: false,
                      showsHiddenItems: requestedVisibility)
    }

    @objc func focusPathEntry() {
        pathField.stringValue = history.current.path
        view.window?.makeFirstResponder(pathField)
        pathField.selectText(nil)
    }

    @objc private func submitPath() {
        let submittedPath = pathEditing.submit(pathField.stringValue)
        guard !submittedPath.isEmpty else { cancelPathEntry(); return }
        let destination = BrowserPath.resolve(submittedPath, relativeTo: history.current, homeDirectory: homeDirectory)
        let isCurrentLocation = sameFileLocation(destination, history.current)
        loadDirectory(destination, direction: isCurrentLocation ? nil : .new,
                      selectsFirstItem: !isCurrentLocation)
    }

    private func cancelPathEntry() {
        pathField.stringValue = pathEditing.cancel(committedPath: history.current.path)
        view.window?.makeFirstResponder(tableView)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard (notification.object as? NSTextField) === pathField else { return }
        pathEditing.begin(with: pathField.stringValue)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === pathField else { return }
        pathEditing.updateDraft(pathField.stringValue)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard (notification.object as? NSTextField) === pathField else { return }
        pathEditing.endEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === pathField else { return false }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelPathEntry()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submitPath()
            return true
        }
        return false
    }

    private func navigate(to destination: URL) {
        guard !sameFileLocation(destination, history.current) else { return }
        loadDirectory(destination, direction: .new, selectsFirstItem: true)
    }

    private func loadDirectory(_ destination: URL, direction: NavigationHistory.Direction?, selectsFirstItem: Bool,
                               showsHiddenItems requestedVisibility: Bool? = nil) {
        navigationTask?.cancel()
        let requestStartedAt = ContinuousClock.now
        let request = browserState.beginRequest(to: destination, direction: direction,
                                                showsHiddenItems: requestedVisibility,
                                                selectsFirstItem: selectsFirstItem)
        let directory = request.directory
        statusMessage = "Loading…"
        updateStatus()
        spinner.startAnimation(nil)
        updateNavigationControls()

        navigationTask = Task { [weak self] in
            let enumeration = Task.detached(priority: .userInitiated) {
                Result { try DirectoryReader.read(directory, showHidden: request.showsHiddenItems) }
            }
            let result = await withTaskCancellationHandler {
                await enumeration.value
            } onCancel: {
                enumeration.cancel()
            }
            guard let self else { return }
            if case .success(let snapshot) = result {
                self.logger.info("directory_enumerated id=\(request.id.uuidString, privacy: .public) item_count=\(snapshot.items.count) elapsed_ms=\(self.elapsedMilliseconds(since: requestStartedAt), privacy: .public)")
            }
            switch result {
            case .success(let snapshot):
                let previousDirectory = self.history.current
                guard self.browserState.commit(snapshot, for: request.id) else { return }
                if !sameFileLocation(previousDirectory, self.history.current) {
                    self.imagePreviewController?.detachFromBrowser()
                }
                let sortStart = ContinuousClock.now
                self.updateSortedItems()
                self.logger.info("directory_sorted id=\(request.id.uuidString, privacy: .public) item_count=\(self.items.count) elapsed_ms=\(self.elapsedMilliseconds(since: sortStart), privacy: .public)")
                if request.selectsFirstItem,
                   let first = self.items.first?.url {
                    self.browserState.updateSelection([first])
                }
                self.spinner.stopAnimation(nil)
                self.reloadAndRestoreSelection()
                self.locationLabel.stringValue = self.history.current.path
                self.hiddenButton.state = self.showsHiddenItems ? .on : .off
                if let path = self.pathEditing.locationDidChange(to: self.history.current.path) {
                    self.pathField.stringValue = path
                }
                self.statusMessage = nil
                if request.selectsFirstItem && !self.pathEditing.isEditing { self.view.window?.makeFirstResponder(self.tableView) }
            case .failure(let error):
                guard self.browserState.fail(requestID: request.id) else { return }
                self.spinner.stopAnimation(nil)
                if error is CancellationError {
                    self.statusMessage = nil
                    self.updatePresentation()
                    return
                }
                self.hiddenButton.state = self.showsHiddenItems ? .on : .off
                self.statusMessage = "Could not read \(directory.path): \(error.localizedDescription)"
                if let path = self.pathEditing.locationDidChange(to: self.history.current.path) {
                    self.pathField.stringValue = path
                }
            }
            self.updatePresentation()
            if case .success = result {
                let operation = direction.map { _ in "navigation" } ?? "refresh"
                self.logger.info("directory_presented id=\(request.id.uuidString, privacy: .public) operation=\(operation, privacy: .public) item_count=\(self.items.count) elapsed_ms=\(self.elapsedMilliseconds(since: requestStartedAt), privacy: .public)")
                if !self.hasReportedStartupReady {
                    self.hasReportedStartupReady = true
                    self.logger.info("startup_to_directory_presented elapsed_ms=\(self.elapsedMilliseconds(since: self.applicationStart), privacy: .public) item_count=\(self.items.count)")
                }
            }
        }
    }

    private func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let components = duration.components
        return Int(components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    }

    private func reloadAndRestoreSelection() {
        let authoritativeSelection = selectedURLs
        let rows = IndexSet(items.indices.filter { selectedURLs.contains(items[$0].url) })
        isRestoringSelection = true
        tableView.reloadData()
        tableView.selectRowIndexes(rows, byExtendingSelection: false)
        isRestoringSelection = false
        browserState.updateSelection(authoritativeSelection)
    }

    private func updateSortedItems() {
        items = sortState.sorted(browserState.snapshot?.items ?? [])
        previewResourceURLs = PreviewResourcePolicy.eligibleItems(in: items).map(\.url)
    }

    func previewSelectedResource() {
        let urls = selectedURLs
        guard urls.count == 1, let url = urls.first,
              previewResourceURLs.contains(where: { sameFileLocation($0, url) }) else { return }
        if imagePreviewController == nil {
            imagePreviewController = ImagePreviewController(owner: self)
        }
        imagePreviewController?.present(url: url)
    }

    func adjacentPreviewResource(to url: URL, direction: PreviewImageNavigationDirection) -> URL? {
        PreviewResourcePolicy.adjacentResource(in: items, currentURL: url, direction: direction)
    }

    func previewDidNavigate(to url: URL) {
        guard let imagePreviewController, imagePreviewController.isAttachedToBrowser else { return }
        guard items.contains(where: { sameFileLocation($0.url, url) }) else { return }
        browserState.updateSelection([url])
        reloadAndRestoreSelection()
        if let row = items.firstIndex(where: { sameFileLocation($0.url, url) }) {
            tableView.scrollRowToVisible(row)
        }
        updateStatus()
    }

    func previewDidDismiss(_ controller: ImagePreviewController) {
        guard imagePreviewController === controller else { return }
        imagePreviewController = nil
        if let window = view.window, window.isVisible, NSApp.isActive {
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(tableView)
        }
    }

    private func updatePresentation() {
        updateNavigationControls()
        updateStatus()
        emptyLabel.isHidden = !items.isEmpty
    }

    private func updateNavigationControls() {
        backButton.isEnabled = history.backDestination != nil
        forwardButton.isEnabled = history.forwardDestination != nil
        parentButton.isEnabled = !sameFileLocation(history.current.deletingLastPathComponent(), history.current)
    }

    private func updateStatus() {
        if let statusMessage {
            statusLabel.stringValue = statusMessage
            return
        }
        let selectedCount = selectedURLs.count
        let itemCount = items.count
        let counts = "\(itemCount) item\(itemCount == 1 ? "" : "s")"
        statusLabel.stringValue = selectedCount == 0 ? counts : "\(counts) · \(selectedCount) selected"
        emptyLabel.isHidden = !items.isEmpty
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

private extension NSUserInterfaceItemIdentifier {
    static let name = NSUserInterfaceItemIdentifier("name")
    static let size = NSUserInterfaceItemIdentifier("size")
    static let modified = NSUserInterfaceItemIdentifier("modified")
}

@MainActor
final class BrowserTableView: NSTableView {
    weak var browserController: BrowserViewController?

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command)
        if event.keyCode == 49 && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            browserController?.performBrowserAction(.preview)
            return
        }
        if !command && (event.keyCode == 36 || event.keyCode == 76) {
            browserController?.performBrowserAction(.open)
            return
        }
        guard command else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 123: browserController?.performBrowserAction(.back)
        case 124: browserController?.performBrowserAction(.forward)
        case 125: browserController?.performBrowserAction(.open)
        case 126: browserController?.performBrowserAction(.parent)
        case 36, 76: browserController?.performBrowserAction(.open)
        default: super.keyDown(with: event)
        }
    }
}

private extension BrowserViewController {
    enum BrowserAction { case back, forward, parent, open, preview }
    func performBrowserAction(_ action: BrowserAction) {
        switch action {
        case .back: goBack()
        case .forward: goForward()
        case .parent: goToParent()
        case .open: openSelectedItem()
        case .preview: previewSelectedResource()
        }
    }
}
