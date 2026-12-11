import SwiftUI
import UniformTypeIdentifiers
import ImageIO

enum Ink {
    static let canvas = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(calibratedRed: 0.09, green: 0.12, blue: 0.11, alpha: 1)
        : NSColor(calibratedRed: 0.976, green: 0.971, blue: 0.95, alpha: 1) })
    static let sidebar = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(calibratedRed: 0.12, green: 0.16, blue: 0.14, alpha: 1)
        : NSColor(calibratedRed: 0.926, green: 0.939, blue: 0.9, alpha: 1) })
    static let card = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(calibratedRed: 0.145, green: 0.177, blue: 0.157, alpha: 1)
        : NSColor(calibratedRed: 1, green: 0.995, blue: 0.972, alpha: 1) })
    static let green = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(calibratedRed: 0.61, green: 0.79, blue: 0.62, alpha: 1)
        : NSColor(calibratedRed: 0.11, green: 0.30, blue: 0.21, alpha: 1) })
    static let importedCard = Color(nsColor: .windowBackgroundColor)
    static let line = Color.primary.opacity(0.10)
    static let action = Color(red: 0.15, green: 0.34, blue: 0.24)
}

private enum AppName {
    static let display = "迁移至苹果备忘录"
    private static let bundledIcon = Bundle.main.url(forResource: "BrandIcon", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))
    static var icon: NSImage { bundledIcon ?? NSApplication.shared.applicationIconImage }
}

enum SourcePlatform: String, CaseIterable, Identifiable, Sendable {
    case flomo, markdown
    var id: Self { self }
    var name: String { self == .markdown ? "Markdown" : rawValue }
    var backupLabel: String { "选择 " + name + " 备份" }
    var summary: String {
        switch self {
        case .flomo: "浮墨笔记 · ZIP、导出文件夹或 HTML"
        case .markdown: "万能导、Notion 等 · Markdown 文件夹或 ZIP"
        }
    }
    var fileTypes: [UTType] { self == .flomo ? [.zip, .folder, .html] : [.zip, .folder] }

    func read(_ url: URL) throws -> ImportSource {
        switch self {
        case .flomo: try ExportReader.read(url)
        case .markdown: try MarkdownReader.read(url)
        }
    }
}

enum Shelf: Hashable {
    case all, pending, imported, untagged, filtered, tag(String)
}

struct AITitleProposal: Identifiable, Equatable {
    enum Status { case pending, applied, conflict }
    let id: String
    let original: String
    let suggested: String
    let recommendsChange: Bool
    var status: Status = .pending
}

@MainActor final class Desk: ObservableObject {
    @Published private(set) var platform: SourcePlatform?
    @Published var source: ImportSource?
    @Published var shelf: Shelf = .all
    @Published var query = ""
    @Published var tagFilters: Set<String> = []
    @Published var checked: Set<String> = []
    @Published private(set) var imported: Set<String> = []
    @Published var expanded: Set<String> = []
    @Published var titles: [String: String] = [:]
    @Published var routes: [String: String] = [:]
    @Published var pathOverrides: [String: String] = [:]
    @Published var layout = Layout(rawValue: UserDefaults.standard.string(forKey: "folderLayout") ?? "") ?? .grouped {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "folderLayout") }
    }
    @Published var folder = UserDefaults.standard.string(forKey: "importRootFolder") ?? "Flomo 导出" {
        didSet { UserDefaults.standard.set(folder, forKey: "importRootFolder") }
    }
    @Published var markdownFolder = UserDefaults.standard.string(forKey: "markdownRootFolder") ?? "Markdown 导入" {
        didSet { UserDefaults.standard.set(markdownFolder, forKey: "markdownRootFolder") }
    }
    @Published var account = UserDefaults.standard.string(forKey: "importAccount") ?? "" {
        didSet { UserDefaults.standard.set(account, forKey: "importAccount") }
    }
    @Published var untaggedPlacement = UntaggedPlacement(
        rawValue: UserDefaults.standard.string(forKey: "untaggedPlacement") ?? ""
    ) ?? .folder {
        didSet { UserDefaults.standard.set(untaggedPlacement.rawValue, forKey: "untaggedPlacement") }
    }
    @Published var loading = false
    @Published var importing = false
    @Published var generating = false
    @Published var notice = ""
    @Published var results: [String: ImportResult] = [:]
    @Published var aiErrors: [String: String] = [:]
    @Published private(set) var aiReview: [AITitleProposal] = []
    @Published private(set) var aiReviewCycle = 0
    @Published var aiEnabled = UserDefaults.standard.bool(forKey: "aiEnabled")
    @Published var ai = AIConfig(
        format: AIProtocol(rawValue: UserDefaults.standard.string(forKey: "aiFormat") ?? "") ?? .openAI,
        base: UserDefaults.standard.string(forKey: "aiBase") ?? "",
        model: UserDefaults.standard.string(forKey: "aiModel") ?? "",
        key: ""
    )
    private static let lastPlatformKey = "lastSourcePlatform"
    private var loadedKey = false
    private let keyFile: AIKeyFile
    private let platformDefaults: UserDefaults
    let writer: NotesWriter

    init(keyFile: AIKeyFile = AIKeyFile(), writer: NotesWriter = NotesWriter(),
         platformDefaults: UserDefaults = .standard) {
        self.keyFile = keyFile
        self.writer = writer
        self.platformDefaults = platformDefaults
        platform = platformDefaults.string(forKey: Self.lastPlatformKey).flatMap(SourcePlatform.init(rawValue:))
    }

    var memos: [Memo] { source?.memos ?? [] }
    var tags: [String] {
        let tags = memos.flatMap(\.tags).flatMap { tag -> [String] in
            let parts = tag.split(separator: "/")
            return (1...max(1, parts.count)).map { parts.prefix($0).joined(separator: "/") }.filter { !$0.isEmpty }
        }
        return Array(Set(tags)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    var visible: [Memo] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return memos.filter { memo in
            matches(memo, shelf) && (search.isEmpty || (titles[memo.id] ?? memo.displayTitle).localizedCaseInsensitiveContains(search)
                 || memo.text.localizedCaseInsensitiveContains(search) || memo.tags.joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
    }
    var selected: [Memo] { visible.filter { checked.contains($0.id) } }
    var visiblePendingIDs: Set<String> { Set(visible.map(\.id)).subtracting(imported) }
    var everythingVisibleChecked: Bool { !visiblePendingIDs.isEmpty && visiblePendingIDs.isSubset(of: checked) }
    var selectedRepeatCount: Int { selected.count { imported.contains($0.id) } }
    var working: Bool { loading || importing || generating }
    var missingCount: Int { memos.reduce(0) { $0 + $1.missing.count } }

    func matches(_ memo: Memo, _ shelf: Shelf) -> Bool {
        switch shelf {
        case .all: true
        case .pending: !imported.contains(memo.id)
        case .imported: imported.contains(memo.id)
        case .untagged: memo.tags.isEmpty
        case .filtered: tagFilters.contains { matches(memo, .tag($0)) }
        case .tag(let path): memo.tags.contains { $0 == path || $0.hasPrefix(path + "/") }
        }
    }

    func selectPlatform(_ platform: SourcePlatform?) {
        guard !working else { return }
        if self.platform != platform { source = nil }
        self.platform = platform
        if let platform { platformDefaults.set(platform.rawValue, forKey: Self.lastPlatformKey) }
        notice = ""
    }

    func load(_ url: URL) {
        guard !working, let chosen = platform ?? Self.onlyPlatform else { return }
        platform = chosen
        loading = true
        notice = "正在读取 \(chosen.name) 导出…"
        Task {
            defer { loading = false }
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { try chosen.read(url) }.value
                platformDefaults.set(chosen.rawValue, forKey: Self.lastPlatformKey)
                source = loaded
                shelf = .all
                tagFilters = []
                query = ""
                imported = []
                checked = []
                expanded = []
                titles = [:]
                routes = [:]
                pathOverrides = [:]
                results = [:]
                aiErrors = [:]
                aiReview = []
                let destinations = Dictionary(uniqueKeysWithValues: loaded.memos.map { ($0.id, destination($0)) })
                do { imported = try await writer.history(for: destinations, includeLegacy: chosen == .flomo) }
                catch { notice = "无法核对旧导入记录：" + error.localizedDescription }
                checked = Set(loaded.memos.map(\.id)).subtracting(imported)
                if notice.hasPrefix("无法核对") { return }
                notice = missingCount > 0 ? "发现 \(missingCount) 个缺失附件，相关条目会在导入结果中标出。" : ""
            } catch { notice = error.localizedDescription }
        }
    }

    private static var onlyPlatform: SourcePlatform? {
        SourcePlatform.allCases.count == 1 ? SourcePlatform.allCases.first : nil
    }

    func checkVisible() {
        if everythingVisibleChecked { checked.subtract(visiblePendingIDs) }
        else { checked.formUnion(visiblePendingIDs) }
    }

    func choices(_ memo: Memo) -> [String] {
        let tags = memo.tags.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Array(Set(tags.filter { tag in !tags.contains { $0.hasPrefix(tag + "/") } })).sorted {
            let left = $0.split(separator: "/").count, right = $1.split(separator: "/").count
            return left == right ? $0.localizedStandardCompare($1) == .orderedAscending : left > right
        }
    }
    func route(_ memo: Memo) -> String {
        if let custom = routes[memo.id] { return custom }
        let choices = choices(memo)
        if case .tag(let filter) = shelf,
           let matching = choices.first(where: { $0 == filter || $0.hasPrefix(filter + "/") }) { return matching }
        return choices.first ?? "未分类"
    }
    func destination(_ memo: Memo) -> Destination {
        if let folders = memo.sourceFolders {
            return Destination(account: account.trimmingCharacters(in: .whitespacesAndNewlines),
                               components: [markdownFolder.trimmingCharacters(in: .whitespacesAndNewlines)] + folders)
        }
        let route = route(memo)
        let override = pathOverrides[route]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Destination.resolve(account: account, layout: layout, root: folder,
                                   tagPath: memo.tags.isEmpty ? "未分类" : (override.isEmpty ? route : override),
                                   isUntagged: memo.tags.isEmpty, untaggedPlacement: untaggedPlacement)
    }
    func importPicked(allowDuplicates: Bool = false) {
        guard !working, let source, !selected.isEmpty else { return }
        let root = platform == .markdown ? markdownFolder : folder
        if (platform == .markdown || layout == .grouped) && root.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            notice = "请输入根文件夹名称。"
            return
        }
        let batch = selected.map {
            ImportItem(memo: $0, title: titles[$0.id] ?? "", destination: destination($0),
                       allowDuplicate: allowDuplicates && imported.contains($0.id))
        }
        importing = true
        for item in batch { results[item.memo.id] = nil }
        notice = "正在导入 0 / \(batch.count)…"
        Task {
            defer { importing = false; withExtendedLifetime(source) {} }
            await writer.run(batch) { [weak self] result in
                await self?.report(result, batch: batch)
            }
            let outcomes = batch.compactMap { results[$0.memo.id] }
            notice = "导入 \(outcomes.filter { $0.kind == .imported }.count) 条 · 跳过 \(outcomes.filter { $0.kind == .skipped }.count) 条 · 失败 \(outcomes.filter { $0.kind == .failed }.count) 条"
        }
    }
    private func report(_ result: ImportResult, batch: [ImportItem]) {
        results[result.id] = result
        if result.kind != .failed {
            imported.insert(result.id)
            checked.remove(result.id)
        }
        let finished = batch.filter { results[$0.memo.id] != nil }.count
        notice = "正在导入 \(finished) / \(batch.count)…"
    }
    func loadKeyIfNeeded() throws {
        if !loadedKey { ai.key = try keyFile.read(); loadedKey = true }
    }
    func saveAI(_ value: AIConfig, enabled: Bool) throws {
        if enabled {
            guard value.endpoint != nil else { throw AppFailure("请输入有效的 Base URL。远程地址请使用 HTTPS。") }
            guard !value.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AppFailure("请输入模型名，再保存设置。")
            }
        }
        var value = value
        value.key = value.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.key.contains(where: { $0.isNewline }) else { throw AppFailure("API Key 应为单行。") }
        try keyFile.write(value.key)
        UserDefaults.standard.set(enabled, forKey: "aiEnabled")
        UserDefaults.standard.set(value.format.rawValue, forKey: "aiFormat")
        UserDefaults.standard.set(value.base, forKey: "aiBase")
        UserDefaults.standard.set(value.model, forKey: "aiModel")
        ai = value
        aiEnabled = enabled
        loadedKey = true
    }
    func setTitle(_ draft: String, for id: String) {
        let title = normalizedTitle(draft)
        titles[id] = title
        aiErrors[id] = nil
    }

    var titleCandidates: [Memo] {
        selected.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    private func currentTitle(_ memo: Memo) -> String {
        let title = titles[memo.id] ?? ""
        return title.isEmpty ? memo.displayTitle : title
    }

    func generatePicked(onReviewReady: @escaping @MainActor () -> Void) {
        guard !working, aiEnabled, ai.isReady else { return }
        do { try loadKeyIfNeeded() }
        catch { notice = error.localizedDescription; return }
        let batch = titleCandidates.map { (memo: $0, original: currentTitle($0)) }
        guard !batch.isEmpty else { return }
        let config = ai
        generating = true
        notice = "正在生成 0 / \(batch.count) 个标题…"
        for item in batch { aiErrors[item.memo.id] = nil }
        Task {
            let inputs = batch.enumerated().map { index, item in
                TitleAI.NoteInput(id: index, original: item.original, text: item.memo.text)
            }
            let result = await TitleAI.generate(config, notes: inputs) { [weak self] result in
                self?.notice = "正在批量生成 \(result.completed) / \(batch.count) 个标题…"
            }
            let proposals = batch.enumerated().compactMap { index, item -> AITitleProposal? in
                guard let value = result.suggestions[index] else {
                    aiErrors[item.memo.id] = result.failures[index] ?? "未生成标题。"
                    return nil
                }
                let clean = item.memo.withoutClassificationTags(value.title)
                let suggestion = normalizedTitle(clean.isEmpty ? item.original : clean)
                let changed = currentTitle(item.memo) != item.original
                return AITitleProposal(id: item.memo.id, original: item.original, suggested: suggestion,
                                       recommendsChange: value.recommend && suggestion != item.original,
                                       status: changed ? .conflict : .pending)
            }
            let refreshed = Set(proposals.map(\.id))
            aiReview = aiReview.filter { !refreshed.contains($0.id) && $0.status == .pending } + proposals
            generating = false
            let failed = batch.count - proposals.count
            notice = failed == 0 ? "已生成 \(proposals.count) 个标题，等待审阅。"
                : "已生成 \(proposals.count) 个标题，\(failed) 条生成失败。"
            if !proposals.isEmpty { aiReviewCycle += 1; onReviewReady() }
        }
    }

    func applyAITitles(_ ids: Set<String>) {
        guard !working, !ids.isEmpty else { return }
        let byID = Dictionary(uniqueKeysWithValues: memos.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        var review = aiReview
        var applied = 0
        var conflicts = 0
        for index in review.indices where ids.contains(review[index].id) && review[index].status == .pending {
            let proposal = review[index]
            guard let memo = byID[proposal.id], currentTitle(memo) == proposal.original else {
                review[index].status = .conflict
                conflicts += 1
                continue
            }
            titles[proposal.id] = proposal.suggested
            aiErrors[proposal.id] = nil
            review[index].status = .applied
            applied += 1
        }
        aiReview = review
        notice = conflicts == 0 ? "已应用 \(applied) 个 AI 标题。"
            : "已应用 \(applied) 个 AI 标题，\(conflicts) 个原标题已修改。"
    }
}

struct DeskView: View {
    @ObservedObject var desk: Desk
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @State private var picking = false
    @State private var hovering = false
    @State private var confirmImport = false
    @State private var confirmAI = false
    @State private var choosingPath = false
    @State private var renamingBatch = false
    @State private var managingNotes = false

    var body: some View {
        Group {
            if managingNotes {
                NotesManagementView { managingNotes = false }
            } else if let platform = desk.platform {
                HStack(spacing: 0) {
                    sidebar.frame(width: 228)
                    Rectangle().fill(Ink.line).frame(width: 1)
                    VStack(spacing: 0) {
                        header
                        Rectangle().fill(Ink.line).frame(height: 1)
                        if desk.source != nil { memoList }
                        else { empty(for: platform) }
                        statusBar
                    }
                }
            } else {
                platformPicker
            }
        }
        .frame(minWidth: managingNotes || desk.platform != nil ? 850 : 570,
               minHeight: managingNotes || desk.platform != nil ? 600 : 465)
        .background(Ink.canvas)
        .tint(Ink.green)
        .fileImporter(isPresented: $picking, allowedContentTypes: desk.platform?.fileTypes ?? [.zip, .folder]) { result in
            switch result {
            case .success(let url): desk.load(url)
            case .failure(let error): desk.notice = error.localizedDescription
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !managingNotes, urls.count == 1, let first = urls.first, first.isFileURL, !desk.working,
                  desk.platform != nil || SourcePlatform.allCases.count == 1 else { return false }
            desk.load(first)
            return true
        } isTargeted: { hovering = $0 }
        .overlay { if hovering { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.green, lineWidth: 3).padding(5).allowsHitTesting(false) } }
        .confirmationDialog(desk.selectedRepeatCount > 0 ? "再次导入已导入的笔记？" : "写入苹果备忘录",
                            isPresented: $confirmImport, titleVisibility: .visible) {
            if desk.selectedRepeatCount > 0 {
                Button("继续导入并创建副本") { desk.importPicked(allowDuplicates: true) }
            } else {
                Button("导入 \(desk.selected.count) 条") { desk.importPicked() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            if desk.selectedRepeatCount > 0 {
                Text("选中的 \(desk.selected.count) 条笔记中，有 \(desk.selectedRepeatCount) 条已有导入记录。继续会为这些笔记创建新的副本。")
            } else {
                Text("将使用 \(desk.account.isEmpty ? "备忘录默认账户" : desk.account)。请先核对各条笔记下方的目标路径。")
            }
        }
        .confirmationDialog("为所选文章生成标题", isPresented: $confirmAI, titleVisibility: .visible) {
            Button("生成 \(desk.titleCandidates.count) 个标题") {
                desk.generatePicked { openWindow(id: "ai-title-review") }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会把所选文章的当前标题和正文摘录分批发送到 \(desk.ai.endpoint?.host ?? "所配置的服务")。图片和附件不会发送。")
        }
        .popover(isPresented: $choosingPath, arrowEdge: .bottom) { destinationSettings }
        .sheet(isPresented: $renamingBatch) { BatchTitles(desk: desk, memos: desk.selected) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 11) {
                Image(nsImage: AppName.icon)
                    .resizable().scaledToFit().frame(width: 42, height: 42)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppName.display).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if let platform = desk.platform {
                        Text("来源 · " + platform.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }.padding(.horizontal, 17).padding(.top, 17)
            if let platform = desk.platform {
                Button { desk.selectPlatform(nil) } label: {
                    Label("返回平台选择", systemImage: "chevron.left")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
                .foregroundStyle(Ink.green).disabled(desk.working)
                .padding(.horizontal, 21)
                Button { picking = true } label: {
                    Label(platform.backupLabel, systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(PaperButton(emphasis: false)).disabled(desk.working).padding(.horizontal, 15)
            }

            if desk.source != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        shelfRow("全部文章", icon: "square.stack", for: .all)
                        shelfRow("待导入", icon: "circle.dashed", for: .pending)
                        shelfRow("已导入", icon: "checkmark.circle", for: .imported)
                        if desk.platform == .flomo { shelfRow("未打标签", icon: "tray", for: .untagged) }
                        if !desk.tags.isEmpty {
                            HStack {
                                Text("标签").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                                Spacer()
                                Menu {
                                    ForEach(desk.tags, id: \.self) { tag in
                                        Toggle(tag, isOn: Binding(get: { desk.tagFilters.contains(tag) }, set: { on in
                                            if on { desk.tagFilters.insert(tag) } else { desk.tagFilters.remove(tag) }
                                            desk.shelf = desk.tagFilters.isEmpty ? .all : .filtered
                                        }))
                                    }
                                    if !desk.tagFilters.isEmpty {
                                        Divider()
                                        Button("清除筛选") { desk.tagFilters = []; desk.shelf = .all }
                                    }
                                } label: {
                                    Label(desk.tagFilters.isEmpty ? "多选" : "\(desk.tagFilters.count) 个", systemImage: "line.3.horizontal.decrease")
                                }.menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                            }.padding(.top, 12).padding(.bottom, 5).padding(.horizontal, 10)
                            if !desk.tagFilters.isEmpty {
                                shelfRow("已选标签", icon: "line.3.horizontal.decrease", for: .filtered)
                            }
                        }
                        ForEach(desk.tags, id: \.self) { tag in
                            shelfRow(tag.split(separator: "/").last.map(String.init) ?? tag,
                                     icon: "number", for: .tag(tag),
                                     indent: min(4, max(0, tag.split(separator: "/").count - 1)))
                                .help(tag)
                        }
                    }.padding(.horizontal, 12)
                }
            } else { Spacer() }
            Rectangle().fill(Ink.line).frame(height: 1).padding(.horizontal, 13)
            Button { openSettings() } label: {
                Label("设置", systemImage: "gearshape").font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8).padding(.horizontal, 10)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 13).padding(.bottom, 15)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Ink.sidebar)
    }

    private func shelfRow(_ label: String, icon: String, for shelf: Shelf, indent: Int = 0) -> some View {
        let active = desk.shelf == shelf
        let count = desk.memos.filter { desk.matches($0, shelf) }.count
        return Button {
            desk.shelf = shelf
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 15).foregroundStyle(Ink.green.opacity(0.9))
                Text(label).lineLimit(1)
                Spacer()
                Text("\(count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: active ? .semibold : .regular))
            .padding(.vertical, 7).padding(.horizontal, 9).padding(.leading, CGFloat(indent * 10))
            .background(active ? Ink.green.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("导入工作台")
                        .font(.system(size: 30, weight: .medium, design: .serif))
                    if let source = desk.source {
                        Text(source.name + "  ·  \(desk.memos.count) 条笔记")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 20)
                if desk.source != nil {
                    Button { choosingPath.toggle() } label: {
                        Label("文件夹布局", systemImage: "folder").fixedSize()
                    }.buttonStyle(PaperButton(emphasis: false)).disabled(desk.importing)
                }
            }
            if desk.source != nil {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(desk.platform == .markdown ? "搜索标题或正文" : "搜索标题、正文或标签",
                              text: $desk.query).textFieldStyle(.plain)
                    if !desk.query.isEmpty {
                        Button { desk.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 11).frame(height: 34).background(Ink.card, in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line) }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 21)
    }

    private var platformPicker: some View {
        ScrollView {
            VStack(spacing: 23) {
                Image(nsImage: AppName.icon)
                    .resizable().scaledToFit().frame(width: 76, height: 76)
                    .accessibilityHidden(true)
                Text(AppName.display)
                    .font(.system(size: 28, weight: .semibold, design: .serif))
                HStack(alignment: .top, spacing: 14) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 14)], spacing: 14) {
                        ForEach(SourcePlatform.allCases) { platform in
                            homeCard(platform.name, detail: platform.summary, icon: "note.text") {
                                desk.selectPlatform(platform)
                            }
                            .accessibilityHint("继续选择备份")
                        }
                    }
                    homeCard("管理备忘录", detail: "浏览与整理本机笔记", icon: "folder.badge.gearshape") {
                        managingNotes = true
                    }
                    .frame(width: 244)
                }
                .frame(maxWidth: SourcePlatform.allCases.count == 1 ? 510 : 760)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.top, 88).padding(.bottom, 32)
        }
    }

    private func homeCard(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).font(.system(size: 23, weight: .medium)).foregroundStyle(Ink.green)
                        .frame(width: 48, height: 48)
                        .background(Ink.sidebar, in: RoundedRectangle(cornerRadius: 12))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.green)
                }
                Spacer(minLength: 10)
                Text(title).font(.system(size: 21, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .padding(17).frame(height: 154)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Ink.green.opacity(0.27)) }
            .contentShape(RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
    }

    private func empty(for platform: SourcePlatform) -> some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 15) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18).fill(Ink.sidebar).rotationEffect(.degrees(-9)).frame(width: 62, height: 55)
                    RoundedRectangle(cornerRadius: 16).fill(Ink.card).strokeBorder(Ink.line, lineWidth: 1)
                        .frame(width: 59, height: 54).rotationEffect(.degrees(9))
                    Image(systemName: "doc.zipper").font(.system(size: 24, weight: .light)).foregroundStyle(Ink.green)
                }.frame(height: 66)
                Text(platform == .markdown ? "拖入 Markdown 文件夹或 ZIP" : "拖入 flomo 导出的 ZIP")
                    .font(.system(size: 23, weight: .semibold, design: .serif))
                Text(platform == .markdown ? "请保留导出文件夹里的子目录和附件。" : "也可以选择已解压的导出文件夹，或汇总 HTML。")
                    .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button { picking = true } label: { Text(platform.backupLabel).padding(.horizontal, 7) }
                    .buttonStyle(PaperButton(emphasis: true)).disabled(desk.loading).padding(.top, 3)
            }.padding(.vertical, 49).frame(maxWidth: 470)
            .background(Ink.card, in: RoundedRectangle(cornerRadius: 21))
            .overlay { RoundedRectangle(cornerRadius: 21).strokeBorder(Ink.green.opacity(0.30), style: StrokeStyle(lineWidth: 1, dash: [5, 6])) }
            .padding(20)
            Spacer()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var memoList: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("全选待导入", isOn: Binding(get: { desk.everythingVisibleChecked }, set: { _ in desk.checkVisible() }))
                    .toggleStyle(.checkbox).disabled(desk.visiblePendingIDs.isEmpty || desk.working)
                Spacer()
                Text("\(desk.visible.count) 条文章 · \(desk.visible.count { desk.imported.contains($0.id) }) 条已导入").foregroundStyle(.secondary)
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 30).padding(.vertical, 13)
            if desk.visible.isEmpty {
                ContentUnavailableView("没有匹配的文章", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(spacing: 9) {
                        ForEach(desk.visible) { memo in MemoRow(memo: memo, desk: desk) }
                    }.padding(.horizontal, 27).padding(.bottom, 20)
                }
                .defaultScrollAnchor(.top)
            }
        }.frame(maxHeight: .infinity)
    }

    private var statusBar: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Ink.line).frame(height: 1)
            HStack(spacing: 12) {
                if desk.working { ProgressView().controlSize(.small) }
                VStack(alignment: .leading, spacing: 4) {
                    if desk.source != nil {
                        Text("已选 \(desk.selected.count) 条").font(.system(size: 13, weight: .semibold))
                    }
                    if !desk.notice.isEmpty {
                        Text(desk.notice).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if desk.source != nil {
                    Button { renamingBatch = true } label: {
                        Label("批量改标题", systemImage: "pencil.line").fixedSize()
                    }.buttonStyle(PaperButton(emphasis: false)).disabled(desk.working || desk.selected.isEmpty)
                    if !desk.aiReview.isEmpty {
                        Button { openWindow(id: "ai-title-review") } label: {
                            Label("审阅标题", systemImage: "rectangle.split.2x1").fixedSize()
                        }.buttonStyle(PaperButton(emphasis: false))
                    }
                    if desk.aiEnabled {
                        Button { confirmAI = true } label: { Label("为所选拟标题", systemImage: "sparkles").fixedSize() }
                            .buttonStyle(PaperButton(emphasis: false))
                            .disabled(desk.working || !desk.ai.isReady || desk.titleCandidates.isEmpty)
                    }
                    Button { confirmImport = true } label: {
                        Label("导入备忘录", systemImage: "arrow.right").fixedSize()
                    }.buttonStyle(PaperButton(emphasis: true)).disabled(desk.working || desk.selected.isEmpty)
                }
            }.frame(minHeight: 54).padding(.horizontal, 27).padding(.vertical, 7)
        }.background(Ink.card)
    }

    private var destinationSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("文件夹布局").font(.headline)
            if desk.platform == .markdown {
                TextField("根文件夹", text: $desk.markdownFolder).textFieldStyle(.roundedBorder)
                Text("在根文件夹内保留 Markdown 文件的子目录。").font(.caption).foregroundStyle(.secondary)
                TextField("账户名称（留空使用默认账户）", text: $desk.account).textFieldStyle(.roundedBorder)
            } else {
                Picker("布局", selection: $desk.layout) {
                    ForEach(Layout.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.radioGroup)
                if desk.layout == .grouped {
                    TextField("根文件夹", text: $desk.folder).textFieldStyle(.roundedBorder)
                }
                TextField("账户名称（留空使用默认账户）", text: $desk.account).textFieldStyle(.roundedBorder)
                Divider()
                Text("无标签的 MEMO").font(.system(size: 12, weight: .semibold))
                Picker("无标签的 MEMO", selection: $desk.untaggedPlacement) {
                    ForEach(UntaggedPlacement.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.radioGroup)
                Text(untaggedDestinationHint)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(19).frame(width: 360)
    }

    private var untaggedDestinationHint: String {
        if desk.untaggedPlacement == .folder { return "无标签笔记会放入「未分类」。" }
        if desk.layout == .topLevel { return "无标签笔记会进入所选账户的默认备忘录文件夹。" }
        let name = desk.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        return "无标签笔记会直接放进「" + (name.isEmpty ? "指定的根文件夹" : name) + "」。"
    }
}

struct PaperButton: ButtonStyle {
    let emphasis: Bool
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 13).frame(height: 33)
            .foregroundStyle(emphasis ? Color.white : Color.primary)
            .background(emphasis ? Ink.action : Ink.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(emphasis ? .clear : Ink.line) }
            .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.42)
    }
}

func normalizedTitle(_ value: String, trimming: Bool = true) -> String {
    let singleLine = value.map { $0.isNewline ? " " : $0 }.reduce(into: "") { $0.append($1) }
    let text = trimming ? singleLine.trimmingCharacters(in: .whitespacesAndNewlines) : singleLine
    return String(text.prefix(100))
}

struct LargeMemoCheckbox: ToggleStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            RoundedRectangle(cornerRadius: 5)
                .fill(configuration.isOn ? Ink.action : Ink.card)
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(configuration.isOn ? Color.clear : Ink.green.opacity(0.48), lineWidth: 1.2)
                }
                .overlay {
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 21, height: 21)
                .frame(width: 30, height: 29)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.5)
        .accessibilityValue(configuration.isOn ? "已勾选" : "未勾选")
        .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}

enum TitlePattern {
    static func render(_ pattern: String, original: String, number: Int) -> String {
        var rendered = ""
        var index = pattern.startIndex
        while index != pattern.endIndex {
            let suffix = pattern[index...]
            if suffix.hasPrefix("{原标题}") {
                rendered += original
                index = pattern.index(index, offsetBy: "{原标题}".count)
            } else if suffix.hasPrefix("{序号}") {
                rendered += String(number)
                index = pattern.index(index, offsetBy: "{序号}".count)
            } else {
                rendered.append(pattern[index])
                index = pattern.index(after: index)
            }
        }
        return normalizedTitle(rendered)
    }
}

struct BatchTitles: View {
    private struct Row: Identifiable {
        let id: String
        let original: String
        var title: String
        var hasChanged: Bool { normalizedTitle(title) != original }
    }

    @ObservedObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]
    @State private var pattern = ""

    init(desk: Desk, memos: [Memo]) {
        self.desk = desk
        _rows = State(initialValue: memos.map { memo in
            let override = desk.titles[memo.id] ?? ""
            let title = override.isEmpty ? memo.displayTitle : override
            return Row(id: memo.id, original: title, title: title)
        })
    }

    private var changed: [Row] { rows.filter(\.hasChanged) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("批量改标题").font(.system(size: 26, weight: .semibold, design: .serif))
                Text("修改所选的 \(rows.count) 篇文章。应用后可回到列表继续核对。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.padding(22)
            Rectangle().fill(Ink.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    TextField("例如：笔记 {序号} · {原标题}", text: $pattern).textFieldStyle(.roundedBorder)
                    Button("套用到下方") {
                        for index in rows.indices {
                            rows[index].title = TitlePattern.render(pattern, original: rows[index].original, number: index + 1)
                        }
                    }.buttonStyle(PaperButton(emphasis: false))
                    .disabled(pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("可以输入统一标题，也可以用 {原标题} 和 {序号}。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 22).padding(.vertical, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach($rows) { $row in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.original).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            TextField("新标题", text: $row.title).textFieldStyle(.roundedBorder)
                                .accessibilityLabel("新标题：" + row.original)
                        }
                        .padding(10)
                        .background(Ink.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line) }
                    }
                }.padding(.horizontal, 22).padding(.bottom, 12)
            }
            Rectangle().fill(Ink.line).frame(height: 1)
            HStack(spacing: 10) {
                Text("已修改 \(changed.count) 条").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }.buttonStyle(PaperButton(emphasis: false)).keyboardShortcut(.cancelAction)
                Button("应用标题") {
                    for row in changed { desk.setTitle(row.title, for: row.id) }
                    desk.notice = "已更新 \(changed.count) 条标题。"
                    dismiss()
                }.buttonStyle(PaperButton(emphasis: true)).disabled(changed.isEmpty)
            }.padding(.horizontal, 22).padding(.vertical, 13)
        }.frame(width: 540, height: 495).background(Ink.canvas)
    }
}

struct AITitleReview: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case suggested = "建议更改", all = "全部标题"
        var id: Self { self }
    }
    @ObservedObject var desk: Desk
    @State private var filter: Filter = .suggested
    @State private var selection: Set<String> = []

    private var visible: [AITitleProposal] {
        filter == .all ? desk.aiReview : desk.aiReview.filter(\.recommendsChange)
    }
    private var pending: Set<String> { Set(visible.filter { $0.status == .pending }.map(\.id)) }
    private var selected: Set<String> { selection.intersection(pending) }
    private var applied: Int { desk.aiReview.count { $0.status == .applied } }
    private var allSelected: Bool { !pending.isEmpty && pending.isSubset(of: selection) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("审阅 AI 标题").font(.system(size: 27, weight: .semibold, design: .serif))
                HStack(spacing: 14) {
                    Text("只在你确认后替换标题。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    Spacer()
                    Picker("查看范围", selection: $filter) {
                        ForEach(Filter.allCases) { mode in Text(mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                }
            }.padding(23)
            Divider()
            if visible.isEmpty {
                if desk.aiReview.isEmpty {
                    ContentUnavailableView("暂无待审阅的标题", systemImage: "sparkles")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("没有建议更改的标题", systemImage: "checkmark.circle",
                                           description: Text("切换到「全部标题」查看所有候选。"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                HStack(spacing: 15) {
                    Toggle(isOn: Binding(get: { allSelected }, set: { on in
                        if on { selection.formUnion(pending) } else { selection.subtract(pending) }
                    })) { Text("全选待审阅") }
                        .labelsHidden().toggleStyle(LargeMemoCheckbox()).disabled(pending.isEmpty || desk.working)
                        .accessibilityLabel("全选待审阅标题")
                    Text("原标题").frame(maxWidth: .infinity, alignment: .leading)
                    Text("新标题").frame(maxWidth: .infinity, alignment: .leading)
                    Text("应用").frame(width: 55, alignment: .center)
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 22).padding(.vertical, 9)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visible) { proposal in row(proposal) }
                    }.padding(.horizontal, 15).padding(.bottom, 16)
                }
            }
            Divider()
            HStack(spacing: 12) {
                Text("待审阅 \(pending.count) 条 · 已应用 \(applied) 条")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button {
                    desk.applyAITitles(selected)
                    selection = selection.intersection(pending)
                } label: {
                    Label("应用所选（\(selected.count)）", systemImage: "checkmark")
                }
                .buttonStyle(PaperButton(emphasis: true)).disabled(selected.isEmpty || desk.working)
            }.padding(.horizontal, 22).padding(.vertical, 12)
        }
        .frame(minWidth: 620, minHeight: 385)
        .background(Ink.canvas)
        .onChange(of: pending) { _, available in selection.formIntersection(available) }
        .onChange(of: desk.aiReviewCycle) { _, _ in filter = .suggested; selection.removeAll() }
    }

    private func row(_ proposal: AITitleProposal) -> some View {
        HStack(spacing: 15) {
            Toggle(isOn: Binding(get: { selection.contains(proposal.id) }, set: { on in
                if on { selection.insert(proposal.id) } else { selection.remove(proposal.id) }
            })) { Text("选择标题") }
                .labelsHidden().toggleStyle(LargeMemoCheckbox())
                .accessibilityLabel("选择标题：" + proposal.original)
                .disabled(proposal.status != .pending || desk.working)
                .opacity(proposal.status == .pending ? 1 : 0)
            Text(proposal.original).foregroundStyle(.secondary)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Text(proposal.suggested).fontWeight(.semibold)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                switch proposal.status {
                case .pending:
                    Button {
                        desk.applyAITitles([proposal.id])
                        selection.remove(proposal.id)
                    } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .background(Ink.green.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
                    }.buttonStyle(.plain).foregroundStyle(Ink.green)
                        .help("应用此标题").accessibilityLabel("应用标题：" + proposal.suggested)
                        .disabled(desk.working)
                case .applied:
                    Label("已应用", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10)).foregroundStyle(Ink.green)
                case .conflict:
                    Text("原标题已改").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.frame(width: 55)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 7).padding(.vertical, 9)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Ink.line) }
    }
}

struct MemoRow: View {
    let memo: Memo
    @ObservedObject var desk: Desk
    @FocusState private var titleFocused: Bool
    @State private var editing = false
    @State private var draftTitle = ""
    @State private var editingPath = false

    private var expanded: Bool { desk.expanded.contains(memo.id) }
    private var wasImported: Bool { desk.imported.contains(memo.id) }
    private var overrideTitle: String { desk.titles[memo.id] ?? "" }
    private var pathKey: String { desk.route(memo) }
    private var canEditPath: Bool { !memo.tags.isEmpty }

    private var bodyPreview: String {
        var lines: [String] = []
        var remaining = 260
        for block in memo.blocks where !block.text.isEmpty {
            let snippet = String(block.text.prefix(remaining))
            lines += snippet.split(whereSeparator: \.isNewline).prefix(2 - lines.count).map(String.init)
            remaining -= snippet.count
            if remaining <= 0 || lines.count >= 2 { break }
        }
        if lines.isEmpty { return memo.attachments.isEmpty ? "无文字正文" : "此条只有附件" }
        return lines.joined(separator: "\n")
    }

    private func saveTitle() {
        desk.setTitle(draftTitle, for: memo.id)
        editing = false
    }

    private var previewTitle: String { overrideTitle.isEmpty ? memo.displayTitle : overrideTitle }

    private var titleRow: some View {
        HStack(spacing: 9) {
            if editing {
                TextField("备忘录标题", text: $draftTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .textFieldStyle(.roundedBorder)
                    .focused($titleFocused)
                    .onChange(of: draftTitle) { _, value in
                        let clean = normalizedTitle(value, trimming: false)
                        if clean != value { draftTitle = clean }
                    }
                    .onSubmit(saveTitle)
                    .onExitCommand { editing = false }
                    .task { titleFocused = true }
                Button(action: saveTitle) {
                    Image(systemName: "checkmark").frame(width: 25, height: 24)
                }.buttonStyle(.plain).foregroundStyle(Ink.green)
                    .help("保存标题（Return）").accessibilityLabel("保存标题")
            } else {
                Text(previewTitle)
                    .font(.system(size: 15, weight: .semibold)).lineLimit(expanded ? 2 : 1)
                    .accessibilityLabel("标题预览：" + previewTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    draftTitle = previewTitle
                    editing = true
                } label: {
                    Image(systemName: "pencil").frame(width: 25, height: 24)
                }.buttonStyle(.plain).foregroundStyle(Ink.green)
                    .help("重命名").accessibilityLabel("重命名")
                    .disabled(desk.importing)
            }
        }.frame(minHeight: 25)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 11) {
                Toggle(isOn: Binding(get: { desk.checked.contains(memo.id) }, set: {
                    if $0 { desk.checked.insert(memo.id) } else { desk.checked.remove(memo.id) }
                })) { EmptyView() }
                .labelsHidden().toggleStyle(LargeMemoCheckbox())
                .accessibilityLabel("选择 " + memo.displayTitle)
                .disabled(desk.importing)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if expanded { desk.expanded.remove(memo.id) } else { desk.expanded.insert(memo.id) }
                    }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).frame(width: 16, height: 23)
                        .foregroundStyle(Ink.green).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(expanded ? "收起正文" : "展开正文")

                VStack(alignment: .leading, spacing: 6) {
                    titleRow
                    Text(bodyPreview)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .lineSpacing(2).lineLimit(2, reservesSpace: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 9) {
                        Text(memo.time).monospacedDigit().lineLimit(1)
                        if wasImported {
                            Label("已导入", systemImage: "checkmark.circle.fill")
                                .fontWeight(.semibold).foregroundStyle(.secondary)
                        }
                        if !memo.attachments.isEmpty { Label("\(memo.attachments.count)", systemImage: "paperclip").fixedSize() }
                        if !memo.missing.isEmpty { Label("缺少 \(memo.missing.count) 个附件", systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "folder").foregroundStyle(Ink.green)
                        Text(desk.destination(memo).label).lineLimit(2)
                        if desk.choices(memo).count > 1 {
                            Picker("标签路径", selection: Binding(get: { desk.route(memo) }, set: { desk.routes[memo.id] = $0 })) {
                                ForEach(desk.choices(memo), id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().fixedSize().controlSize(.small).disabled(desk.importing)
                        }
                    }.font(.system(size: 11)).foregroundStyle(.secondary)
                    if let result = desk.results[memo.id] {
                        Label(result.message, systemImage: result.kind == .failed ? "exclamationmark.circle" : "checkmark.circle")
                            .font(.caption).foregroundStyle(result.kind == .failed ? Color.red : Ink.green)
                            .textSelection(.enabled)
                    }
                    if let error = desk.aiErrors[memo.id] {
                        Label(error, systemImage: "sparkles").font(.caption).foregroundStyle(.orange)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 14).padding(.vertical, 12)
            if expanded {
                Rectangle().fill(Ink.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        if !memo.tags.isEmpty {
                            Text(memo.tags.map { "#" + $0 }.joined(separator: "  ")).font(.caption).foregroundStyle(Ink.green)
                        }
                        Spacer()
                        if canEditPath {
                            Button(editingPath ? "完成" : "改目标路径") { editingPath.toggle() }
                                .buttonStyle(.borderless).controlSize(.small).disabled(desk.importing)
                        }
                    }
                    if editingPath && canEditPath {
                        VStack(alignment: .leading, spacing: 5) {
                            TextField("子文件夹路径，用 / 分层", text: Binding(
                                get: { desk.pathOverrides[pathKey] ?? pathKey },
                                set: { desk.pathOverrides[pathKey] = $0 }
                            )).textFieldStyle(.roundedBorder)
                            Text("会应用到使用此标签路径的文章。").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !memo.text.isEmpty {
                        Text(memo.text).font(.system(size: 13)).lineSpacing(4)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !memo.attachments.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125, maximum: 190), spacing: 11)], alignment: .leading, spacing: 10) {
                            ForEach(memo.attachments, id: \.self) { path in AttachmentPreview(path: path) }
                        }
                    }
                    ForEach(memo.missing, id: \.self) { path in
                        Label(path, systemImage: "photo.badge.exclamationmark").font(.caption).foregroundStyle(.orange).textSelection(.enabled)
                    }
                }.padding(.vertical, 15).padding(.horizontal, 29)
            }
        }
        .foregroundStyle(wasImported ? Color.secondary : Color.primary)
        .background(wasImported ? Ink.importedCard : Ink.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.line) }
    }
}

struct AttachmentPreview: View {
    let path: URL
    @State private var image: NSImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Ink.sidebar)
                if let image { Image(nsImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8)) }
                else { Image(systemName: "paperclip").foregroundStyle(Ink.green) }
            }.frame(height: 96)
        }
        .help(path.lastPathComponent)
        .task(id: path) { image = Self.thumbnail(path) }
    }

    private static func thumbnail(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 380
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

struct Preferences: View {
    @ObservedObject var desk: Desk
    @State private var config = AIConfig()
    @State private var enabled = false
    @State private var testing = false
    @State private var feedback = ""
    @State private var success = false

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.system(size: 19)).foregroundStyle(Ink.green)
                    .frame(width: 43, height: 43).background(Ink.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI 标题").font(.system(size: 23, weight: .semibold, design: .serif))
                    Text("只为你选中的文章生成可编辑的标题。").foregroundStyle(.secondary).font(.system(size: 12))
                }
                Spacer()
                Toggle("启用 AI", isOn: $enabled).toggleStyle(.switch).controlSize(.small)
            }
            Rectangle().fill(Ink.line).frame(height: 1)
            Grid(alignment: .leading, horizontalSpacing: 13, verticalSpacing: 12) {
                GridRow {
                    Text("接口类型").gridColumnAlignment(.trailing)
                    Picker("接口类型", selection: $config.format) {
                        ForEach(AIProtocol.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden()
                }
                GridRow {
                    Text("Base URL")
                    TextField(config.format.suggestedURL, text: $config.base).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("模型名")
                    TextField("服务商提供的模型 ID", text: $config.model).textFieldStyle(.roundedBorder)
                }
                GridRow {
                    Text("API Key")
                    SecureField("输入 API Key", text: $config.key).textFieldStyle(.roundedBorder)
                }
            }.font(.system(size: 13))
            Text("密钥保存在仅当前用户可访问的本地文件中。测试只发送内置示例；生成标题时会发送正文文字。")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !feedback.isEmpty {
                Label(feedback, systemImage: success ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(success ? Ink.green : .orange).font(.system(size: 12))
            }
            HStack {
                if testing { ProgressView().controlSize(.small) }
                Spacer()
                Button("测试连接") { test() }.buttonStyle(PaperButton(emphasis: false)).disabled(testing || !config.isReady)
                Button("保存设置") { save() }.buttonStyle(PaperButton(emphasis: true))
            }
        }.padding(25).frame(width: 500).background(Ink.canvas).tint(Ink.green)
            .onAppear {
                config = desk.ai
                enabled = desk.aiEnabled
                do { try desk.loadKeyIfNeeded(); config = desk.ai }
                catch { success = false; feedback = error.localizedDescription }
            }
    }

    private func test() {
        testing = true
        feedback = ""
        let submitted = config
        Task {
            defer { testing = false }
            do {
                try await TitleAI.test(submitted)
                guard submitted == config else { return }
                success = true
                feedback = "连接成功。模型已返回测试标题。"
            } catch {
                guard submitted == config else { return }
                success = false
                feedback = error.localizedDescription
            }
        }
    }

    private func save() {
        do {
            try desk.saveAI(config, enabled: enabled)
            success = true
            feedback = "设置已保存。下次打开会自动载入。"
        } catch {
            success = false
            feedback = error.localizedDescription
        }
    }
}

final class MigratorAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.applicationIconImage = AppName.icon
    }
}

@main
struct AppleNotesMigratorApp: App {
    @NSApplicationDelegateAdaptor(MigratorAppDelegate.self) private var appDelegate
    @StateObject private var desk = Desk()

    var body: some Scene {
        Window(AppName.display, id: "main") {
            DeskView(desk: desk)
                .onOpenURL { desk.load($0) }
        }
        .defaultSize(width: 1030, height: 720)
        Window("审阅 AI 标题", id: "ai-title-review") {
            AITitleReview(desk: desk)
        }.defaultSize(width: 810, height: 520)
        Settings { Preferences(desk: desk) }
    }
}
