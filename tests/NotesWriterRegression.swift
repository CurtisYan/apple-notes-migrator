import Foundation

private struct RegressionFailure: Error, CustomStringConvertible {
    let description: String
}

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw RegressionFailure(description: message) }
}

// Each test awaits the writer before inspecting or editing the fake note.
private final class FakeNotes: @unchecked Sendable {
    static let title = "测试标题"
    static let goodBody = """
        <html><head><title>Notes</title><style>div { color: black }</style></head>
        <body><div><b>测试标题</b></div><div>A&nbsp;&#38;&nbsp;B<br>正文末尾</div></body></html>
        """
    var body = ""
    var afterWrite = goodBody
    var afterAttachment: String?
    var failAttachment = false
    var failBeforeWrite = false
    var marker = ""
    var bodyWrites = 0
    var titleChecks = 0
    var attachmentAttempts = 0
    var attachment: Data?

    func execute(_ code: String, _ args: [String]) throws -> String {
        if code.contains("set accountName") { return "fixture-folder" }
        if code.contains("set knownID") { return body.isEmpty ? "false" : "true" }
        if code.contains("make new note") {
            marker = args[1]
            body = " <div><b>\(marker)</b></div>\n"
            return "fixture-note"
        }
        if code.contains("set previousPath") {
            if !args[3].isEmpty {
                let observed = try String(contentsOfFile: args[3], encoding: .utf8)
                try require(observed == body, "The staged HTML was changed in transit")
                if failBeforeWrite { throw AppFailure("合成写入失败") }
                let input = try String(contentsOfFile: args[1], encoding: .utf8)
                try require(input.contains("正文末尾"), "Expected to write the full memo")
                bodyWrites += 1
                body = afterWrite
            }
            try require(args[2] == Self.title, "Expected the same note title in all fixtures")
            titleChecks += 1
            return "|\(body)|"
        }
        if code.contains("(body of note id") { return "|\(body)|" }
        if code.contains("make new attachment") {
            attachmentAttempts += 1
            if failAttachment { throw AppFailure("合成附件失败") }
            attachment = try Data(contentsOf: URL(fileURLWithPath: args[1]))
            body = afterAttachment ?? body + "<img src=\"data:image/png;base64,AAAA\">"
                + "<object data=\"cid:fixture\">fixture.png</object>"
            return "fixture-attachment"
        }
        if code.contains("save a in") {
            guard let attachment else { throw RegressionFailure(description: "Fixture has no attachment to save") }
            try attachment.write(to: URL(fileURLWithPath: args[2]))
            return ""
        }
        if code.contains("return count of attachments") { return attachment == nil ? "0" : "1" }
        throw RegressionFailure(description: "Unexpected AppleScript in fake: \(code)")
    }
}

private struct Fixture {
    let storage: URL
    let notes: FakeNotes
    let writer: NotesWriter
    let item: ImportItem

    init(storage: URL) throws {
        self.storage = storage
        let notes = FakeNotes()
        self.notes = notes
        writer = NotesWriter(storage: storage, execute: { try notes.execute($0, $1) })
        let attachment = storage.appendingPathComponent("fixture.png")
        try Data("synthetic attachment".utf8).write(to: attachment)
        let memo = Memo(id: "fixture", time: "", tags: [], blocks: [
            .init(text: FakeNotes.title, html: "<p>\(FakeNotes.title)</p>", shortParagraph: true),
            .init(text: "A & B\n正文末尾", html: "<p><strong>A &amp; B</strong><br>正文末尾</p>", shortParagraph: false)
        ], attachments: [attachment], missing: [])
        item = ImportItem(memo: memo, title: FakeNotes.title, destination: .init(account: "", components: []))
    }

    func phase() throws -> String? {
        struct Receipt: Decodable { let phase: String }
        let data = try Data(contentsOf: storage.appendingPathComponent("imports.json"))
        return try JSONDecoder().decode([String: Receipt].self, from: data).values.first?.phase
    }

    func expectFailure(_ message: String, phase expected: String) async throws {
        do {
            _ = try await writer.write(item)
        } catch let error as AppFailure {
            try require(error.message.contains(message), "Unexpected failure: \(error.message)")
            try require(try phase() == expected, "The receipt advanced after a failed import")
            return
        }
        throw RegressionFailure(description: "Expected import failure: \(message)")
    }
}

@main
struct NotesWriterRegression {
    static func main() async throws {
        try await test("HTML formatting conversion") { fixture in
            let skipped = try await fixture.writer.write(fixture.item)
            try require(!skipped, "The converted HTML should complete the import")
            try require(try fixture.phase() == "complete", "Equivalent formatting was rejected")
        }
        try await test("Truncated body after inserting an attachment") { fixture in
            fixture.notes.afterAttachment = "<div>测试标题</div><div>A &amp; B</div>"
            try await fixture.expectFailure("回读的笔记正文", phase: "body")
            try require(fixture.notes.attachment != nil, "The test must reach attachment verification")
        }
        try await test("Correct title but wrong body") { fixture in
            fixture.notes.afterWrite = "<h1>测试标题</h1><div>错误正文</div>"
            try await fixture.expectFailure("回读的笔记正文", phase: "created")
            try require(fixture.notes.titleChecks == 1, "The test must pass the title check")
            try require(fixture.notes.attachmentAttempts == 0, "Attachments were added to an incorrect body")
        }
        try await test("Resume after user edited the body") { fixture in
            fixture.notes.failAttachment = true
            try await fixture.expectFailure("合成附件失败", phase: "body")
            let edited = "<div>测试标题</div><div>用户编辑</div>"
            fixture.notes.body = edited
            fixture.notes.failAttachment = false
            try await fixture.expectFailure("待恢复的笔记正文", phase: "body")
            try require(fixture.notes.body == edited, "The user's edit was overwritten")
            try require(fixture.notes.attachmentAttempts == 1, "Retry attached files to an edited body")

            fixture.notes.body = FakeNotes.goodBody
            let skipped = try await fixture.writer.write(fixture.item)
            try require(!skipped, "Retry should finish after the user restores the body")
            try require(try fixture.phase() == "complete", "The restored import did not complete")
            try require(fixture.notes.bodyWrites == 1, "Retry rewrote an equivalent body")
        }
        try await test("User edited a pending placeholder without changing its title") { fixture in
            fixture.notes.failBeforeWrite = true
            try await fixture.expectFailure("合成写入失败", phase: "created")
            let edited = "<div>\(fixture.notes.marker)</div><div>用户编辑</div>"
            fixture.notes.body = edited
            fixture.notes.failBeforeWrite = false
            try await fixture.expectFailure("待恢复的笔记正文", phase: "created")
            try require(fixture.notes.body == edited, "Retry overwrote the edited placeholder")
            try require(fixture.notes.bodyWrites == 0, "Retry should not write the placeholder")
        }
    }

    private static func test(_ name: String, run: (Fixture) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await run(Fixture(storage: directory))
        print("PASS \(name)")
    }
}
