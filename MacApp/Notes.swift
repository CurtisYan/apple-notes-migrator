import Foundation
import CryptoKit

enum Layout: String, CaseIterable, Identifiable {
    case grouped = "集中到一个根文件夹", topLevel = "按标签创建顶层文件夹"
    var id: Self { self }
}

enum UntaggedPlacement: String, CaseIterable, Identifiable {
    case folder = "放入「未分类」", direct = "直接保存"
    var id: Self { self }
}

struct Destination: Hashable, Sendable {
    let account: String
    let components: [String]
    var label: String {
        if components.isEmpty { return account.isEmpty ? "账户默认备忘录文件夹" : "\(account) / 默认备忘录文件夹" }
        return components.joined(separator: "  /  ")
    }

    static func resolve(account: String, layout: Layout, root: String, tagPath: String,
                        isUntagged: Bool, untaggedPlacement: UntaggedPlacement) -> Self {
        let rootComponents = layout == .grouped ? [root.trimmingCharacters(in: .whitespacesAndNewlines)] : []
        let children = isUntagged && untaggedPlacement == .direct ? [] : tagPath.split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Self(account: account.trimmingCharacters(in: .whitespacesAndNewlines),
                    components: rootComponents + children)
    }
}

struct ImportItem: Sendable {
    let memo: Memo
    let title: String
    let destination: Destination
    var allowDuplicate = false
}

struct ImportResult: Sendable {
    enum Kind: Sendable { case imported, skipped, failed }
    let id: String
    let kind: Kind
    let message: String
}

actor NotesWriter {
    private struct Receipt: Codable {
        let id: String
        var phase: String
        var memoID: String?
    }
    private let storage: URL
    private let execute: @Sendable (String, [String]) throws -> String
    private var busy = false
    init(storage: URL? = nil, execute: @escaping @Sendable (String, [String]) throws -> String = { code, args in
        try NotesWriter.script(code, args)
    }) {
        self.storage = storage ?? URL.applicationSupportDirectory.appendingPathComponent("Flomo to Notes", isDirectory: true)
        self.execute = execute
    }

    private var receiptsFile: URL { storage.appendingPathComponent("imports.json") }

    private func loadReceipts() throws -> [String: Receipt] {
        guard FileManager.default.fileExists(atPath: receiptsFile.path) else { return [:] }
        return try JSONDecoder().decode([String: Receipt].self, from: Data(contentsOf: receiptsFile))
    }

    private static func receiptKey(folderID: String, memoID: String) -> String {
        SHA256.hash(data: Data((folderID + "\u{0}" + memoID).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    func history(for memoIDs: [String: Destination], includeLegacy: Bool = true) throws -> Set<String> {
        var receipts = try loadReceipts()
        var seen = Set(receipts.values.compactMap { $0.phase == "complete" ? $0.memoID : nil })
            .intersection(Set(memoIDs.keys))
        guard includeLegacy else { return seen }
        var unresolved = Set(receipts.values.filter { $0.phase == "complete" && $0.memoID == nil }.map(\.id))
        guard !unresolved.isEmpty else { return seen }
        var folders: [Destination: String] = [:]
        var changed = false
        for (memoID, destination) in memoIDs where !seen.contains(memoID) && !unresolved.isEmpty {
            let folderID: String
            if let cached = folders[destination] { folderID = cached }
            else {
                folderID = try execute(Self.folderScript, [destination.account, "lookup"] + destination.components)
                folders[destination] = folderID
            }
            if folderID.isEmpty { continue }
            let key = Self.receiptKey(folderID: folderID, memoID: memoID)
            if var old = receipts[key], old.phase == "complete" {
                old.memoID = memoID
                receipts[key] = old
                unresolved.remove(old.id)
                seen.insert(memoID)
                changed = true
            }
        }
        if changed { try JSONEncoder().encode(receipts).write(to: receiptsFile, options: .atomic) }
        return seen
    }

    func run(_ items: [ImportItem], update: @Sendable (ImportResult) async -> Void) async {
        guard !busy else {
            for item in items { await update(.init(id: item.memo.id, kind: .failed, message: "另一批导入正在运行。")) }
            return
        }
        busy = true
        defer { busy = false }
        for item in items {
            do {
                let skipped = try write(item)
                await update(.init(id: item.memo.id, kind: skipped ? .skipped : .imported,
                                   message: skipped ? "已导入 · 跳过" : "导入完成"))
            } catch {
                await update(.init(id: item.memo.id, kind: .failed, message: error.localizedDescription))
            }
        }
    }

    func write(_ item: ImportItem) throws -> Bool {
        let memo = item.memo
        guard memo.missing.isEmpty else { throw AppFailure("缺少 \(memo.missing.count) 个附件，请重新导出后重试。") }
        let entries = item.destination.components
        guard entries.count <= 30, entries.allSatisfy({
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 180 && !$0.contains("\n")
        }) else { throw AppFailure("目标文件夹名称或层级无效。") }
        let names = memo.attachments.map { $0.lastPathComponent.lowercased() }
        guard Set(names).count == names.count else { throw AppFailure("这条笔记有不同文件使用同一个附件名称。") }
        for path in memo.attachments {
            let size = try path.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard size.isRegularFile == true, let bytes = size.fileSize, bytes > 0, bytes <= 64 * 1024 * 1024 else {
                throw AppFailure("附件为空或超过 64 MB：\(path.lastPathComponent)")
            }
        }
        let manager = FileManager.default
        try manager.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let workspace = manager.temporaryDirectory.appendingPathComponent("flomo-write-\(UUID().uuidString)")
        try manager.createDirectory(at: workspace, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: workspace) }
        var receipts = try loadReceipts()
        if !item.allowDuplicate && receipts.values.contains(where: { $0.phase == "complete" && $0.memoID == memo.id }) {
            return true
        }
        let folderID = try execute(Self.folderScript, [item.destination.account, "create"] + entries)
        let baseKey = Self.receiptKey(folderID: folderID, memoID: memo.id)
        let key = item.allowDuplicate && receipts[baseKey]?.phase == "complete" ? baseKey + "-repeat" : baseKey
        func save(_ receipt: Receipt) throws {
            receipts[key] = receipt
            try JSONEncoder().encode(receipts).write(to: receiptsFile, options: .atomic)
        }
        // Notes truncates long display titles. The marker must round-trip exactly.
        let marker = key == baseKey ? "flomo-pending-" + baseKey : "flomo-repeat-" + baseKey.prefix(48)
        var receipt = receipts[key]
        if var existing = receipt {
            if existing.phase == "complete" {
                if !item.allowDuplicate {
                    existing.memoID = memo.id
                    try save(existing)
                    return true
                }
                receipt = nil
            } else {
                let actual = try execute(Self.existsScript, [existing.id, folderID])
                if actual == "false" { receipt = nil }
            }
        }
        if receipt == nil {
            let id = try execute(Self.createScript, [folderID, marker])
            let created = Receipt(id: id, phase: "created", memoID: memo.id)
            try save(created)
            receipt = created
        }
        guard var current = receipt else { throw AppFailure("无法确认新笔记。") }
        let rendered = memo.body(title: item.title)
        let expectedText = try Self.bodyText(rendered)
        let observed = try readBody(Self.readBodyScript, [current.id])
        let observedText = try Self.bodyText(observed)
        let staged = current.phase == "created" && observedText == marker
        guard staged || observedText == expectedText else {
            throw AppFailure("待恢复的笔记正文与导入内容不一致。")
        }
        if current.phase == "created" {
            let body = workspace.appendingPathComponent("memo.html")
            let previous = workspace.appendingPathComponent("previous.html")
            if staged {
                try rendered.write(to: body, atomically: true, encoding: .utf8)
                try observed.write(to: previous, atomically: true, encoding: .utf8)
            }
            let explicit = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let expected = explicit.isEmpty ? (memo.expectedTitle ?? "") : explicit
            let actual = try readBody(Self.bodyScript, [current.id, body.path, expected, staged ? previous.path : ""])
            guard try Self.bodyText(actual) == expectedText else {
                throw AppFailure("写入后回读的笔记正文与导入内容不一致。")
            }
            current.phase = "body"
            try save(current)
        }
        for path in memo.attachments {
            let id = try execute(Self.attachScript, [current.id, path.path, path.lastPathComponent])
            let saved = workspace.appendingPathComponent("verify-\(UUID().uuidString)")
            _ = try execute(Self.saveScript, [current.id, id, saved.path])
            guard try Self.digest(saved) == Self.digest(path) else {
                throw AppFailure("附件内容核对失败：\(path.lastPathComponent)")
            }
            try manager.removeItem(at: saved)
        }
        let count = try execute(Self.countScript, [current.id])
        guard Int(count) == memo.attachments.count else { throw AppFailure("写入后附件数量不一致。") }
        guard try Self.bodyText(readBody(Self.readBodyScript, [current.id])) == expectedText else {
            throw AppFailure("写入后回读的笔记正文与导入内容不一致。")
        }
        current.phase = "complete"
        current.memoID = memo.id
        try save(current)
        return false
    }

    private func readBody(_ code: String, _ args: [String]) throws -> String {
        // The framing keeps the HTML's outer whitespace intact through script's stdout trimming.
        let result = try execute(code, args)
        guard result.count >= 2, result.first == "|", result.last == "|" else {
            throw AppFailure("无法回读笔记正文。")
        }
        return String(result.dropFirst().dropLast())
    }

    private static func bodyText(_ markup: String) throws -> String {
        guard !markup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        let document = try XMLDocument(xmlString: markup, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let ignored = ["head", "script", "style", "img", "object", "audio", "video", "source", "iframe", "svg"]
        func collect(_ node: XMLNode, into text: inout String) {
            if node.kind == .text {
                text.append(node.stringValue ?? "")
            } else if node.kind == .element && !ignored.contains(node.localName ?? "") {
                for child in node.children ?? [] { collect(child, into: &text) }
            }
        }
        guard let root = document.rootElement() else { throw AppFailure("无法解析笔记正文 HTML。") }
        var text = ""
        collect(root, into: &text)
        return text.filter { !$0.isWhitespace }
    }

    private static func digest(_ url: URL) throws -> SHA256.Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 256 * 1024), !data.isEmpty { hash.update(data: data) }
        return hash.finalize()
    }

    @discardableResult static func script(_ code: String, _ args: [String], helpers: String = "") throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "on run argv\nwith timeout of 45 seconds\n" + code + "\nend timeout\nend run\n" + helpers, "--"] + args
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let response = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus != 0 {
            if response.contains("-1743") { throw AppFailure("请在系统设置 → 隐私与安全性 → 自动化中允许本 App 控制备忘录。") }
            if response.contains("-1712") { throw AppFailure("备忘录响应超时。确认笔记是否写入后可以重试。") }
            throw AppFailure(response.isEmpty ? "备忘录未完成操作。" : response)
        }
        return response
    }

    private static let folderScript = """
    set accountName to item 1 of argv
    set createFolders to item 2 of argv is "create"
    tell application "Notes"
      if accountName is "" then
        set targetAccount to default account
      else
        set targetAccount to account accountName
      end if
      if (count argv) is 2 then return id of default folder of targetAccount
      set componentName to item 3 of argv
      set matches to every folder of targetAccount whose name is componentName
      set topMatches to {}
      repeat with f in matches
        if class of container of f is account then set end of topMatches to contents of f
      end repeat
      if (count topMatches) > 1 then error "账户下有多个同名文件夹，请重命名后再导入。"
      if (count topMatches) is 0 then
        if not createFolders then return ""
        set targetFolder to make new folder at targetAccount with properties {name:componentName}
      else
        set targetFolder to item 1 of topMatches
      end if
      repeat with i from 4 to count argv
        set componentName to item i of argv
        set matches to every folder of targetFolder whose name is componentName
        if (count matches) > 1 then error "有多个同名子文件夹，请重命名后再导入。"
        if (count matches) is 0 then
          if not createFolders then return ""
          set targetFolder to make new folder at targetFolder with properties {name:componentName}
        else
          set targetFolder to item 1 of matches
        end if
      end repeat
      return id of targetFolder
    end tell
    """
    private static let existsScript = """
    tell application "Notes"
      set targetFolder to folder id (item 2 of argv)
      set knownID to item 1 of argv
      return (count of (every note of targetFolder whose id is knownID)) is 1
    end tell
    """
    private static let createScript = """
    tell application "Notes"
      set targetFolder to folder id (item 1 of argv)
      set markerText to item 2 of argv
      set matches to every note of targetFolder whose name is markerText
      if (count matches) > 1 then error "发现重复的待导入笔记。"
      if (count matches) is 1 then return id of item 1 of matches
      set newNote to make new note at targetFolder with properties {body:"<p>" & markerText & "</p>"}
      return id of newNote
    end tell
    """
    private static let readBodyScript = """
    tell application "Notes" to return "|" & (body of note id (item 1 of argv)) & "|"
    """
    private static let bodyScript = """
    set expected to item 3 of argv
    set previousPath to item 4 of argv
    tell application "Notes"
      set n to note id (item 1 of argv)
      if previousPath is not "" then
        set previousBody to read (POSIX file previousPath) as «class utf8»
        set rendered to read (POSIX file (item 2 of argv)) as «class utf8»
        considering case
          if (body of n) is not previousBody then error "备忘录正文在写入前发生变更。"
        end considering
        if (count of attachments of n) is not 0 then error "待导入的笔记已有附件。"
        set body of n to rendered
      end if
      if expected is not "" and (name of n) is not expected then
        error "写入后未能核对笔记标题。"
      end if
      return "|" & (body of n) & "|"
    end tell
    """
    private static let attachScript = """
    tell application "Notes"
      set n to note id (item 1 of argv)
      set fileName to item 3 of argv
      set existing to every attachment of n whose name is fileName
      if (count existing) > 0 then
        set attachmentID to id of item 1 of existing
      else
        set a to make new attachment at n with data (POSIX file (item 2 of argv))
        set attachmentID to id of a
      end if
      set hits to {}
      set allIDs to id of every attachment of n
      repeat with i from 1 to count of allIDs
        if item i of allIDs is attachmentID then set end of hits to i
      end repeat
      repeat with j from (count of hits) to 2 by -1
        delete attachment (item j of hits) of n
      end repeat
      return attachmentID
    end tell
    """
    private static let saveScript = """
    tell application "Notes"
      set n to note id (item 1 of argv)
      set a to first attachment of n whose id is (item 2 of argv)
      save a in (POSIX file (item 3 of argv))
    end tell
    """
    private static let countScript = """
    tell application "Notes" to return count of attachments of note id (item 1 of argv)
    """
}
