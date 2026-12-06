import Foundation

struct ManagementItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable { case account = "a", folder = "f", note = "n" }
    let id: String
    let parent: String
    let name: String
    let account: String
    let kind: Kind
    let restricted: Bool

    var isContainer: Bool { kind != .note }
}

struct NotesLibrarySnapshot: Equatable, Sendable {
    static let root = "root"
    static let rootFolder = ManagementItem(id: root, parent: "", name: "备忘录", account: "",
                                           kind: .account, restricted: true)
    private(set) var items: [String: ManagementItem] = [:]
    private var childIDs: [String: [String]] = [:]

    init() {}

    init(encoded: String) throws {
        var decoded: [String: ManagementItem] = [:]
        for row in encoded.split(separator: "\u{1E}") {
            let fields = row.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 6, let kind = ManagementItem.Kind(rawValue: fields[0]),
                  fields[1] != Self.root, !fields[1].isEmpty, decoded[fields[1]] == nil,
                  fields[5] == "true" || fields[5] == "false" else {
                throw AppFailure("无法读取备忘录目录。")
            }
            decoded[fields[1]] = ManagementItem(
                id: fields[1], parent: fields[2], name: fields[3], account: fields[4],
                kind: kind, restricted: fields[5] == "true"
            )
        }

        let grouped = Dictionary(grouping: decoded.values, by: \.parent)
        var reachable = Set<String>()
        var pending = [Self.root]
        while let id = pending.popLast() {
            for item in grouped[id, default: []] where reachable.insert(item.id).inserted {
                pending.append(item.id)
            }
        }
        guard reachable.count == decoded.count else { throw AppFailure("备忘录目录已变化，请刷新后重试。") }
        items = decoded
        childIDs = grouped.mapValues { siblings in
            siblings.sorted {
                if $0.isContainer != $1.isContainer { return $0.isContainer }
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }.map(\.id)
        }
    }

    func children(of folder: String) -> [ManagementItem] {
        childIDs[folder, default: []].compactMap { items[$0] }
    }

    func contents(of folder: String) -> [ManagementItem] {
        children(of: folder).flatMap { item in
            item.isContainer ? [item] + contents(of: item.id) : [item]
        }
    }

    func path(to id: String) -> [ManagementItem] {
        guard let item = items[id] else { return [] }
        return path(to: item.parent) + [item]
    }

    func canMove(_ item: ManagementItem, into target: ManagementItem) -> Bool {
        guard target.kind == .folder, target.account == item.account,
              target.id != item.id, !path(to: target.id).contains(where: { $0.id == item.id }),
              !path(to: target.id).contains(where: { $0.kind == .folder && $0.restricted }),
              !path(to: item.id).contains(where: { $0.kind == .folder && $0.restricted }) else { return false }
        return item.kind == .note || (item.kind == .folder && items[item.parent]?.kind == .folder)
    }
}

struct NotesLibraryMove: Sendable {
    let item: String
    let kind: ManagementItem.Kind
    let account: String
    let source: String
    let destination: String

    var reversed: Self { .init(item: item, kind: kind, account: account, source: destination, destination: source) }
}

actor NotesLibrary {
    func load() throws -> NotesLibrarySnapshot {
        try NotesLibrarySnapshot(encoded: NotesWriter.script(Self.listScript, [], helpers: Self.listHelpers))
    }

    func move(_ change: NotesLibraryMove) throws {
        try NotesWriter.script(Self.moveScript, [change.item, change.kind.rawValue, change.account,
                                                 change.source, change.destination], helpers: Self.moveHelpers)
    }

    func show(_ item: ManagementItem) throws {
        try NotesWriter.script(Self.showScript, [item.kind.rawValue, item.id])
    }

    private static let listScript = """
    set fieldSeparator to character id 31
    set rowSeparator to character id 30
    set outputRows to {}
    tell application "Notes"
      repeat with acct in every account
        set accountID to id of acct
        set end of outputRows to my joinFields({"a", accountID, "root", my cleanName(name of acct), accountID, "false"}, fieldSeparator)
        set pendingFolders to every folder of acct
        set visitedIDs to {}
        set nextFolder to 1
        repeat while nextFolder ≤ (count pendingFolders)
          set currentFolder to contents of item nextFolder of pendingFolders
          set nextFolder to nextFolder + 1
          set folderID to id of currentFolder
          if folderID is not in visitedIDs then
            set end of visitedIDs to folderID
            set owner to container of currentFolder
            set parentID to id of owner
            set folderName to name of currentFolder
            set protectedFolder to (shared of currentFolder) or my reservedName(folderName)
            set end of outputRows to my joinFields({"f", folderID, parentID, my cleanName(folderName), accountID, protectedFolder as text}, fieldSeparator)
            set pendingFolders to pendingFolders & (every folder of currentFolder)
            set noteIDs to id of every note of currentFolder
            set noteTitles to name of every note of currentFolder
            if (count noteIDs) is not (count noteTitles) or noteIDs is not (id of every note of currentFolder) then error "备忘录列表已变化，请刷新。"
            repeat with i from 1 to count noteIDs
              set end of outputRows to my joinFields({"n", item i of noteIDs, folderID, my cleanName(item i of noteTitles), accountID, "false"}, fieldSeparator)
            end repeat
          end if
        end repeat
      end repeat
    end tell
    return my joinFields(outputRows, rowSeparator)
    """

    private static let reservedNames = """
    on reservedName(folderName)
      return folderName is in {"Recently Deleted", "Trash", "Quick Notes", "Shared", "最近删除", "快速备忘录", "已共享", "最近刪除", "快速備忘錄", "已共享項目", "最近削除した項目", "クイックメモ", "Supprimées récemment", "Zuletzt gelöscht", "Eliminado recientemente", "Eliminados recientemente", "Eliminados há pouco", "최근 삭제된 항목"}
    end reservedName
    """

    private static let listHelpers = reservedNames + """

    on cleanName(value)
      if value is missing value then return ""
      set fieldSeparator to character id 31
      set rowSeparator to character id 30
      set oldDelimiters to AppleScript's text item delimiters
      set AppleScript's text item delimiters to {fieldSeparator, rowSeparator}
      set parts to text items of (value as text)
      set AppleScript's text item delimiters to " "
      set cleaned to parts as text
      set AppleScript's text item delimiters to oldDelimiters
      return cleaned
    end cleanName

    on joinFields(values, separator)
      set oldDelimiters to AppleScript's text item delimiters
      set AppleScript's text item delimiters to separator
      set joined to values as text
      set AppleScript's text item delimiters to oldDelimiters
      return joined
    end joinFields
    """

    private static let moveScript = """
    set itemID to item 1 of argv
    set itemKind to item 2 of argv
    set accountID to item 3 of argv
    set sourceID to item 4 of argv
    set targetID to item 5 of argv
    tell application "Notes"
      set currentAccount to account id accountID
      set sourceFolder to folder id sourceID
      set targetFolder to folder id targetID
      my checkFolder(sourceFolder, accountID, "")
      my checkFolder(targetFolder, accountID, itemID)
      if itemKind is "n" then
        set picked to note id itemID
        if (id of container of picked) is not sourceID then error "笔记的位置已变化。"
        if (shared of picked) or (password protected of picked) then error "共享或锁定的笔记请在备忘录中管理。"
        move picked to targetFolder
        if (id of container of note id itemID) is not targetID then error "无法确认笔记已移动。"
      else if itemKind is "f" then
        set picked to folder id itemID
        if (id of container of picked) is not sourceID then error "文件夹的位置已变化。"
        if (id of default folder of currentAccount) is itemID then error "无法移动默认文件夹。"
        my checkFolder(picked, accountID, "")
        move picked to targetFolder
        if (id of container of folder id itemID) is not targetID then error "无法确认文件夹已移动。"
      else
        error "无法移动账户。"
      end if
    end tell
    return "ok"
    """

    private static let moveHelpers = reservedNames + """

    on checkFolder(candidate, accountID, forbiddenID)
      tell application "Notes"
        set cursor to candidate
        repeat while class of cursor is folder
          if (id of cursor) is forbiddenID or (shared of cursor) or my reservedName(name of cursor) then
            error "此文件夹不能作为移动路径。"
          end if
          set cursor to container of cursor
        end repeat
        if class of cursor is not account then error "无法确认文件夹所属账户。"
        if (id of cursor) is not accountID then error "仅支持在同一账户内移动。"
      end tell
    end checkFolder
    """

    private static let showScript = """
    set itemKind to item 1 of argv
    set itemID to item 2 of argv
    tell application "Notes"
      if itemKind is "n" then
        show note id itemID
      else if itemKind is "f" then
        show folder id itemID
      else
        show account id itemID
      end if
      activate
    end tell
    return "ok"
    """
}
