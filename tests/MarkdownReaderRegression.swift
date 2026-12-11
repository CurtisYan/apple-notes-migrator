import Foundation

private func check(_ condition: Bool, _ failure: String) throws {
    if !condition { throw AppFailure(failure) }
}

@main
struct MarkdownReaderRegression {
    static func main() throws {
        let manager = FileManager.default
        let workspace = manager.temporaryDirectory.appendingPathComponent("markdown-fixture-\(UUID().uuidString)")
        let source = workspace.appendingPathComponent("export")
        let project = source.appendingPathComponent("项目/周报")
        let assets = source.appendingPathComponent("files")
        defer { try? manager.removeItem(at: workspace) }
        try manager.createDirectory(at: project, withIntermediateDirectories: true)
        try manager.createDirectory(at: assets, withIntermediateDirectories: true)
        let outside = workspace.appendingPathComponent("outside.pdf")
        try Data([1, 2, 3]).write(to: outside)
        try manager.createSymbolicLink(at: assets.appendingPathComponent("linked.pdf"), withDestinationURL: outside)
        for name in ["截图 1.png", "附录.pdf"] { try Data([4, 5]).write(to: assets.appendingPathComponent(name)) }
        try Data("根笔记".utf8).write(to: source.appendingPathComponent("首页.md"))
        let markdown = """
        # 正文标题

        <script>alert(1)</script>

        **粗体** 和 *斜体*。

        - 一级
          - 二级

        ![截图][ref] [附录](../../files/附录.pdf) [首页](../../首页.md)

        ![远程](https://example.com/remote.png)

        [ref]: ../../files/截图%201.png
        """
        try markdown.write(to: project.appendingPathComponent("示例.md"), atomically: true, encoding: .utf8)
        let invalid = "[缺失](../../files/missing.pdf) [越界](../../../outside.pdf) ![链接](../../files/linked.pdf)"
        try invalid.write(to: project.appendingPathComponent("检查.markdown"), atomically: true, encoding: .utf8)

        let folder = try MarkdownReader.read(source)
        try check(folder.memos.count == 3, "Expected one note per Markdown file")
        guard let example = folder.memos.first(where: { $0.displayTitle == "示例" }),
              let missing = folder.memos.first(where: { $0.displayTitle == "检查" }) else {
            throw AppFailure("Expected filename-based titles")
        }
        try check(example.sourceFolders == ["项目", "周报"], "Unexpected directory hierarchy for \(example.time)")
        try check(example.attachments.map(\.lastPathComponent) == ["截图 1.png", "附录.pdf"],
                  "Local resources resolved as \(example.attachments.map(\.lastPathComponent)), missing \(example.missing)")
        try check(example.missing.isEmpty, "Internal note link and remote image should not be flagged")
        try check(missing.attachments.isEmpty && missing.missing.count == 3, "Missing files or out-of-root references escaped validation")
        let body = example.body(title: "")
        try check(body.hasPrefix("<h1>示例</h1>") && body.contains("<strong>粗体</strong>") &&
                  body.contains("<em>斜体</em>") && body.contains("<ul><li>"), "Expected Notes title and rich-text body")
        try check(!body.contains("<script>") && !body.contains("remote.png"), "Active HTML or a remote image reached the body")

        // A ZIP may not include the symlink from the directory fixture, so omit it.
        try manager.removeItem(at: assets.appendingPathComponent("linked.pdf"))
        let archive = workspace.appendingPathComponent("export.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = source
        zip.arguments = ["-qr", archive.path, "."]
        try zip.run()
        zip.waitUntilExit()
        try check(zip.terminationStatus == 0, "Could not create ZIP fixture")
        let zipped = try MarkdownReader.read(archive)
        try check(zipped.memos.map(\.id) == folder.memos.map(\.id), "ZIP and folder differ for receipt identity")
        let paths = zipped.memos.flatMap(\.attachments)
        try check(paths.count == 2 && paths.allSatisfy { manager.fileExists(atPath: $0.path) }, "ZIP attachments expired too early")
        print("PASS Markdown directory and ZIP, nested folders, rich text, attachments and path containment")
    }
}
