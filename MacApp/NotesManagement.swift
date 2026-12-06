import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct ManagementDrag: Codable, Transferable {
    let ids: Set<String>
    static let type = UTType(exportedAs: "com.flomo-note-import.management-selection")
    static let pasteboardType = NSPasteboard.PasteboardType(type.identifier)

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type)
    }
}

struct NotesManagementView: View {
    var onHome: () -> Void
    @State private var snapshot = NotesLibrarySnapshot()
    @State private var library = NotesLibrary()
    @State private var busy = true
    @State private var loaded = false
    @State private var needsRefresh = false
    @State private var failed = false
    @State private var folder = NotesLibrarySnapshot.root
    @State private var expanded: Set<String> = []
    @State private var selected: Set<String> = []
    @State private var confirmingMove = false
    @State private var destination = ""
    @State private var status = ""
    @State private var undoHistory: [[NotesLibraryMove]] = []
    @State private var redoHistory: [[NotesLibraryMove]] = []
    @State private var dropTarget: String?

    private var rows: [ManagementItem] { snapshot.children(of: folder) }
    private var visibleTree: [ManagementItem] { snapshot.contents(of: folder) }
    private var chosen: [ManagementItem] { topLevelSelection(selected) }
    private var folders: [ManagementItem] { chosen.filter { $0.kind == .folder } }
    private var path: [ManagementItem] { snapshot.path(to: folder) }
    private var possibleDestinations: [ManagementItem] { destinations(for: selected) }

    private func topLevelSelection(_ ids: Set<String>) -> [ManagementItem] {
        visibleTree.filter { item in
            ids.contains(item.id) && !snapshot.path(to: item.parent).contains { ids.contains($0.id) }
        }
    }

    private func destinations(for ids: Set<String>) -> [ManagementItem] {
        let items = topLevelSelection(ids)
        guard !items.isEmpty else { return [] }
        return snapshot.contents(of: NotesLibrarySnapshot.root).filter { target in
            items.contains { $0.parent != target.id } && items.allSatisfy { snapshot.canMove($0, into: target) }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 225)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                header
                if busy && !loaded {
                    ProgressView("正在读取备忘录…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !loaded {
                    ContentUnavailableView("无法读取备忘录", systemImage: "exclamationmark.circle")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if rows.isEmpty {
                    ContentUnavailableView(folder == NotesLibrarySnapshot.root ? "没有可用的备忘录账户" : "此文件夹为空",
                                           systemImage: "folder")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    table
                }
                footer
            }
        }
        .task { await reload() }
        .sheet(isPresented: $confirmingMove) { moveSheet }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: onHome) {
                Label("返回首页", systemImage: "chevron.left")
            }
            .buttonStyle(.plain).foregroundStyle(Ink.green)
            .disabled(busy && loaded)
            .padding(.horizontal, 19).padding(.top, 24)
            Divider().padding(.horizontal, 16)
            ScrollView {
                VStack(spacing: 3) {
                    folderTree(NotesLibrarySnapshot.rootFolder, depth: 0)
                }
                .padding(.horizontal, 12)
            }
        }
        .background(Ink.sidebar)
    }

    private func folderTree(_ item: ManagementItem, depth: Int) -> some View {
        let children = snapshot.children(of: item.id).filter(\.isContainer)
        return AnyView(VStack(spacing: 3) {
            HStack(spacing: 3) {
                if children.isEmpty {
                    Color.clear.frame(width: 15, height: 1)
                } else {
                    Button {
                        if !expanded.insert(item.id).inserted { expanded.remove(item.id) }
                    } label: {
                        Image(systemName: expanded.contains(item.id) ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.semibold)).frame(width: 15, height: 26)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded.contains(item.id) ? "折叠 \(item.name)" : "展开 \(item.name)")
                }
                sidebarLink(item.name, icon: item.id == NotesLibrarySnapshot.root ? "tray" : "folder", id: item.id)
            }
            .padding(.leading, CGFloat(depth) * 12)
            if expanded.contains(item.id) {
                ForEach(children) { folderTree($0, depth: depth + 1) }
            }
        })
    }

    private func sidebarLink(_ title: String, icon: String, id: String) -> some View {
        dropDestination(id) {
            Button { browse(id) } label: {
                Label(title, systemImage: icon)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(folder == id ? Ink.green.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(folder == id ? .isSelected : [])
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("管理备忘录").font(.system(size: 26, weight: .semibold, design: .serif))
                Spacer()
                if busy && loaded { ProgressView().controlSize(.small) }
                Button {
                    Task { await reload() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(busy)
            }
            HStack(spacing: 7) {
                breadcrumb("备忘录", id: NotesLibrarySnapshot.root)
                ForEach(path) { item in
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    breadcrumb(item.name, id: item.id)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 22)
    }

    private func breadcrumb(_ name: String, id: String) -> some View {
        Button(name) { browse(id) }
            .buttonStyle(.plain).font(.callout.weight(id == folder ? .semibold : .regular))
            .foregroundStyle(id == folder ? Color.primary : Ink.green)
            .lineLimit(1)
    }

    private var table: some View {
        NotesOutline(snapshot: snapshot, folder: folder, selection: $selected, open: { id in
                         guard let item = snapshot.items[id] else { return }
                         if item.isContainer { browse(id) } else { show(item) }
                     },
                     requestDrop: { ids, target in
                         guard canDrop(ids, on: target) else { return false }
                         prepareMove(ids, destination: target)
                         return true
                     },
                     canDrop: canDrop, menu: contextMenu)
    }

    private func canDrop(_ ids: Set<String>, on target: String) -> Bool {
        !busy && !needsRefresh && !ids.isEmpty && ids.isSubset(of: Set(visibleTree.map(\.id))) &&
            destinations(for: ids).contains { $0.id == target }
    }

    private func contextMenu(for ids: Set<String>) -> NSMenu? {
        guard !busy, !ids.isEmpty else { return nil }
        let menu = NSMenu()
        if ids.count == 1, let id = ids.first, let item = snapshot.items[id] {
            if item.isContainer { menu.addItem(NotesOutline.menuItem("打开") { browse(id) }) }
            menu.addItem(NotesOutline.menuItem("在备忘录中显示") { show(item) })
        }
        if !needsRefresh && !destinations(for: ids).isEmpty {
            menu.addItem(NotesOutline.menuItem("移动…") { prepareMove(ids) })
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func show(_ item: ManagementItem) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await library.show(item)
            } catch {
                status = error.localizedDescription
                failed = true
            }
        }
    }

    @ViewBuilder private func dropDestination<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        if snapshot.items[id]?.kind != .folder {
            content()
        } else {
            content()
                .background(dropTarget == id ? Ink.green.opacity(0.18) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .dropDestination(for: ManagementDrag.self) { payload, _ in
                    let ids = Set(payload.flatMap(\.ids))
                    guard canDrop(ids, on: id) else { return false }
                    prepareMove(ids, destination: id)
                    return true
                } isTargeted: { active in
                    if active { dropTarget = id }
                    else if dropTarget == id { dropTarget = nil }
                }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !status.isEmpty {
                Label(status, systemImage: failed ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(failed ? Color.secondary : Ink.green)
                    .font(.callout)
            }
            HStack {
                Text(selected.isEmpty ? "\(rows.count) 项" : "已选 \(selected.count) 项")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Button { undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                        .disabled(busy || needsRefresh || undoHistory.isEmpty)
                    Button { redo() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                        .disabled(busy || needsRefresh || redoHistory.isEmpty)
                }
                .labelStyle(.titleAndIcon)
                .fixedSize()
                Button("移动…") { prepareMove(selected) }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || needsRefresh || possibleDestinations.isEmpty)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background(Ink.card)
        .overlay(alignment: .top) { Divider() }
    }

    private var moveSheet: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("移到文件夹").font(.title2.weight(.semibold))
            let count = chosen.filter { $0.parent != destination }.count
            Text("移动 \(count) 项。文件夹中的笔记和子文件夹会一起移动。")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(chosen.filter { $0.parent != destination }) { item in
                        Label(item.name, systemImage: item.isContainer ? "folder" : "doc.text")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(110, CGFloat(count) * 24))
            Picker("目标文件夹", selection: $destination) {
                ForEach(possibleDestinations) { item in
                    Text(snapshot.path(to: item.id).map(\.name).joined(separator: " / ")).tag(item.id)
                }
            }
            HStack {
                Spacer()
                Button("取消") { confirmingMove = false }.keyboardShortcut(.cancelAction)
                Button("移动") { applyMove() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 470)
    }

    private func browse(_ id: String) {
        expanded.insert(NotesLibrarySnapshot.root)
        expanded.formUnion(snapshot.path(to: id).map(\.id))
        guard id != folder else { return }
        folder = id
        selected = []
    }

    private func prepareMove(_ ids: Set<String>, destination preferred: String? = nil) {
        guard !busy, !needsRefresh, let first = destinations(for: ids).first else { return }
        selected = ids
        destination = preferred ?? first.id
        confirmingMove = true
    }

    private func applyMove() {
        guard possibleDestinations.contains(where: { $0.id == destination }) else { return }
        let changes = chosen.filter { $0.parent != destination }.map { item in
            NotesLibraryMove(item: item.id, kind: item.kind, account: item.account,
                             source: item.parent, destination: destination)
        }
        confirmingMove = false
        perform(changes, mode: .move)
    }

    private enum MoveMode: String {
        case move = "移动", undo = "撤销", redo = "重做"
    }

    private func undo() {
        guard !busy, !needsRefresh, let last = undoHistory.last else { return }
        perform(last.reversed().map(\.reversed), mode: .undo)
    }

    private func redo() {
        guard !busy, !needsRefresh, let last = redoHistory.last else { return }
        perform(last, mode: .redo)
    }

    private func perform(_ changes: [NotesLibraryMove], mode: MoveMode) {
        guard !busy, !needsRefresh, !changes.isEmpty else { return }
        busy = true
        selected = []
        status = ""
        Task {
            defer { busy = false }
            var completed: [NotesLibraryMove] = []
            var errors: [String] = []
            for change in changes {
                do {
                    try await library.move(change)
                    completed.append(change)
                } catch {
                    errors.append(error.localizedDescription)
                }
            }
            do {
                update(try await library.load())
            } catch {
                needsRefresh = true
                errors.append(error.localizedDescription)
            }
            let completedIDs = Set(completed.map(\.item))
            switch mode {
            case .move:
                if !completed.isEmpty {
                    undoHistory.append(completed)
                    redoHistory = []
                }
            case .undo:
                let remaining = undoHistory.removeLast().filter { !completedIDs.contains($0.item) }
                if !remaining.isEmpty { undoHistory.append(remaining) }
                if !completed.isEmpty { redoHistory.append(completed.reversed().map(\.reversed)) }
            case .redo:
                let remaining = redoHistory.removeLast().filter { !completedIDs.contains($0.item) }
                if !remaining.isEmpty { redoHistory.append(remaining) }
                if !completed.isEmpty { undoHistory.append(completed) }
            }
            failed = !errors.isEmpty
            let result = "已\(mode.rawValue) \(completed.count) / \(changes.count) 项。"
            status = errors.first.map { result + $0 } ?? result
        }
    }

    private func reload() async {
        busy = true
        defer { busy = false }
        do {
            update(try await library.load())
            status = ""
            failed = false
        } catch {
            needsRefresh = true
            status = error.localizedDescription
            failed = true
        }
    }

    private func update(_ value: NotesLibrarySnapshot) {
        snapshot = value
        loaded = true
        needsRefresh = false
        if folder != NotesLibrarySnapshot.root && snapshot.items[folder] == nil { browse(NotesLibrarySnapshot.root) }
        selected.formIntersection(visibleTree.map(\.id))
    }
}

private struct NotesOutline: NSViewRepresentable {
    let snapshot: NotesLibrarySnapshot
    let folder: String
    @Binding var selection: Set<String>
    let open: (String) -> Void
    let requestDrop: (Set<String>, String) -> Bool
    let canDrop: (Set<String>, String) -> Bool
    let menu: (Set<String>) -> NSMenu?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let outline = OutlineView()
        outline.style = .fullWidth
        outline.rowHeight = 27
        outline.indentationPerLevel = 17
        outline.allowsMultipleSelection = true
        outline.allowsColumnReordering = false
        outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.headerView = NSTableHeaderView()
        for (id, title, width) in [("name", "名称", 360.0), ("kind", "类别", 90.0), ("count", "内容", 106.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = id == "name" ? 150 : 70
            outline.addTableColumn(column)
            if id == "name" { outline.outlineTableColumn = column }
        }

        let coordinator = context.coordinator
        outline.dataSource = coordinator
        outline.delegate = coordinator
        outline.target = coordinator
        outline.action = #selector(Coordinator.expandClicked(_:))
        outline.doubleAction = #selector(Coordinator.openClicked(_:))
        outline.registerForDraggedTypes([ManagementDrag.pasteboardType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        outline.makeMenu = { [weak coordinator, weak outline] row in
            guard let coordinator, let outline else { return nil }
            return coordinator.menu(in: outline, at: row)
        }
        outline.openSelection = { [weak coordinator, weak outline] in
            guard let coordinator, let outline, outline.numberOfSelectedRows == 1 else { return false }
            return coordinator.openItem(in: outline, at: outline.selectedRow)
        }

        let scroll = NSScrollView()
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = outline
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let outline = scroll.documentView as? OutlineView else { return }
        context.coordinator.update(self, in: outline)
    }

    static func menuItem(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        ActionItem(title, action: action)
    }

    private final class ActionItem: NSMenuItem {
        private let handler: () -> Void

        init(_ title: String, action: @escaping () -> Void) {
            handler = action
            super.init(title: title, action: #selector(invoke), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) {
            handler = {}
            super.init(coder: coder)
        }

        @objc private func invoke() { handler() }
    }

    private final class OutlineView: NSOutlineView {
        var makeMenu: ((Int) -> NSMenu?)?
        var openSelection: (() -> Bool)?

        override func menu(for event: NSEvent) -> NSMenu? {
            makeMenu?(row(at: convert(event.locationInWindow, from: nil)))
        }

        override func keyDown(with event: NSEvent) {
            switch event.charactersIgnoringModifiers {
            case "\r", "\u{3}":
                if openSelection?() == true { return }
            default:
                break
            }
            super.keyDown(with: event)
        }
    }

    private final class CenteredCell: NSTableCellView {
        init(title: String, symbol: String? = nil) {
            super.init(frame: .zero)
            let label = NSTextField(labelWithString: title)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            textField = label
            NSLayoutConstraint.activate([
                label.centerYAnchor.constraint(equalTo: centerYAnchor),
                label.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])

            if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
                let icon = NSImageView(image: image)
                icon.translatesAutoresizingMaskIntoConstraints = false
                addSubview(icon)
                imageView = icon
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo: leadingAnchor),
                    icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant: 16),
                    label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7)
                ])
            } else {
                label.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            }
        }

        required init?(coder: NSCoder) { nil }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        fileprivate var configuration: NotesOutline?
        private var keys: [String: NSString] = [:]
        private var items: [String: ManagementItem] = [:]
        private var children: [String: [ManagementItem]] = [:]
        private var updating = false

        fileprivate func update(_ configuration: NotesOutline, in outline: NSOutlineView) {
            let previous = self.configuration
            self.configuration = configuration
            updating = true
            defer { updating = false }

            if previous?.snapshot != configuration.snapshot || previous?.folder != configuration.folder {
                let navigated = previous?.folder != configuration.folder
                let expanded = navigated ? [] : Set(keys.compactMap { outline.isItemExpanded($0.value) ? $0.key : nil })
                let tree = configuration.snapshot.contents(of: configuration.folder)
                keys = tree.reduce(into: [:]) { result, item in
                    result[item.id] = keys[item.id] ?? (item.id as NSString)
                }
                items = Dictionary(uniqueKeysWithValues: tree.map { ($0.id, $0) })
                children = Dictionary(grouping: tree, by: \.parent)
                outline.reloadData()
                for item in tree where expanded.contains(item.id) {
                    if let key = keys[item.id] { outline.expandItem(key) }
                }
                if navigated && outline.numberOfRows > 0 { outline.scrollRowToVisible(0) }
            }

            let rows = IndexSet(configuration.selection.compactMap { id in
                guard let key = keys[id] else { return nil }
                let row = outline.row(forItem: key)
                return row >= 0 ? row : nil
            })
            if rows != outline.selectedRowIndexes { outline.selectRowIndexes(rows, byExtendingSelection: false) }
        }

        private func children(of item: Any?) -> [ManagementItem] {
            let id = (item as? String) ?? configuration?.folder ?? ""
            return children[id] ?? []
        }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            children(of: item).count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            let child = children(of: item)[index]
            return keys[child.id] ?? (child.id as NSString)
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            !children(of: item).isEmpty
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let id = item as? String, let item = items[id] else { return nil }
            switch tableColumn?.identifier.rawValue {
            case "name":
                return CenteredCell(title: item.name, symbol: item.isContainer ? "folder" : "doc.text")
            case "kind":
                switch item.kind {
                case .account: return CenteredCell(title: "账户")
                case .folder: return CenteredCell(title: "文件夹")
                case .note: return CenteredCell(title: "笔记")
                }
            case "count":
                guard item.isContainer else { return nil }
                let count = configuration?.snapshot.contents(of: id).filter { $0.kind == .note }.count ?? 0
                return CenteredCell(title: "\(count) 条笔记")
            default:
                return nil
            }
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let outline = notification.object as? NSOutlineView else { return }
            configuration?.selection = selection(in: outline)
        }

        private func selection(in outline: NSOutlineView) -> Set<String> {
            Set(outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? String })
        }

        @objc func expandClicked(_ outline: NSOutlineView) {
            let modifiers = outline.window?.currentEvent?.modifierFlags ?? []
            guard modifiers.intersection([.command, .shift]).isEmpty, outline.clickedRow >= 0,
                  let item = outline.item(atRow: outline.clickedRow), outline.isExpandable(item),
                  !outline.isItemExpanded(item) else { return }
            outline.expandItem(item)
        }

        @objc func openClicked(_ outline: NSOutlineView) {
            _ = openItem(in: outline, at: outline.clickedRow)
        }

        fileprivate func openItem(in outline: NSOutlineView, at row: Int) -> Bool {
            guard row >= 0, let id = outline.item(atRow: row) as? String, let configuration else { return false }
            configuration.open(id)
            return true
        }

        fileprivate func menu(in outline: NSOutlineView, at row: Int) -> NSMenu? {
            guard row >= 0, let id = outline.item(atRow: row) as? String else { return nil }
            let selected = selection(in: outline)
            return configuration?.menu(selected.contains(id) ? selected : [id])
        }

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            guard let id = item as? String, items[id]?.kind != .account,
                  let data = try? JSONEncoder().encode(ManagementDrag(ids: [id])) else { return nil }
            let entry = NSPasteboardItem()
            entry.setData(data, forType: ManagementDrag.pasteboardType)
            return entry
        }

        func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                         proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
            guard let configuration, let id = dropFolder(item) ?? (item == nil ? configuration.folder : nil),
                  configuration.canDrop(draggedIDs(info), id) else { return [] }
            outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .move
        }

        func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                         item: Any?, childIndex index: Int) -> Bool {
            guard let configuration, let id = dropFolder(item) ?? (item == nil ? configuration.folder : nil) else { return false }
            return configuration.requestDrop(draggedIDs(info), id)
        }

        private func dropFolder(_ item: Any?) -> String? {
            guard let id = item as? String, items[id]?.kind == .folder else { return nil }
            return id
        }

        private func draggedIDs(_ info: NSDraggingInfo) -> Set<String> {
            let payloads = (info.draggingPasteboard.pasteboardItems ?? []).compactMap { item in
                item.data(forType: ManagementDrag.pasteboardType).flatMap {
                    try? JSONDecoder().decode(ManagementDrag.self, from: $0)
                }
            }
            return Set(payloads.flatMap(\.ids))
        }
    }
}
