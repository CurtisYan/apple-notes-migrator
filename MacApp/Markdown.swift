import Foundation

enum MarkdownReader {
    static func read(_ url: URL) throws -> ImportSource {
        try ExportReader.readSource(url) { source, isDirectory in
            if isDirectory { return try readDirectory(source.resolvingSymlinksInPath()) }
            throw AppFailure("请选择包含 Markdown 的文件夹或 ZIP。")
        }
    }

    private static func readDirectory(_ root: URL) throws -> [Memo] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        var listingError: Error?
        guard let items = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
            errorHandler: { _, error in
                listingError = error
                return false
            }
        ) else { throw AppFailure("无法读取 Markdown 文件夹。") }
        var files: [(URL, String)] = []
        let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let file as URL in items {
            let info = try file.resourceValues(forKeys: Set(keys))
            if info.isSymbolicLink == true || file.lastPathComponent == "__MACOSX" {
                items.skipDescendants()
                continue
            }
            if isMarkdown(file), info.isRegularFile == true {
                let resolved = file.resolvingSymlinksInPath()
                guard resolved.path.hasPrefix(prefix) else { continue }
                files.append((resolved, String(resolved.path.dropFirst(prefix.count))))
            }
        }
        if let listingError { throw listingError }
        guard !files.isEmpty else { throw AppFailure("此文件夹或 ZIP 里没有 Markdown 文件。") }
        return try files.sorted { $0.1 < $1.1 }.map { file, relativePath in
            try parse(file, relativePath: relativePath, root: root)
        }
    }

    private static func isMarkdown(_ file: URL) -> Bool {
        ["md", "markdown"].contains(file.pathExtension.lowercased())
    }

    private static func parse(_ file: URL, relativePath: String, root: URL) throws -> Memo {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard var markdown = String(data: data, encoding: .utf8) else {
            throw AppFailure("Markdown 需要使用 UTF-8：\(relativePath)")
        }
        if markdown.hasPrefix("\u{FEFF}") { markdown.removeFirst() }
        let parsed = try AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full))
        let directory = file.deletingLastPathComponent()
        var html = "", plainText = ""
        var stack: [PresentationIntent.IntentType] = []
        var attachments: [URL] = [], missing: [String] = []

        func attachment(_ url: URL, image: Bool) {
            let reference = url.relativeString
            if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { return }
            if !image && (reference.hasPrefix("#") || isMarkdown(url)) { return }
            if let local = resolveAttachment(url, root: root, directory: directory) {
                if !attachments.contains(local) { attachments.append(local) }
            } else if image || !url.pathExtension.isEmpty {
                if !missing.contains(reference) { missing.append(reference) }
            }
        }

        for run in parsed.runs {
            let path = Array((run.presentationIntent?.components ?? []).reversed())
            let shared = zip(stack, path).prefix { $0.identity == $1.identity }.count
            if path != stack && !plainText.isEmpty && !plainText.hasSuffix("\n") { plainText += "\n" }
            for component in stack.dropFirst(shared).reversed() {
                if let tag = tag(for: component.kind) { html += "</\(tag)>" }
            }
            for component in path.dropFirst(shared) {
                if let tag = tag(for: component.kind) { html += "<\(tag)>" }
            }
            stack = path

            if case .thematicBreak? = path.last?.kind {
                html += "<hr>"
                continue
            }

            var content = String(parsed[run.range].characters)
            if let image = run.imageURL {
                attachment(image, image: true)
                content = content.replacingOccurrences(of: "\u{FFFC}", with: "")
            }
            let inline = run.inlinePresentationIntent ?? []
            plainText += content
            if inline.contains(.lineBreak) {
                html += "<br>"
                continue
            }
            var fragment = escapeHTML(content)
            for (style, tag) in [(InlinePresentationIntent.code, "code"), (.emphasized, "em"),
                                 (.stronglyEmphasized, "strong"), (.strikethrough, "s")] where inline.contains(style) {
                fragment = "<\(tag)>\(fragment)</\(tag)>"
            }
            if let link = run.link {
                if ["http", "https", "mailto"].contains(link.scheme?.lowercased() ?? "") {
                    fragment = "<a href=\"\(escapeHTML(link.absoluteString))\">\(fragment)</a>"
                } else { attachment(link, image: false) }
            }
            html += fragment
        }
        for component in stack.reversed() {
            if let tag = tag(for: component.kind) { html += "</\(tag)>" }
        }

        let stem = file.deletingPathExtension().lastPathComponent
        let singleLine = stem.components(separatedBy: .newlines).joined(separator: " ")
        let title = String(singleLine.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let folders = relativePath.split(separator: "/").dropLast().map(String.init)
        let id = "markdown-" + sha(Data((relativePath + "\u{0}" + sha(data)).utf8))
        // The filename supplies the Notes title. Keep source headings in the body.
        let blocks = [Memo.Block(text: plainText, html: html, shortParagraph: false)]
        return Memo(id: id, time: relativePath, tags: [], blocks: blocks, attachments: attachments,
                    missing: missing, sourceFolders: folders, sourceTitle: title.isEmpty ? "未命名笔记" : title)
    }

    private static func resolveAttachment(_ url: URL, root: URL, directory: URL) -> URL? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == nil, parts.host == nil else { return nil }
        if let file = LocalAttachment.resolvePath(parts.path, root: root, relativeTo: directory) { return file }
        // Foundation may re-encode '%' when a Markdown link mixes escaped spaces with Unicode.
        guard let decoded = parts.path.removingPercentEncoding, decoded != parts.path else { return nil }
        return LocalAttachment.resolvePath(decoded, root: root, relativeTo: directory)
    }

    private static func tag(for kind: PresentationIntent.Kind) -> String? {
        switch kind {
        case .paragraph: "p"
        case .header(let level): "h\(level)"
        case .orderedList: "ol"
        case .unorderedList: "ul"
        case .listItem: "li"
        case .codeBlock: "pre"
        case .blockQuote: "blockquote"
        case .table: "table"
        case .tableHeaderRow, .tableRow: "tr"
        case .tableCell: "td"
        default: nil
        }
    }
}
