import SwiftUI
import UniformTypeIdentifiers

private struct ManagementDrag: Codable, Transferable {
    let ids: Set<String>

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .init(exportedAs: "com.flomo-note-import.management-selection"))
    }
}

private struct ManagementItem: Identifiable {
    enum Kind { case folder, note }
    var id: String
    var parent: String
    var name: String
    var kind: Kind
}

private struct ManagementDemo {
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
    @State private var undoSnapshot: ManagementDemo?
    @State private var dropTarget: String?

    private var rows: [ManagementItem] { demo.children(of: folder) }
    private var chosen: [ManagementItem] { rows.filter { selected.contains($0.id) } }
    private var folders: [ManagementItem] { chosen.filter { $0.kind == .folder } }
    private var subtree: [ManagementItem] { folders.flatMap { demo.contents(of: $0.id) } }
    private var path: [ManagementItem] { demo.path(to: folder) }
    private var possibleDestinations: [ManagementItem] { destinations(for: selected) }

    private func destinations(for ids: Set<String>) -> [ManagementItem] {
        let selectedFolders = rows.filter { ids.contains($0.id) && $0.kind == .folder }
        let descendants = selectedFolders.flatMap { demo.contents(of: $0.id).map(\.id) }
        let unavailable = Set(descendants).union(selectedFolders.map(\.id)).union([folder])
        return ([ManagementDemo.rootFolder] + demo.contents(of: ManagementDemo.root).filter { $0.kind == .folder })
            .filter { !unavailable.contains($0.id) }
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
        Table(rows, selection: $selected) {
            TableColumn("名称") { item in
                nameCell(item)
            }
            TableColumn("类别") { item in
                Text(item.kind == .folder ? "文件夹" : "笔记")
            }
            .width(min: 72, ideal: 92)
            TableColumn("内容") { item in
                if item.kind == .folder {
                    Text("\(demo.contents(of: item.id).filter { $0.kind == .note }.count) 条笔记")
                        .monospacedDigit()
                }
            }
            .width(min: 85, ideal: 110)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                if openableFolder(ids) != nil {
                    Button("打开") { open(ids) }
                    Divider()
                }
                if folder != ManagementDemo.trash {
                    Button("移动…") { prepare(.move, ids: ids) }
                        .disabled(destinations(for: ids).isEmpty)
                    deleteActions(for: ids)
                }
            }
        } primaryAction: { ids in
            open(ids)
        }
        .onKeyPress(.return) {
            guard openableFolder(selected) != nil else { return .ignored }
            open(selected)
            return .handled
        }
        .onKeyPress(.delete) {
            guard folder != ManagementDemo.trash, !selected.isEmpty else { return .ignored }
            if canDelete(.trashNotes, ids: selected) { prepare(.trashNotes) }
            else if canDelete(.emptyFolders, ids: selected) { prepare(.emptyFolders) }
            else { return .ignored }
            return .handled
        }
    }

    @ViewBuilder private func nameCell(_ item: ManagementItem) -> some View {
        let label = Label(item.name, systemImage: item.kind == .folder ? "folder" : "doc.text")
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        if folder == ManagementDemo.trash {
            label
        } else if item.kind == .folder {
            dropDestination(item.id) {
                label.draggable(drag(for: item))
            }
        } else {
            label.draggable(drag(for: item))
        }
    }

    private func drag(for item: ManagementItem) -> ManagementDrag {
        ManagementDrag(ids: selected.contains(item.id) ? selected : [item.id])
    }

    @ViewBuilder private func dropDestination<Content: View>(_ id: String, @ViewBuilder content: () -> Content) -> some View {
        if id == ManagementDemo.trash || folder == ManagementDemo.trash {
            content()
        } else {
            content()
                .background(dropTarget == id ? Ink.green.opacity(0.18) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
                .dropDestination(for: ManagementDrag.self) { payload, _ in
                    let ids = payload.first?.ids ?? []
                    guard !ids.isEmpty, ids.isSubset(of: Set(rows.map(\.id))),
                          destinations(for: ids).contains(where: { $0.id == id }) else { return false }
                    prepare(.move, ids: ids, destination: id)
                    return true
                } isTargeted: { active in
                    if active { dropTarget = id }
                    else if dropTarget == id { dropTarget = nil }
                }
        }
    }

    private func openableFolder(_ ids: Set<String>) -> ManagementItem? {
        guard ids.count == 1 else { return nil }
        return rows.first { ids.contains($0.id) && $0.kind == .folder }
    }

    private func open(_ ids: Set<String>) {
        if let item = openableFolder(ids) { browse(item.id) }
    }

    @ViewBuilder private func deleteActions(for ids: Set<String>) -> some View {
        ForEach([ManagementOperation.emptyFolders, .consolidate, .trashNotes]) { action in
            Button(action.rawValue, role: .destructive) { prepare(action, ids: ids) }
                .disabled(!canDelete(action, ids: ids))
        }
    }

    private func canDelete(_ action: ManagementOperation, ids: Set<String>) -> Bool {
        let items = rows.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return false }
        switch action {
        case .emptyFolders:
            return items.allSatisfy { $0.kind == .folder && demo.children(of: $0.id).isEmpty }
        case .consolidate:
            return items.allSatisfy { $0.kind == .folder } && !destinations(for: ids).isEmpty
        case .trashNotes:
            return items.allSatisfy { $0.kind == .note }
        case .move:
            return false
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !status.isEmpty {
                HStack {
                    Label(status, systemImage: "checkmark.circle").foregroundStyle(Ink.green)
                    Spacer()
                    Button("撤销") { undo() }.disabled(undoSnapshot == nil)
                }
                .font(.callout)
            }
            HStack {
                Text(selected.isEmpty ? "\(rows.count) 项" : "已选 \(selected.count) 项")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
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
              !items.isEmpty, items.isSubset(of: Set(rows.map(\.id))) else { return }
        if action.destructive && !canDelete(action, ids: items) { return }
        let targets = destinations(for: items)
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
        undoSnapshot = demo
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
        guard let snapshot = undoSnapshot else { return }
        demo = snapshot
        undoSnapshot = nil
        if folder != ManagementDemo.trash && demo.path(to: folder).isEmpty { folder = ManagementDemo.root }
        selected = []
        status = "已撤销上一次操作。"
    }
}
