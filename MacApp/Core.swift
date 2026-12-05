import Foundation
import CryptoKit

struct AppFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct Memo: Identifiable, Sendable {
    let id: String
    let time: String
    let tags: [String]
    let blocks: [Block]
    let attachments: [URL]
    let missing: [String]
    struct Block: Sendable {
        let text: String
        let html: String
        let shortParagraph: Bool
    }
    var text: String { blocks.map(\.text).joined(separator: "\n\n") }
    var displayTitle: String {
        guard let first = blocks.first(where: { !$0.text.isEmpty }) else { return "图片笔记" }
        return String(first.text.prefix(64))
    }
    func body(title: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var html = ""
        if !title.isEmpty && title != blocks.first?.text { html += "<h1>\(escapeHTML(title))</h1>" }
        for (index, block) in blocks.enumerated() {
            if index == 0 && block.shortParagraph &&
                ((!title.isEmpty && title == block.text) || (title.isEmpty && !block.text.isEmpty && block.text.count <= 70)) {
                html += wrapBlock(block.html, tag: "h1")
            } else if index > 0 && index + 1 < blocks.count && block.shortParagraph &&
                        block.text.hasPrefix("#") && tags.contains(String(block.text.dropFirst())) {
                html += wrapBlock(block.html, tag: "h2")
            } else { html += block.html }
        }
        return html
    }
    var expectedTitle: String? {
        guard let first = blocks.first, first.shortParagraph, !first.text.isEmpty, first.text.count <= 70 else { return nil }
        return first.text
    }
}

func escapeHTML(_ string: String) -> String {
    string.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

private func wrapBlock(_ html: String, tag: String) -> String {
    guard let start = html.firstIndex(of: ">"), let end = html.range(of: "</", options: .backwards),
          start < end.lowerBound else { return "<\(tag)>\(html)</\(tag)>" }
    return "<\(tag)>\(html[html.index(after: start)..<end.lowerBound])</\(tag)>"
}

private func sha(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

final class ImportSource: @unchecked Sendable {
    let name: String
    let memos: [Memo]
    private let temporary: URL?
    init(name: String, memos: [Memo], temporary: URL?) {
        self.name = name
        self.memos = memos
        self.temporary = temporary
    }
    deinit {
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }
}

enum ExportReader {
    static func read(_ url: URL) throws -> ImportSource {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        var temporary: URL?
        do {
            let candidate: URL
            if url.pathExtension.lowercased() == "zip", !directory {
                let target = manager.temporaryDirectory.appendingPathComponent("flomo-\(UUID().uuidString)", isDirectory: true)
                temporary = target
                try manager.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                try unpack(url, into: target)
                candidate = try findHTML(in: target)
            } else if directory { candidate = try findHTML(in: url) }
            else if ["html", "htm"].contains(url.pathExtension.lowercased()) { candidate = url }
            else { throw AppFailure("请选择 flomo 的 ZIP、导出文件夹或 HTML。") }
            let memos = try parse(candidate)
            return ImportSource(name: url.lastPathComponent, memos: memos, temporary: temporary)
        } catch {
            if let temporary { try? manager.removeItem(at: temporary) }
            throw error
        }
    }

    static func findHTML(in directory: URL) throws -> URL {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let files = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
        ) else { throw AppFailure("无法读取导出文件夹。") }
        var found: [URL] = []
        for case let url as URL in files {
            if url.lastPathComponent == "__MACOSX" || url.lastPathComponent == "file" { files.skipDescendants(); continue }
            guard ["html", "htm"].contains(url.pathExtension.lowercased()),
                  let info = try? url.resourceValues(forKeys: keys),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  data.range(of: Data("class=\"memo\"".utf8)) != nil ||
                  data.range(of: Data("data-tags".utf8)) != nil else { continue }
            found.append(url)
        }
        guard found.count == 1, let file = found.first else {
            throw AppFailure(found.isEmpty ? "没有找到包含 MEMO 的 flomo 导出 HTML。" : "找到多份导出 HTML，请单独选择要导入的 HTML。")
        }
        return file
    }

    static func parse(_ url: URL) throws -> [Memo] {
        let root = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let document = try XMLDocument(data: data, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever])
        let classTest = "contains(concat(' ', normalize-space(@class), ' '), ' %@ ')"
        let nodes = try document.nodes(forXPath: "//*[" + String(format: classTest, "memo") + "]")
        var memos: [Memo] = []
        var occurrences: [String: Int] = [:]
        for case let node as XMLElement in nodes {
            guard let content = try node.nodes(forXPath: ".//*[" + String(format: classTest, "content") + "]").first,
                  let time = try node.nodes(forXPath: ".//*[" + String(format: classTest, "time") + "]").first?.stringValue
            else { throw AppFailure("有一条 MEMO 缺少正文或时间。") }
            let tagData = Data((node.attribute(forName: "data-tags")?.stringValue ?? "[]").utf8)
            let tags = try JSONDecoder().decode([String].self, from: tagData)
            var attachments: [URL] = []
            var missing: [String] = []
            var imageKeys: [String] = []
            for case let item as XMLElement in try node.nodes(forXPath: ".//img[@src] | .//audio[@src] | .//audio/source[@src]") {
                guard let source = item.attribute(forName: "src")?.stringValue, !source.isEmpty else { continue }
                if imageKeys.contains(source) { continue }
                imageKeys.append(source)
                if let path = LocalAttachment.resolve(source, root: root) {
                    if !attachments.contains(path) { attachments.append(path) }
                } else { missing.append(source) }
            }
            let blocks = (content.children ?? []).compactMap { child -> Memo.Block? in
                let text = visibleText(child).trimmingCharacters(in: .whitespacesAndNewlines)
                if child.kind != .element && text.isEmpty { return nil }
                let single = !text.contains("\n") && (["p", "div"].contains(child.name ?? "")) &&
                    ((try? child.nodes(forXPath: ".//br | .//p | .//div | .//ul | .//ol").isEmpty) ?? false)
                return Memo.Block(text: text, html: sanitize(child), shortParagraph: single)
            }
            let signature = [time, blocks.map(\.html).joined(), tags.joined(separator: "/"), imageKeys.joined(separator: "\n")]
                .joined(separator: "\u{0}")
            let baseID = sha(Data(signature.utf8))
            let count = occurrences[baseID, default: 0]
            occurrences[baseID] = count + 1
            let id = count == 0 ? baseID : "\(baseID)-\(count)"
            memos.append(Memo(id: id, time: time.trimmingCharacters(in: .whitespacesAndNewlines), tags: tags,
                              blocks: blocks, attachments: attachments, missing: missing))
        }
        guard !memos.isEmpty else { throw AppFailure("导出文件中没有 MEMO。") }
        return memos
    }

    private static func visibleText(_ node: XMLNode) -> String {
        if node.kind == .text { return node.stringValue ?? "" }
        guard node.kind == .element else { return "" }
        let tag = node.name?.lowercased() ?? ""
        if ["script", "style", "img", "source", "audio"].contains(tag) { return "" }
        if tag == "br" { return "\n" }
        let children = (node.children ?? []).map(visibleText).joined()
        if tag == "li" { return "• " + children.trimmingCharacters(in: .whitespacesAndNewlines) + "\n" }
        if tag == "p" || tag == "div" { return children + "\n" }
        return children
    }

    private static func sanitize(_ node: XMLNode) -> String {
        if node.kind == .text { return escapeHTML(node.stringValue ?? "") }
        guard node.kind == .element else { return "" }
        let tag = node.name?.lowercased() ?? ""
        if ["script", "style", "img", "source", "audio", "iframe", "object", "svg"].contains(tag) { return "" }
        var content = (node.children ?? []).map(sanitize).joined()
        if tag == "br" { return "<br>" }
        if tag == "mark" { return "<span style=\"background-color:#ffff00\">\(content)</span>" }
        if tag == "span", let element = node as? XMLElement {
            let style = element.attribute(forName: "style")?.stringValue?.lowercased() ?? ""
            if style.contains("background-color") { return "<span style=\"background-color:#ffff00\">\(content)</span>" }
        }
        if tag == "li" {
            let kids = (node.children ?? []).filter { $0.kind == .element || !($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if kids.count == 1 && kids[0].name == "p" {
                content = (kids[0].children ?? []).map(sanitize).joined()
            }
        }
        guard ["p","div","strong","b","em","i","u","s","ul","ol","li","blockquote","pre","code","a","h1","h2","h3"].contains(tag) else { return content }
        if tag == "p" && content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { content = "<br>" }
        if tag == "a", let element = node as? XMLElement,
           let href = element.attribute(forName: "href")?.stringValue, let scheme = URL(string: href)?.scheme?.lowercased(),
           ["https", "http", "mailto"].contains(scheme) {
            return "<a href=\"\(escapeHTML(href))\">\(content)</a>"
        }
        return "<\(tag)>\(content)</\(tag)>"
    }

    private static func unpack(_ url: URL, into root: URL) throws {
        guard let archive = archive_read_new() else { throw AppFailure("无法打开 ZIP。") }
        defer { _ = archive_read_free(archive) }
        func errorText() -> String { archive_error_string(archive).map { String(cString: $0) } ?? "ZIP 内容无法读取" }
        _ = archive_read_support_filter_none(archive)
        _ = archive_read_support_format_zip(archive)
        guard archive_read_open_filename(archive, url.path, 64 * 1024) == 0 else { throw AppFailure(errorText()) }
        let manager = FileManager.default
        var entry: OpaquePointer?
        var total: Int64 = 0
        var count = 0
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var written: Set<String> = []
        while true {
            let status = archive_read_next_header(archive, &entry)
            if status == 1 { break }
            guard status >= -20, let entry,
                  let raw = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let name = String(validatingUTF8: raw)
            else { throw AppFailure(errorText()) }
            count += 1
            guard count <= 60_000 else { throw AppFailure("ZIP 包含超过 60,000 个项目，请分批导出。") }
            let parts = name.split(separator: "/").map(String.init)
            guard !name.hasPrefix("/"), !name.contains("\\"), !parts.isEmpty,
                  parts.allSatisfy({ $0 != "." && $0 != ".." })
            else { throw AppFailure("ZIP 内含不安全的文件路径。") }
            if parts.first == "__MACOSX" || parts.last == ".DS_Store" {
                _ = archive_read_data_skip(archive)
                continue
            }
            let type = archive_entry_filetype(entry)
            guard (type == 0o040000 || type == 0o100000), archive_entry_hardlink(entry) == nil else {
                throw AppFailure("ZIP 含有链接或特殊文件。请重新导出。")
            }
            let target = parts.reduce(root) { $0.appendingPathComponent($1) }
            if type == 0o040000 {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            guard written.insert(target.path.lowercased().precomposedStringWithCanonicalMapping).inserted else {
                throw AppFailure("ZIP 内存在重复路径：\(parts.last ?? "")")
            }
            let fileLimit: Int64 = 512 * 1024 * 1024
            let totalLimit: Int64 = 8 * 1024 * 1024 * 1024
            let size = archive_entry_size(entry)
            guard size <= fileLimit, total + max(0, size) <= totalLimit else {
                throw AppFailure("ZIP 解压后体积过大，请分批导出。")
            }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard manager.createFile(atPath: target.path, contents: nil) else { throw AppFailure("无法写入解压文件。") }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            var entryTotal: Int64 = 0
            while true {
                let length = buffer.withUnsafeMutableBytes { archive_read_data(archive, $0.baseAddress, $0.count) }
                if length == 0 { break }
                guard length > 0 else { throw AppFailure(errorText()) }
                entryTotal += Int64(length)
                total += Int64(length)
                guard entryTotal <= fileLimit, total <= totalLimit else { throw AppFailure("ZIP 解压后体积过大。") }
                try output.write(contentsOf: Data(buffer.prefix(length)))
            }
        }
    }
}

private enum LocalAttachment {
    static func resolve(_ source: String, root: URL) -> URL? {
        guard let parts = URLComponents(string: source), parts.scheme == nil,
              parts.host == nil, !parts.path.hasPrefix("/"), !parts.path.contains("\\") else { return nil }
        let candidate = root.appendingPathComponent(parts.path).standardizedFileURL.resolvingSymlinksInPath()
        guard candidate.path.hasPrefix(root.path + "/"),
              (try? candidate.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
        return candidate
    }
}
