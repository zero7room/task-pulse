import Foundation

/// Sections of docs/todo/*/design.md whose list items must each carry a disposition.
let designDocDispositionSections: Set<String> = ["## 已知不足", "## 后续（本期未做）"]

/// Every literal name passed to `check` in the Swift files of `dir` (not recursive). Names built
/// with string interpolation are skipped because they cannot be quoted verbatim in a document.
func designDocCheckNames(in dir: URL) throws -> Set<String> {
    let regex = try NSRegularExpression(pattern: #"\bcheck\(\s*"((?:[^"\\\n]|\\.)*)""#)
    var names = Set<String>()
    let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
    for file in files where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let r = Range(match.range(at: 1), in: text) else { continue }
            let raw = String(text[r])
            if raw.contains("\\(") { continue }
            names.insert(raw.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\"))
        }
    }
    return names
}

/// List items (with their indented continuation lines) under the disposition sections of one document.
func designDocDispositionItems(_ text: String) -> [String] {
    var items = [String]()
    var inSection = false
    var current: String?
    func flush() { if let item = current { items.append(item) }; current = nil }
    for line in text.components(separatedBy: "\n") {
        if line.hasPrefix("# ") || line.hasPrefix("## ") {
            flush()
            inSection = designDocDispositionSections.contains(line.trimmingCharacters(in: .whitespaces))
            continue
        }
        guard inSection else { continue }
        if line.hasPrefix("- ") || line.hasPrefix("* ") {
            flush()
            current = String(line.dropFirst(2))
        } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
            continue
        } else if line.first?.isWhitespace == true, let item = current {
            current = item + " " + line.trimmingCharacters(in: .whitespaces)
        } else {
            flush()
        }
    }
    flush()
    return items
}

/// Top-level 「…」 spans; nested quotes stay inside the outer span so check names that contain 「」 still match.
func designDocQuoted(_ text: String) -> [String] {
    var spans = [String]()
    var depth = 0
    var buffer = ""
    for ch in text {
        if ch == "「" {
            if depth > 0 { buffer.append(ch) }
            depth += 1
        } else if ch == "」", depth > 0 {
            depth -= 1
            if depth == 0 { spans.append(buffer); buffer = "" } else { buffer.append(ch) }
        } else if depth > 0 {
            buffer.append(ch)
        }
    }
    return spans
}

/// Why an item fails, or nil when it is resolved with an existing check name or accepted with a reason.
func designDocViolation(_ item: String, checkNames: Set<String>) -> String? {
    if item.contains("已解决"), designDocQuoted(item).contains(where: { checkNames.contains($0) }) { return nil }
    if let accepted = item.range(of: "接受，不做") {
        let filler = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "*_~：:，,。.、;；-—（）()"))
        let reason = item[accepted.upperBound...].unicodeScalars.filter { !filler.contains($0) }
        if !reason.isEmpty { return nil }
        return "「接受，不做」后没有理由"
    }
    if item.contains("已解决") { return "「已解决」没有引用存在的检查名" }
    return "缺少处置"
}

/// Violations across docs/todo/*/design.md under `todo`, each as "目录：原因：条目开头".
func designDocViolations(todo: URL, checkNames: Set<String>) throws -> (items: Int, violations: [String]) {
    let fm = FileManager.default
    var count = 0
    var violations = [String]()
    let dirs = try fm.contentsOfDirectory(at: todo, includingPropertiesForKeys: nil)
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    for dir in dirs {
        let doc = dir.appendingPathComponent("design.md")
        guard fm.fileExists(atPath: doc.path) else { continue }
        for item in designDocDispositionItems(try String(contentsOf: doc, encoding: .utf8)) {
            count += 1
            if let reason = designDocViolation(item, checkNames: checkNames) {
                violations.append("\(dir.lastPathComponent)：\(reason)：\(item.prefix(40))")
            }
        }
    }
    return (count, violations)
}

func checkDesignDocs(_ scratch: URL) throws {
    let fm = FileManager.default
    let root = fixtures.deletingLastPathComponent()
    let names = try designDocCheckNames(in: root.appendingPathComponent("Sources/taskpulse-check"))
    let real = try designDocViolations(todo: root.appendingPathComponent("docs/todo"), checkNames: names)
    for line in real.violations { print("  待处置 \(line)") }
    check("docs/todo 各 design.md 的「已知不足」「后续（本期未做）」每条都已处置：已解决并引用存在的检查名，或接受，不做并写理由",
          real.violations.isEmpty)
    check("处置检查读到 002、003、004 的待处置条目共 16 条以上，解析没有漏读", real.items >= 16)

    // Synthetic repository: one Sources directory and one docs/todo document per case.
    let base = scratch.appendingPathComponent("design-docs")
    let sources = base.appendingPathComponent("Sources")
    try fm.createDirectory(at: sources, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    // Built from pieces so the real-source scan does not pick these names up from this file.
    let call = "check" + "("
    let fixtureSource = [call + #""夹具检查一", true)"#,
                         call + "\n    " + #""夹具检查「嵌套」二", true)"#,
                         call + #""夹具 \(index) 插值", true)"#].joined(separator: "\n")
    try Data(fixtureSource.utf8).write(to: sources.appendingPathComponent("FixtureChecks.swift"))
    let fixtureNames = try designDocCheckNames(in: sources)
    func run(_ name: String, _ body: String) throws -> (items: Int, violations: [String]) {
        let todo = base.appendingPathComponent(name)
        let dir = todo.appendingPathComponent("001_夹具")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("# 夹具\n\n\(body)\n".utf8).write(to: dir.appendingPathComponent("design.md"))
        return try designDocViolations(todo: todo, checkNames: fixtureNames)
    }

    let good = try run("good", """
        ## 已知不足

        - ~~旧问题~~ **已解决（2026-11-26）**：检查：「夹具检查一」。
        - 嵌套名称的问题。已解决，见「夹具检查「嵌套」二」。
        - 续行的问题，
          第二行写明 **接受，不做**：系统不提供这项信息。

        ## 后续（本期未做）

        - 远程功能。接受，不做：需要负责人确认。

        ## 进展

        - 进展里的条目不需要处置。
        """)
    check("夹具：已解决引用存在的检查名（含删除线、嵌套「」）与接受，不做写了理由（含续行）时无违规，其他小节不扫描",
          good.items == 4 && good.violations.isEmpty && fixtureNames.count == 2)
    let missing = try run("missing", "## 已知不足\n\n- 只写了问题，没有处置。\n- 另一条。接受，不做：理由齐全。")
    check("夹具：缺少处置的条目判失败", missing.violations.count == 1 && missing.violations[0].contains("缺少处置"))
    let unknown = try run("unknown", "## 后续（本期未做）\n\n- ~~旧问题~~ **已解决**：检查：「不存在的检查」「夹具」。")
    check("夹具：已解决但引用的检查名不存在时判失败",
          unknown.violations.count == 1 && unknown.violations[0].contains("没有引用存在的检查名"))
    let unquoted = try run("unquoted", "## 已知不足\n\n- 旧问题。已解决，检查：夹具检查一。")
    check("夹具：已解决但没有用「」括起检查名时判失败", unquoted.violations.count == 1)
    let bare = try run("bare", "## 已知不足\n\n- 问题一。**接受，不做**。\n- 问题二。接受，不做：  \n- 问题三。接受，不做")
    check("夹具：接受，不做后没有理由时判失败（只有标点、空白或在行尾）",
          bare.items == 3 && bare.violations.count == 3 && bare.violations.allSatisfy { $0.contains("没有理由") })
}
