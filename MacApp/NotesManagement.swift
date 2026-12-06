import SwiftUI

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

    var items = [
        ManagementItem(id: "import", parent: root, name: "Flomo 导出", kind: .folder),
        ManagementItem(id: "archive", parent: root, name: "归档", kind: .folder),
        ManagementItem(id: "empty", parent: root, name: "待清理", kind: .folder),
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
    @State private var expanded: Set<String> = ["import"]
    @State private var selected: Set<String> = []
    @State private var operation: ManagementOperation?
    @State private var destination = ""
    @State private var status = ""
    @State private var undoSnapshot: ManagementDemo?

    private var rows: [ManagementItem] { demo.children(of: folder) }
    private var chosen: [ManagementItem] { rows.filter { selected.contains($0.id) } }
    private var folders: [ManagementItem] { chosen.filter { $0.kind == .folder } }
    private var subtree: [ManagementItem] { folders.flatMap { demo.contents(of: $0.id) } }
    private var path: [ManagementItem] { demo.path(to: folder) }
    private var possibleDestinations: [ManagementItem] {
        let unavailable = Set((folders + subtree).map(\.id)).union([folder])
        let root = ManagementItem(id: ManagementDemo.root, parent: "", name: "备忘录", kind: .folder)
        return ([root] + demo.contents(of: ManagementDemo.root).filter { $0.kind == .folder })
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
                    tableHeader
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { row($0) }
                        }
                        .padding(.horizontal, 24)
                    }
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
                    sidebarLink("备忘录", icon: "tray", id: ManagementDemo.root)
                    ForEach(demo.children(of: ManagementDemo.root).filter { $0.kind == .folder }) {
                        folderTree($0, depth: 0)
                    }
                    Divider().padding(.vertical, 9)
                    sidebarLink("最近删除", icon: "trash", id: ManagementDemo.trash)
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
                sidebarLink(item.name, icon: "folder", id: item.id)
            }
            .padding(.leading, CGFloat(depth) * 12)
            if expanded.contains(item.id) {
                ForEach(children) { folderTree($0, depth: depth + 1) }
            }
        })
    }

    private func sidebarLink(_ title: String, icon: String, id: String) -> some View {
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

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { selected.count == rows.count }, set: { enabled in
                selected = enabled ? Set(rows.map(\.id)) : []
            })) { Text("全选") }
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(folder == ManagementDemo.trash)
            Text("名称")
            Spacer()
            Text("内容").frame(width: 106, alignment: .trailing)
        }
        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        .padding(.horizontal, 36).padding(.vertical, 9)
        .background(Ink.sidebar.opacity(0.55))
    }

    private func row(_ item: ManagementItem) -> some View {
        let isFolder = item.kind == .folder
        let isChecked = selected.contains(item.id)
        return HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { isChecked }, set: { enabled in
                if enabled { selected.insert(item.id) } else { selected.remove(item.id) }
            })) { Text("选择 \(item.name)") }
                .toggleStyle(.checkbox).labelsHidden()
                .disabled(folder == ManagementDemo.trash)
            Image(systemName: isFolder ? "folder" : "doc.text")
                .font(.system(size: 17)).foregroundStyle(Ink.green).frame(width: 22)
            if isFolder {
                Button(item.name) { browse(item.id) }
                    .buttonStyle(.plain).fontWeight(.medium)
                    .accessibilityHint("打开文件夹")
            } else {
                Text(item.name)
            }
            Spacer()
            if isFolder {
                Text("\(demo.contents(of: item.id).filter { $0.kind == .note }.count) 条笔记")
                    .font(.caption).foregroundStyle(.secondary)
                Button { browse(item.id) } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Ink.green)
                }
                .buttonStyle(.plain).accessibilityLabel("打开 \(item.name)")
            } else {
                Text("笔记").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 45)
        .background(isChecked ? Ink.green.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .overlay(alignment: .bottom) { Divider().allowsHitTesting(false) }
    }

    private var hasOnlyFolders: Bool { !chosen.isEmpty && chosen.count == folders.count }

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
                Menu("删除") {
                    Button(ManagementOperation.emptyFolders.rawValue, role: .destructive) { prepare(.emptyFolders) }
                        .disabled(!hasOnlyFolders || !subtree.isEmpty)
                    Button(ManagementOperation.consolidate.rawValue, role: .destructive) { prepare(.consolidate) }
                        .disabled(!hasOnlyFolders || possibleDestinations.isEmpty)
                    Button(ManagementOperation.trashNotes.rawValue, role: .destructive) { prepare(.trashNotes) }
                        .disabled(chosen.isEmpty || !folders.isEmpty)
                }
                .fixedSize().disabled(chosen.isEmpty)
                Button("移动…") { prepare(.move) }
                    .buttonStyle(.borderedProminent)
                    .disabled(chosen.isEmpty || possibleDestinations.isEmpty)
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
        folder = id
        selected = []
    }

    private func prepare(_ action: ManagementOperation) {
        destination = possibleDestinations.first?.id ?? ""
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
