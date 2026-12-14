import AppKit
import Foundation

/// 结果表里的勾选按钮：把回调绑在具体数据项上，避免行重排后状态错位。
private final class SelectButton: NSButton {
    var onToggle: ((Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setButtonType(.switch)
        controlSize = .small
        title = ""
        target = self
        action = #selector(toggled)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func toggled() { onToggle?(state == .on) }
}

@objc final class AppDelegate: NSObject, NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate {

    private var window: NSWindow!
    private var scopeField: NSTextField!
    private var statusField: NSTextField!
    private var summaryField: NSTextField!
    private var selectedField: NSTextField!
    private var typeTable: NSTableView!
    private var resultTable: NSTableView!
    private var splitView: NSSplitView!
    private var spinner: NSProgressIndicator!
    private var scanButton: NSButton!
    private var cleanButton: NSButton!
    private var diskAccessButton: NSButton!
    private var settingsPanel: NSPanel?
    private var settingsField: NSTextField?

    private var roots: [String] = [NSHomeDirectory()]
    private var allHits: [ScanHit] = []
    private var activeType: ProjectType = .all
    private var isScanning = false
    private let cancelFlag = CancelFlag()
    /// 结果表当前的排序方式，默认按占用降序。
    private var sortDescriptors: [NSSortDescriptor] = [NSSortDescriptor(key: "size", ascending: false)]

    private var visibleHits: [ScanHit] {
        let filtered = activeType == .all ? allHits : allHits.filter { $0.projectType == activeType }
        guard let key = sortDescriptors.first?.key,
              let ascending = sortDescriptors.first?.ascending else { return filtered }
        return filtered.sorted { lhs, rhs in
            let comparison: ComparisonResult
            switch key {
            case "type":    comparison = lhs.projectType.name.localizedCompare(rhs.projectType.name)
            case "project": comparison = lhs.projectPath.localizedCompare(rhs.projectPath)
            case "target":  comparison = lhs.targetPath.localizedCompare(rhs.targetPath)
            case "size":    comparison = lhs.allocatedBytes == rhs.allocatedBytes ? .orderedSame : (lhs.allocatedBytes < rhs.allocatedBytes ? .orderedAscending : .orderedDescending)
            case "count":   comparison = lhs.fileCount == rhs.fileCount ? .orderedSame : (lhs.fileCount < rhs.fileCount ? .orderedAscending : .orderedDescending)
            case "date":    comparison = (lhs.modified ?? .distantPast).compare(rhs.modified ?? .distantPast)
            default:        comparison = .orderedSame
            }
            // 主键相等时用路径兜底，保证排序稳定；否则按升序/降序返回结果
            if comparison == .orderedSame { return lhs.targetPath < rhs.targetPath }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }

    private var sidebarItems: [(type: ProjectType, count: Int)] {
        ProjectType.allCases.map { type in
            let count = type == .all ? allHits.count : allHits.filter { $0.projectType == type }.count
            return (type, count)
        }
    }

    // MARK: - 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 应用改名后 Bundle ID 变更：先从新域读取，读不到则迁移旧域里保存的默认目录。
        var saved = UserDefaults.standard.stringArray(forKey: "defaultScanRoots")
        if saved?.isEmpty != false,
           let legacy = UserDefaults(suiteName: "com.local.rustcachesweeper")?.stringArray(forKey: "defaultScanRoots"),
           !legacy.isEmpty {
            saved = legacy
            UserDefaults.standard.set(legacy, forKey: "defaultScanRoots")
        }
        if let saved, !saved.isEmpty {
            let valid = saved.filter { FileManager.default.fileExists(atPath: $0) }
            if !valid.isEmpty { roots = valid }
        }
        buildMenu()
        buildWindow()
        updateTotals()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 退出时保存分栏位置，避开启动布局阶段对保存值的覆盖。
    func applicationWillTerminate(_ notification: Notification) {
        saveSplitPosition()
    }

    private func saveSplitPosition() {
        guard let split = splitView, split.subviews.count >= 2 else { return }
        let position = split.subviews[0].frame.width
        UserDefaults.standard.set(Double(position), forKey: "splitPosition")
    }

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 Cache Sweeper", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu()
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Cache Sweeper"
        window.minSize = NSSize(width: 940, height: 560)
        // 系统自动保存/恢复窗口的大小与位置（含屏幕变化时回到可见位置）
        window.setFrameAutosaveName("CacheSweeperMainWindow")
        if !window.setFrameUsingName("CacheSweeperMainWindow") { window.center() }

        let content = window.contentView!
        content.addSubview(makeTopRow())
        content.addSubview(makeStatusRow())

        // 左侧：圆角类型面板
        let leftScroll = NSScrollView()
        leftScroll.translatesAutoresizingMaskIntoConstraints = false
        leftScroll.hasVerticalScroller = false
        leftScroll.hasHorizontalScroller = false
        leftScroll.borderType = .noBorder
        leftScroll.wantsLayer = true
        leftScroll.layer?.cornerRadius = 12
        leftScroll.layer?.masksToBounds = true
        leftScroll.drawsBackground = true
        leftScroll.backgroundColor = .controlBackgroundColor
        typeTable = NSTableView()
        typeTable.style = .sourceList
        typeTable.rowHeight = 36
        typeTable.headerView = nil
        typeTable.dataSource = self
        typeTable.delegate = self
        let typeColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("typeColumn"))
        typeColumn.width = 176
        typeTable.addTableColumn(typeColumn)
        leftScroll.documentView = typeTable

        // 右侧：汇总 + 结果表（无滚动条）
        let rightPane = NSView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false

        summaryField = makeLabel(font: .systemFont(ofSize: 14, weight: .semibold))
        summaryField.textColor = .labelColor
        rightPane.addSubview(summaryField)

        let resultScroll = NSScrollView()
        resultScroll.translatesAutoresizingMaskIntoConstraints = false
        resultScroll.hasVerticalScroller = false
        resultScroll.hasHorizontalScroller = false
        resultScroll.automaticallyAdjustsContentInsets = false
        resultScroll.contentInsets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        resultScroll.borderType = .noBorder
        resultScroll.wantsLayer = true
        resultScroll.layer?.cornerRadius = 12
        resultScroll.layer?.masksToBounds = true
        resultScroll.drawsBackground = true
        resultScroll.backgroundColor = .controlBackgroundColor

        resultTable = NSTableView()
        resultTable.style = .inset
        resultTable.rowHeight = 26
        resultTable.usesAlternatingRowBackgroundColors = true
        resultTable.dataSource = self
        resultTable.delegate = self
        resultTable.target = self
        resultTable.doubleAction = #selector(revealSelected)
        resultTable.addTableColumn(makeColumn("check", title: "", width: 42, rightAligned: false))
        resultTable.addTableColumn(makeColumn("type", title: "项目类型", width: 116))
        resultTable.addTableColumn(makeColumn("project", title: "项目", width: 260))
        resultTable.addTableColumn(makeColumn("target", title: "清理目录", width: 290))
        resultTable.addTableColumn(makeColumn("size", title: "占用", width: 96, rightAligned: true))
        resultTable.addTableColumn(makeColumn("count", title: "文件数", width: 76, rightAligned: true))
        resultTable.addTableColumn(makeColumn("date", title: "最后修改", width: 132))
        resultTable.sortDescriptors = sortDescriptors
        resultScroll.documentView = resultTable
        rightPane.addSubview(resultScroll)

        // 可拖动分栏
        splitView = NSSplitView()
        splitView.translatesAutoresizingMaskIntoConstraints = false
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.addSubview(leftScroll)
        splitView.addSubview(rightPane)
        content.addSubview(splitView)

        content.addSubview(makeBottomRow())

        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            topRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            topRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            statusRow.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 10),
            statusRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            statusRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            splitView.topAnchor.constraint(equalTo: statusRow.bottomAnchor, constant: 14),
            splitView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            splitView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            splitView.bottomAnchor.constraint(equalTo: bottomRow.topAnchor, constant: -12),

            summaryField.topAnchor.constraint(equalTo: rightPane.topAnchor),
            summaryField.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 4),
            summaryField.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -4),

            resultScroll.topAnchor.constraint(equalTo: summaryField.bottomAnchor, constant: 10),
            resultScroll.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor),
            resultScroll.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor),
            resultScroll.bottomAnchor.constraint(equalTo: rightPane.bottomAnchor),

            bottomRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            bottomRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            bottomRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])

        typeTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        window.makeKeyAndOrderFront(nil)
        // 分隔位置：恢复上次拖动结果（分栏完成布局后再设置才生效）
        let savedPosition = UserDefaults.standard.double(forKey: "splitPosition")
        let initialPosition = savedPosition > 0 ? CGFloat(savedPosition) : 190
        DispatchQueue.main.async { [weak self] in
            self?.splitView.setPosition(initialPosition, ofDividerAt: 0)
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat { 140 }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat,
                   ofSubviewAt dividerIndex: Int) -> CGFloat { splitView.bounds.width - 360 }

    private var topRow: NSStackView!
    private var statusRow: NSStackView!
    private var bottomRow: NSStackView!

    private func makeLabel(font: NSFont) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = font
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    private func makeColumn(_ identifier: String, title: String, width: CGFloat, rightAligned: Bool = false) -> NSTableColumn {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        column.minWidth = 60
        if identifier == "check" {
            let cell = NSButtonCell()
            cell.setButtonType(.switch)
            cell.title = ""
            cell.controlSize = .small
            column.dataCell = cell
            column.minWidth = 42
            column.maxWidth = 42
        } else if rightAligned {
            (column.dataCell as? NSTextFieldCell)?.alignment = .right
        }
        // 除勾选列外，所有列都支持点击表头排序
        if identifier != "check" {
            column.sortDescriptorPrototype = NSSortDescriptor(key: identifier, ascending: true)
        }
        return column
    }

    private func makeTopRow() -> NSStackView {
        let title = makeLabel(font: .systemFont(ofSize: 13, weight: .medium))
        title.stringValue = "扫描范围"
        title.setContentCompressionResistancePriority(.required, for: .horizontal)

        scopeField = makeLabel(font: .systemFont(ofSize: 12))
        scopeField.stringValue = roots.joined(separator: "   ·   ")
        scopeField.isSelectable = true
        scopeField.textColor = .secondaryLabelColor
        scopeField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let addButton = NSButton(title: "添加目录…", target: self, action: #selector(addRoot))
        let settingsButton = NSButton(title: "默认设置…", target: self, action: #selector(openSettings))
        scanButton = NSButton(title: "开始扫描", target: self, action: #selector(startScan))
        scanButton.keyEquivalent = "\r"
        [addButton, settingsButton, scanButton].forEach { $0.setContentCompressionResistancePriority(.required, for: .horizontal) }

        let row = NSStackView(views: [title, scopeField, addButton, settingsButton, scanButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.spacing = 8
        topRow = row
        return row
    }

    private func makeStatusRow() -> NSStackView {
        statusField = makeLabel(font: .systemFont(ofSize: 12))
        statusField.stringValue = "就绪 · 支持 Rust / Electron / Node.js / Python 等常见项目"
        statusField.textColor = .secondaryLabelColor
        statusField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        spinner.isHidden = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            spinner.widthAnchor.constraint(equalToConstant: 16),
            spinner.heightAnchor.constraint(equalToConstant: 16),
        ])

        diskAccessButton = NSButton(title: "磁盘授权…", target: self, action: #selector(openDiskAccessSettings))
        diskAccessButton.bezelStyle = .accessoryBar
        diskAccessButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = NSStackView(views: [statusField, spinner, diskAccessButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.spacing = 8
        statusRow = row
        return row
    }

    private func makeBottomRow() -> NSStackView {
        selectedField = makeLabel(font: .systemFont(ofSize: 13, weight: .medium))
        selectedField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let selectAll = NSButton(title: "全选", target: self, action: #selector(selectAll))
        let clear = NSButton(title: "取消全选", target: self, action: #selector(clearSelection))
        let hint = makeLabel(font: .systemFont(ofSize: 11))
        hint.stringValue = "双击行可在访达中查看"
        hint.textColor = .tertiaryLabelColor

        cleanButton = NSButton(title: "移到废纸篓…", target: self, action: #selector(cleanSelected))
        cleanButton.bezelStyle = .rounded
        cleanButton.keyEquivalent = "\u{08}"

        let row = NSStackView(views: [selectedField, hint, selectAll, clear, cleanButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.spacing = 8
        [selectAll, clear, cleanButton].forEach { $0.setContentCompressionResistancePriority(.required, for: .horizontal) }
        bottomRow = row
        return row
    }

    // MARK: - 表格数据

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === typeTable ? sidebarItems.count : visibleHits.count
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let column = column else { return nil }

        if tableView === typeTable {
            guard column.identifier.rawValue == "typeColumn", sidebarItems.indices.contains(row) else { return nil }
            let item = sidebarItems[row]
            let cell = NSTableCellView()

            let iconView = NSImageView(frame: NSRect(x: 8, y: 7, width: 20, height: 20))
            iconView.image = item.type.icon
            iconView.contentTintColor = item.type.tint
            cell.addSubview(iconView)

            let label = NSTextField(labelWithString: item.type.name)
            label.frame = NSRect(x: 34, y: 6, width: 94, height: 22)
            label.font = .systemFont(ofSize: 13, weight: item.type == activeType ? .medium : .regular)
            label.textColor = item.type == activeType ? .labelColor : .secondaryLabelColor
            cell.addSubview(label)

            let count = NSTextField(labelWithString: "\(item.count)")
            count.frame = NSRect(x: 130, y: 6, width: 36, height: 22)
            count.font = .systemFont(ofSize: 12)
            count.alignment = .right
            count.textColor = .tertiaryLabelColor
            cell.addSubview(count)

            return cell
        }

        // 结果表：必须提供 view，否则 numberOfRows 有值但整行渲染为空白。
        guard tableView === resultTable, visibleHits.indices.contains(row) else { return nil }
        let hit = visibleHits[row]
        let key = column.identifier

        if key.rawValue == "check" {
            let button = SelectButton()
            button.state = hit.isSelected ? .on : .off
            let targetPath = hit.targetPath
            button.onToggle = { [weak self] isOn in
                guard let self,
                      let index = self.allHits.firstIndex(where: { $0.targetPath == targetPath }) else { return }
                self.allHits[index].isSelected = isOn
                self.updateTotals()
            }
            return button
        }

        let cell = NSTableCellView()
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.lineBreakMode = .byTruncatingMiddle
        field.font = .systemFont(ofSize: 12)
        cell.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        cell.textField = field

        switch key.rawValue {
        case "type":
            field.attributedStringValue = attributedType(hit.projectType)
            field.toolTip = hit.projectType.name
        case "project":
            field.stringValue = hit.projectPath
            field.toolTip = hit.projectPath
        case "target":
            field.stringValue = hit.targetPath
            field.toolTip = hit.targetPath
        case "size":
            field.stringValue = humanReadableSize(hit.allocatedBytes)
            field.alignment = .right
        case "count":
            field.stringValue = "\(hit.fileCount)"
            field.alignment = .right
        case "date":
            field.stringValue = hit.modified.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "-"
        default:
            break
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let changed = notification.object as? NSTableView, changed === typeTable else { return }
        let row = typeTable.selectedRow
        guard sidebarItems.indices.contains(row) else { return }
        activeType = sidebarItems[row].type
        resultTable.reloadData()
        updateTotals()
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard tableView === resultTable else { return }
        sortDescriptors = tableView.sortDescriptors
        resultTable.reloadData()
    }

    private func attributedType(_ type: ProjectType) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let attachment = NSTextAttachment()
        attachment.image = type.icon
        attachment.bounds = NSRect(x: 0, y: -2, width: 14, height: 14)
        result.append(NSAttributedString(attachment: attachment))
        result.append(NSAttributedString(string: " " + type.name,
                                        attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        return result
    }

    @objc private func revealSelected() {
        let row = resultTable.clickedRow
        guard visibleHits.indices.contains(row) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: visibleHits[row].targetPath)])
    }

    // MARK: - 界面状态

    private func formatSize(_ bytes: Int64) -> String {
        humanReadableSize(bytes)
    }

    private func updateTotals() {
        let hits = visibleHits
        let totalBytes = hits.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        let scope = activeType == .all ? "全部类型" : activeType.name
        summaryField.stringValue = hits.isEmpty
            ? "\(scope) · 尚未发现可清理目录"
            : "\(scope) · \(hits.count) 个可清理目录 · 总占用 \(formatSize(totalBytes))"

        let selected = hits.filter { $0.isSelected }
        let bytes = selected.reduce(Int64(0)) { $0 + $1.allocatedBytes }
        selectedField.stringValue = "已选 \(selected.count) 项 · 预计释放 \(formatSize(bytes))"
        cleanButton.isEnabled = !selected.isEmpty && !isScanning
        resultTable.usesAlternatingRowBackgroundColors = !hits.isEmpty
    }

    // MARK: - 目录与权限设置

    @objc private func addRoot() {
        let panel = NSOpenPanel()
        panel.title = "选择要扫描的目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            let additions = panel.urls.map { $0.path }.filter { !self.roots.contains($0) }
            self.roots.append(contentsOf: additions)
            self.scopeField.stringValue = self.roots.joined(separator: "   ·   ")
            self.statusField.stringValue = "范围已更新，点击「开始扫描」生效"
        }
    }

    @objc private func openDiskAccessSettings() {
        let panes = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        ]
        for pane in panes {
            if let url = URL(string: pane), NSWorkspace.shared.open(url) { return }
        }
    }

    private func parseRoots(_ text: String) -> [String] {
        text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
    }

    @objc private func openSettings() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 200),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        panel.title = "扫描设置"
        settingsPanel = panel

        let label = NSTextField(labelWithString: "默认扫描目录（多个目录用英文逗号分隔）")
        label.frame = NSRect(x: 20, y: 154, width: 500, height: 20)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        panel.contentView?.addSubview(label)

        let field = NSTextField(string: roots.joined(separator: ", "))
        field.frame = NSRect(x: 20, y: 120, width: 500, height: 24)
        field.font = .systemFont(ofSize: 12)
        field.placeholderString = "例如：~/Documents/rust, /Volumes/SSD/projects"
        panel.contentView?.addSubview(field)
        settingsField = field

        let choose = NSButton(title: "选择目录…", target: self, action: #selector(chooseSettingDirectory))
        choose.frame = NSRect(x: 20, y: 76, width: 110, height: 26)
        panel.contentView?.addSubview(choose)

        let restore = NSButton(title: "恢复主目录", target: self, action: #selector(restoreHomeRoot))
        restore.frame = NSRect(x: 138, y: 76, width: 110, height: 26)
        panel.contentView?.addSubview(restore)

        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelSettings))
        cancel.frame = NSRect(x: 390, y: 24, width: 60, height: 28)
        panel.contentView?.addSubview(cancel)

        let save = NSButton(title: "保存", target: self, action: #selector(saveSettings))
        save.frame = NSRect(x: 460, y: 24, width: 60, height: 28)
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        panel.contentView?.addSubview(save)

        window.beginSheet(panel) { [weak self] _ in
            self?.settingsPanel = nil
            self?.settingsField = nil
        }
    }

    @objc private func chooseSettingDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择默认扫描目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        guard let sheet = settingsPanel else { return }
        panel.beginSheetModal(for: sheet) { [weak self] response in
            guard response == .OK, let self, let field = self.settingsField else { return }
            let additions = panel.urls.map { $0.path }
            let current = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            field.stringValue = current.isEmpty ? additions.joined(separator: ", ")
                                                : current + ", " + additions.joined(separator: ", ")
        }
    }

    @objc private func restoreHomeRoot() {
        settingsField?.stringValue = NSHomeDirectory()
    }

    @objc private func cancelSettings() {
        guard let panel = settingsPanel else { return }
        window.endSheet(panel)
    }

    @objc private func saveSettings() {
        guard let panel = settingsPanel, let field = settingsField else { return }
        let parsed = parseRoots(field.stringValue)
        guard !parsed.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "没有有效目录"
            alert.informativeText = "请输入至少一个存在的目录路径。"
            alert.beginSheetModal(for: panel, completionHandler: nil)
            return
        }
        roots = parsed
        UserDefaults.standard.set(roots, forKey: "defaultScanRoots")
        scopeField.stringValue = roots.joined(separator: "   ·   ")
        statusField.stringValue = "默认扫描目录已保存，下次启动仍会使用"
        window.endSheet(panel)
    }

    // MARK: - 扫描

    @objc private func startScan() {
        if isScanning {
            cancelFlag.cancel()
            scanButton.title = "正在取消…"
            return
        }

        isScanning = true
        cancelFlag.reset()
        CacheSweeperCore.permissionDenied.reset()
        scanButton.title = "取消扫描"
        statusField.stringValue = "正在浏览目录…"
        spinner.isHidden = false
        spinner.startAnimation(nil)
        updateTotals()
        let scanRoots = roots

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }

            let projects = CacheSweeperCore.discover(roots: scanRoots, cancel: self.cancelFlag) { count in
                DispatchQueue.main.async { [self] in
                    self.statusField.stringValue = "已浏览 \(count) 个目录，正在识别项目类型…"
                }
            }

            guard !self.cancelFlag.isCancelled else {
                DispatchQueue.main.async { self.finishScan(cancelled: true) }
                return
            }

            DispatchQueue.main.async {
                self.statusField.stringValue = "发现 \(projects.count) 个候选项目，正在统计磁盘占用…"
            }
            let results = CacheSweeperCore.buildHits(projects: projects, cancel: self.cancelFlag) { done in
                DispatchQueue.main.async { [self] in
                    guard !self.cancelFlag.isCancelled else { return }
                    self.statusField.stringValue = "正在统计磁盘占用 \(done) / \(projects.count)…"
                }
            }

            DispatchQueue.main.async {
                self.finishScan(cancelled: self.cancelFlag.isCancelled, newHits: results)
            }
        }
    }

    private func finishScan(cancelled: Bool, newHits: [ScanHit]? = nil) {
        isScanning = false
        scanButton.title = "开始扫描"
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        let denied = CacheSweeperCore.permissionDenied.current
        if !cancelled {
            allHits = newHits ?? []
            typeTable.reloadData()
            resultTable.reloadData()
        }
        if cancelled {
            statusField.stringValue = "扫描已取消，保留上次结果"
        } else {
            let base = allHits.isEmpty
                ? "扫描完成 · 未发现可清理目录"
                : "扫描完成 · 共 \(allHits.count) 个目录，按占用大小排序"
            statusField.stringValue = denied > 0
                ? base + " · 有 \(denied) 个目录无权限，点「磁盘授权…」一次解决"
                : base
        }
        updateTotals()
    }

    // MARK: - 清理（只移到废纸篓，不永久删除）

    @objc private func selectAll() {
        for index in visibleHits.indices {
            let target = visibleHits[index].targetPath
            if let i = allHits.firstIndex(where: { $0.targetPath == target }) { allHits[i].isSelected = true }
        }
        resultTable.reloadData()
        updateTotals()
    }

    @objc private func clearSelection() {
        for index in visibleHits.indices {
            let target = visibleHits[index].targetPath
            if let i = allHits.firstIndex(where: { $0.targetPath == target }) { allHits[i].isSelected = false }
        }
        resultTable.reloadData()
        updateTotals()
    }

    @objc private func cleanSelected() {
        let chosen = visibleHits.filter { $0.isSelected }
        guard !chosen.isEmpty else { return }
        let paths = chosen.map { $0.targetPath }
        let bytes = chosen.reduce(Int64(0)) { $0 + $1.allocatedBytes }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确认移到废纸篓"
        alert.informativeText = "共 \(paths.count) 项，预计释放 \(formatSize(bytes))。\n下面是将被处理的完整路径，请核对。移入废纸篓后仍可恢复。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "移到废纸篓")

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 180))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 640, height: 180))
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.string = paths.joined(separator: "\n")
        scroll.documentView = textView
        alert.accessoryView = scroll
        alert.layout()

        guard alert.runModal() == .alertSecondButtonReturn else { return }
        performTrash(paths)
    }

    private func trashViaFileManager(_ path: String) -> Bool {
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            return true
        } catch {
            return false
        }
    }

    private func performTrash(_ paths: [String]) {
        var moved = 0
        var failed: [String] = []
        for path in paths {
            if trashViaFileManager(path) { moved += 1 } else { failed.append(path) }
        }

        let result = NSAlert()
        result.alertStyle = moved == paths.count ? .informational : .warning
        result.messageText = "清理完成"
        result.informativeText = "已移到废纸篓 \(moved) / \(paths.count) 项。" +
            (failed.isEmpty ? "" : "\n失败 \(failed.count) 项：\n" + failed.joined(separator: "\n"))
        result.runModal()
        startScan()
    }
}
