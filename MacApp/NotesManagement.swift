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

private struct ManagementItem: Identifiable, Equatable {
    enum Kind { case folder, note }
    var id: String
    var parent: String
    var name: String
    var kind: Kind
}

private struct ManagementDemo: Equatable {
    static let root = "root"
    static let trash = "trash"
    static let rootFolder = ManagementItem(id: root, parent: "", name: "备忘录", kind: .folder)

    var items = [
        ManagementItem(id: "import", parent: root, name: "Flomo 导出", kind: .folder),
        ManagementItem(id: "projects", parent: root, name: "项目资料", kind: .folder),
        ManagementItem(id: "empty", parent: root, name: "旧资料", kind: .folder),
        ManagementItem(id: "work", parent: "import", name: "工作", kind: .folder),
        ManagementItem(id: "personal", parent: "import", name: "生活", kind: .folder),
        ManagementItem(id: "interview", parent: "work", name: "面试", kind: .folder),
        ManagementItem(id: "meeting", parent: "work", name: "下周会议准备", kind: .note),
        ManagementItem(id: "ideas", parent: "work", name: "项目想法", kind: .note),
        ManagementItem(id: "questions", parent: "interview", name: "面试准备清单", kind: .note),
        ManagementItem(id: "hiking", parent: "personal", name: "周末徒步清单", kind: .note),
        ManagementItem(id: "reading", parent: "personal", name: "本月阅读计划", kind: .note)
    ]

    func children(of folder: String) -> [ManagementItem] {
        items.filter { $0.parent == folder }.sorted {
            if $0.kind != $1.kind { return $0.kind == .folder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func contents(of folder: String) -> [ManagementItem] {
        children(of: folder).flatMap { item in
            item.kind == .folder ? [item] + contents(of: item.id) : [item]
        }
    }

    func path(to folder: String) -> [ManagementItem] {
        guard let item = items.first(where: { $0.id == folder }) else { return [] }
        return path(to: item.parent) + [item]
    }
}

private enum ManagementOperation: String, Identifiable {
    case move = "移到文件夹"
    case consolidate = "移走笔记并删除文件夹"
    case emptyFolders = "删除空文件夹"
    case trashNotes = "移到最近删除"
    static let deletions: [Self] = [.emptyFolders, .consolidate, .trashNotes]
    var id: Self { self }
    var needsDestination: Bool { self == .move || self == .consolidate }
    var destructive: Bool { self != .move }
}

struct NotesManagementView: View {
    var onHome: () -> Void
    @State private var demo = ManagementDemo()
    @State private var folder = ManagementDemo.root
    @State private var expanded: Set<String> = []
    @State private var selected: Set<String> = []
    @State private var operation: ManagementOperation?
    @State private var destination = ""
    @State private var status = ""
    @State private var undoHistory: [ManagementDemo] = []
    @State private var redoHistory: [ManagementDemo] = []
    @State private var dropTarget: String?

    private var rows: [ManagementItem] { demo.children(of: folder) }
    private var visibleTree: [ManagementItem] { demo.contents(of: folder) }
    private var chosen: [ManagementItem] { topLevelSelection(selected) }
    private var folders: [ManagementItem] { chosen.filter { $0.kind == .folder } }
    private var subtree: [ManagementItem] { folders.flatMap { demo.contents(of: $0.id) } }
    private var path: [ManagementItem] { demo.path(to: folder) }
    private var possibleDestinations: [ManagementItem] {
        destinations(for: selected, action: operation ?? .move)
    }

    private func topLevelSelection(_ ids: Set<String>) -> [ManagementItem] {
        visibleTree.filter { item in
            ids.contains(item.id) && !demo.path(to: item.parent).contains { ids.contains($0.id) }
        }
    }

    private func destinations(for ids: Set<String>, action: ManagementOperation = .move) -> [ManagementItem] {
        let items = topLevelSelection(ids)
        guard !items.isEmpty else { return [] }
        let selectedFolders = items.filter { $0.kind == .folder }
        let unavailable = Set(selectedFolders.flatMap { [$0.id] + demo.contents(of: $0.id).map(\.id) })
        return ([ManagementDemo.rootFolder] + demo.contents(of: ManagementDemo.root).filter { $0.kind == .folder })
            .filter { target in
                !unavailable.contains(target.id) && (action == .consolidate || items.contains { $0.parent != target.id })
            }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 225)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                header
                if rows.isEmpty {
                    ContentUnavailableView(folder == ManagementDemo.trash ? "没有已删除的演示笔记" : "此文件夹为空",
                                           systemImage: folder == ManagementDemo.trash ? "trash" : "folder")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    table
                }
                footer
            }
        }
        .sheet(item: $operation) { operation in
            operationSheet(operation)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: onHome) {
                Label("返回首页", systemImage: "chevron.left")
            }
            .buttonStyle(.plain).foregroundStyle(Ink.green)
            .padding(.horizontal, 19).padding(.top, 24)
            Divider().padding(.horizontal, 16)
            ScrollView {
                VStack(spacing: 3) {
                    folderTree(ManagementDemo.rootFolder, depth: 0)
                    Divider().padding(.vertical, 7)
                    sidebarLink("最近删除", icon: "trash", id: ManagementDemo.trash)
                        .padding(.leading, 18)
                }
                .padding(.horizontal, 12)
            }
        }
        .background(Ink.sidebar)
    }

    private func folderTree(_ item: ManagementItem, depth: Int) -> some View {
        let children = demo.children(of: item.id).filter { $0.kind == .folder }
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
                sidebarLink(item.name, icon: item.id == ManagementDemo.root ? "tray" : "folder", id: item.id)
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
                Text("演示数据").font(.caption.weight(.semibold)).foregroundStyle(Ink.green)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Ink.sidebar, in: Capsule())
            }
            if folder == ManagementDemo.trash {
                Label("最近删除", systemImage: "trash").font(.callout)
            } else {
                HStack(spacing: 7) {
                    breadcrumb("备忘录", id: ManagementDemo.root)
                    ForEach(path) { item in
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        breadcrumb(item.name, id: item.id)
                    }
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
        NotesOutline(demo: demo, folder: folder, selection: $selected, open: browse,
                     requestDrop: { ids, target in
                         guard canDrop(ids, on: target) else { return false }
                         prepare(.move, ids: ids, destination: target)
                         return true
                     },
                     canDrop: canDrop, menu: contextMenu, delete: deleteSelection)
    }

    private func canDrop(_ ids: Set<String>, on target: String) -> Bool {
        folder != ManagementDemo.trash && !ids.isEmpty && ids.isSubset(of: Set(visibleTree.map(\.id))) &&
            destinations(for: ids).contains { $0.id == target }
    }

    private func contextMenu(for ids: Set<String>) -> NSMenu? {
        guard !ids.isEmpty else { return nil }
        let menu = NSMenu()
        if ids.count == 1, let item = visibleTree.first(where: { ids.contains($0.id) && $0.kind == .folder }) {
            menu.addItem(NotesOutline.menuItem("打开") { browse(item.id) })
            menu.addItem(.separator())
        }
        if folder != ManagementDemo.trash {
            if !destinations(for: ids).isEmpty {
                menu.addItem(NotesOutline.menuItem("移动…") { prepare(.move, ids: ids) })
            }
            for action in ManagementOperation.deletions where canDelete(action, ids: ids) {
                menu.addItem(NotesOutline.menuItem(action.rawValue) { prepare(action, ids: ids) })
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func deleteSelection() -> Bool {
        guard folder != ManagementDemo.trash else { return false }
        if canDelete(.trashNotes, ids: selected) { prepare(.trashNotes) }
        else if canDelete(.emptyFolders, ids: selected) { prepare(.emptyFolders) }
        else { return false }
        return true
    }

    @ViewBuilder private func dropDestination<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        if id == ManagementDemo.trash || folder == ManagementDemo.trash {
            content()
        } else {
            content()
                .background(dropTarget == id ? Ink.green.opacity(0.18) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .dropDestination(for: ManagementDrag.self) { payload, _ in
                    let ids = Set(payload.flatMap(\.ids))
                    guard canDrop(ids, on: id) else { return false }
                    prepare(.move, ids: ids, destination: id)
                    return true
                } isTargeted: { active in
                    if active { dropTarget = id }
                    else if dropTarget == id { dropTarget = nil }
                }
        }
    }

    @ViewBuilder private func deleteActions(for ids: Set<String>) -> some View {
        ForEach(ManagementOperation.deletions) { action in
            Button(action.rawValue, role: .destructive) { prepare(action, ids: ids) }
                .disabled(!canDelete(action, ids: ids))
        }
    }

    private func canDelete(_ action: ManagementOperation, ids: Set<String>) -> Bool {
        let items = topLevelSelection(ids)
        guard !items.isEmpty else { return false }
        switch action {
        case .emptyFolders:
            return items.allSatisfy { $0.kind == .folder && demo.children(of: $0.id).isEmpty }
        case .consolidate:
            return items.allSatisfy { $0.kind == .folder } && !destinations(for: ids, action: .consolidate).isEmpty
        case .trashNotes:
            return items.allSatisfy { $0.kind == .note }
        case .move:
            return false
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !status.isEmpty {
                Label(status, systemImage: "checkmark.circle").foregroundStyle(Ink.green)
                    .font(.callout)
            }
            HStack {
                Text(selected.isEmpty ? "\(rows.count) 项" : "已选 \(selected.count) 项")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Button { undo() } label: { Label("撤销", systemImage: "arrow.uturn.backward") }
                        .disabled(undoHistory.isEmpty)
                    Button { redo() } label: { Label("重做", systemImage: "arrow.uturn.forward") }
                        .disabled(redoHistory.isEmpty)
                }
                .labelStyle(.titleAndIcon)
                .fixedSize()
                if folder != ManagementDemo.trash {
                    Menu("删除") { deleteActions(for: selected) }
                        .fixedSize().disabled(chosen.isEmpty)
                    Button("移动…") { prepare(.move) }
                        .buttonStyle(.borderedProminent)
                        .disabled(chosen.isEmpty || possibleDestinations.isEmpty)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background(Ink.card)
        .overlay(alignment: .top) { Divider() }
    }

    private func operationSheet(_ action: ManagementOperation) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(action.rawValue).font(.title2.weight(.semibold))
            Text(summary(for: action)).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(chosen) { item in
                        Label(item.name, systemImage: item.kind == .folder ? "folder" : "doc.text")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: min(110, CGFloat(chosen.count) * 24))
            if action.needsDestination {
                Picker("目标文件夹", selection: $destination) {
                    ForEach(possibleDestinations) { item in
                        let label = item.id == ManagementDemo.root ? item.name
                            : (["备忘录"] + demo.path(to: item.id).map(\.name)).joined(separator: " / ")
                        Text(label).tag(item.id)
                    }
                }
            }
            Text("仅更改演示数据").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("取消") { operation = nil }.keyboardShortcut(.cancelAction)
                Button(action.destructive ? "确认" : "移动", role: action.destructive ? .destructive : nil) {
                    apply(action)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24).frame(width: 470)
    }

    private func summary(for action: ManagementOperation) -> String {
        switch action {
        case .move:
            let notes = chosen.count - folders.count
            if folders.isEmpty { return "移动 \(notes) 条笔记。" }
            if notes == 0 { return "移动 \(folders.count) 个文件夹，并保留其中的子文件夹和笔记。" }
            return "移动 \(folders.count) 个文件夹和 \(notes) 条笔记。所选文件夹中的子文件夹和笔记会一起移动。"
        case .consolidate:
            let noteCount = subtree.filter { $0.kind == .note }.count
            let folderCount = folders.count + subtree.filter { $0.kind == .folder }.count
            return "将 \(noteCount) 条笔记汇入同一个目标文件夹，然后移除 \(folderCount) 个已清空的文件夹（含子文件夹）。"
        case .emptyFolders:
            return "删除 \(folders.count) 个空文件夹。"
        case .trashNotes:
            return "将 \(chosen.count) 条笔记移到演示数据的「最近删除」。"
        }
    }

    private func browse(_ id: String) {
        if id != ManagementDemo.trash {
            expanded.insert(ManagementDemo.root)
            expanded.formUnion(demo.path(to: id).map(\.id))
        }
        guard id != folder else { return }
        folder = id
        selected = []
    }

    private func prepare(_ action: ManagementOperation, ids: Set<String>? = nil, destination preferred: String? = nil) {
        let items = ids ?? selected
        guard folder != ManagementDemo.trash,
              !items.isEmpty, items.isSubset(of: Set(visibleTree.map(\.id))) else { return }
        if action.destructive && !canDelete(action, ids: items) { return }
        let targets = destinations(for: items, action: action)
        if action.needsDestination && targets.isEmpty { return }
        selected = items
        destination = preferred ?? targets.first?.id ?? ""
        operation = action
    }

    private func apply(_ action: ManagementOperation) {
        guard !chosen.isEmpty else { return }
        if action.needsDestination && !possibleDestinations.contains(where: { $0.id == destination }) { return }
        let pickedIDs = Set(chosen.map(\.id))
        let subtreeIDs = Set(subtree.map(\.id))
        let removedFolderIDs = Set((folders + subtree).filter { $0.kind == .folder }.map(\.id))
        let result = summary(for: action)
        undoHistory.append(demo)
        redoHistory = []
        switch action {
        case .move, .trashNotes:
            let target = action == .move ? destination : ManagementDemo.trash
            for index in demo.items.indices where pickedIDs.contains(demo.items[index].id) {
                demo.items[index].parent = target
            }
        case .emptyFolders:
            demo.items.removeAll { pickedIDs.contains($0.id) }
        case .consolidate:
            for index in demo.items.indices where subtreeIDs.contains(demo.items[index].id) && demo.items[index].kind == .note {
                demo.items[index].parent = destination
            }
            demo.items.removeAll { removedFolderIDs.contains($0.id) }
        }
        selected = []
        operation = nil
        status = "演示已完成。\(result)"
    }

    private func undo() {
        guard let previous = undoHistory.popLast() else { return }
        redoHistory.append(demo)
        restore(previous, message: "已撤销上一次操作。")
    }

    private func redo() {
        guard let next = redoHistory.popLast() else { return }
        undoHistory.append(demo)
        restore(next, message: "已重做上一次操作。")
    }

    private func restore(_ snapshot: ManagementDemo, message: String) {
        demo = snapshot
        if folder != ManagementDemo.trash && demo.path(to: folder).isEmpty { folder = ManagementDemo.root }
        if folder != ManagementDemo.trash { browse(folder) }
        selected = []
        status = message
    }
}

private struct NotesOutline: NSViewRepresentable {
    let demo: ManagementDemo
    let folder: String
    @Binding var selection: Set<String>
    let open: (String) -> Void
    let requestDrop: (Set<String>, String) -> Bool
    let canDrop: (Set<String>, String) -> Bool
    let menu: (Set<String>) -> NSMenu?
    let delete: () -> Bool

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
        outline.deleteSelection = { [weak coordinator] in coordinator?.configuration?.delete() ?? false }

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
        var deleteSelection: (() -> Bool)?

        override func menu(for event: NSEvent) -> NSMenu? {
            makeMenu?(row(at: convert(event.locationInWindow, from: nil)))
        }

        override func keyDown(with event: NSEvent) {
            switch event.charactersIgnoringModifiers {
            case "\r", "\u{3}":
                if openSelection?() == true { return }
            case "\u{7F}", "\u{F728}":
                if deleteSelection?() == true { return }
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

            if previous?.demo != configuration.demo || previous?.folder != configuration.folder {
                let navigated = previous?.folder != configuration.folder
                let expanded = navigated ? [] : Set(keys.compactMap { outline.isItemExpanded($0.value) ? $0.key : nil })
                let tree = configuration.demo.contents(of: configuration.folder)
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
                return CenteredCell(title: item.name, symbol: item.kind == .folder ? "folder" : "doc.text")
            case "kind":
                return CenteredCell(title: item.kind == .folder ? "文件夹" : "笔记")
            case "count":
                guard item.kind == .folder else { return nil }
                let count = configuration?.demo.contents(of: id).filter { $0.kind == .note }.count ?? 0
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
            guard row >= 0, let id = outline.item(atRow: row) as? String, items[id]?.kind == .folder else { return false }
            configuration?.open(id)
            return true
        }

        fileprivate func menu(in outline: NSOutlineView, at row: Int) -> NSMenu? {
            guard row >= 0, let id = outline.item(atRow: row) as? String else { return nil }
            let selected = selection(in: outline)
            return configuration?.menu(selected.contains(id) ? selected : [id])
        }

        func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
            guard configuration?.folder != ManagementDemo.trash, let id = item as? String,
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
