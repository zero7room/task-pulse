import Foundation
import TaskPulseCore

/// 012: pure `PanelFilter` search and attention-only checks.
func checkPanelFilter() {
    func task(_ id: String, agent: AgentKind = .codex, title: String = "任务", cwd: String = "/work/app",
              activity: String = "正在处理", source: String = "终端", waiting: Bool = false,
              reasons: [String] = [], child: Bool = false, parent: String? = nil) -> TaskRow {
        var row = TaskRow(threadId: id, turnId: "turn-" + id, title: title, hosting: .terminal, source: source,
                          approvalReadable: true, lastEventAt: 200, cwd: cwd, activity: activity,
                          waiting: waiting, startedAt: 100, elapsedSeconds: 100)
        row.agent = agent
        row.orphanReasons = reasons
        row.isSubagent = child
        row.parentThreadID = parent
        return row
    }

    let codexRun = task("codex-run", agent: .codex, title: "Refactor Auth Flow", cwd: "/Users/dev/Payments",
                        activity: "正在运行单元测试", source: "终端 · exec")
    let claudeWait = task("claude-wait", agent: .claude, title: "数据库迁移脚本", cwd: "/Users/dev/Billing",
                          activity: "等你确认：执行 SQL", source: "客户端", waiting: true)
    let agyOrphan = task("agy-orphan", agent: .agy, title: "整理发布说明", cwd: "/Users/dev/ReleaseNotes",
                         activity: "状态未知", source: "客户端", reasons: ["启动方已退出", "超过 10 分钟无新记录"])
    let base = [codexRun, claudeWait, agyOrphan]

    // 1. Empty and whitespace-only filter passthrough
    let empty = PanelFilter()
    let spaces = PanelFilter(query: "  \t\n  ", attentionOnly: false)
    check("空筛选与纯空白查询均视为未激活并原样返回任务",
          !empty.isActive && !spaces.isActive
          && empty.trimmedQuery.isEmpty && spaces.trimmedQuery.isEmpty
          && empty.apply(to: base) == base && spaces.apply(to: base) == base)

    // 2. Title case-insensitive match
    check("按标题大小写不敏感匹配",
          PanelFilter(query: "auth").apply(to: base).map(\.id) == ["codex-run"]
          && PanelFilter(query: "REFACTOR").apply(to: base).map(\.id) == ["codex-run"])

    // 3. Working directory (cwd) case-insensitive match
    check("按工作目录路径大小写不敏感匹配",
          PanelFilter(query: "billing").apply(to: base).map(\.id) == ["claude-wait"]
          && PanelFilter(query: "/users/dev/releasenotes").apply(to: base).map(\.id) == ["agy-orphan"])

    // 4. Activity match
    check("按当前活动文案匹配",
          PanelFilter(query: "单元测试").apply(to: base).map(\.id) == ["codex-run"]
          && PanelFilter(query: "sql").apply(to: base).map(\.id) == ["claude-wait"])

    // 5. Source match
    check("按来源字段匹配",
          PanelFilter(query: "exec").apply(to: base).map(\.id) == ["codex-run"]
          && PanelFilter(query: "客户端").apply(to: base).map(\.id) == ["claude-wait", "agy-orphan"])

    // 6. Agent displayName & rawValue match
    check("按代理显示名与原始标识大小写不敏感匹配",
          PanelFilter(query: "antigravity").apply(to: base).map(\.id) == ["agy-orphan"]
          && PanelFilter(query: "AGY").apply(to: base).map(\.id) == ["agy-orphan"]
          && PanelFilter(query: "CLAUDE").apply(to: base).map(\.id) == ["claude-wait"]
          && PanelFilter(query: "codex").apply(to: base).map(\.id) == ["codex-run"])

    // 7. Orphan reasons match
    check("按可能被遗忘原因匹配",
          PanelFilter(query: "启动方已退出").apply(to: base).map(\.id) == ["agy-orphan"]
          && PanelFilter(query: "10 分钟").apply(to: base).map(\.id) == ["agy-orphan"])

    // 8. Multi-token AND match across fields
    check("多关键词按空白拆分并要求全部跨字段命中",
          PanelFilter(query: "claude  billing\tSQL").apply(to: base).map(\.id) == ["claude-wait"]
          && PanelFilter(query: "codex\npayments 单元测试").apply(to: base).map(\.id) == ["codex-run"]
          && PanelFilter(query: "claude payments").apply(to: base).isEmpty)

    // 9. Attention-only filter
    let attention = PanelFilter(attentionOnly: true)
    check("仅看需关注保留等你确认和可能被遗忘，排除正常运行任务",
          attention.isActive
          && attention.apply(to: base).map(\.id) == ["claude-wait", "agy-orphan"])

    // 10. Combined attentionOnly + query
    check("组合筛选同时满足需关注与关键词条件",
          PanelFilter(query: "客户端", attentionOnly: true).apply(to: base).map(\.id) == ["claude-wait", "agy-orphan"]
          && PanelFilter(query: "sql", attentionOnly: true).apply(to: base).map(\.id) == ["claude-wait"]
          && PanelFilter(query: "auth", attentionOnly: true).apply(to: base).isEmpty)

    // 11. Matched subagent retains its active parent and keeps original order
    let parent = task("main-1", agent: .codex, title: "主控调度", cwd: "/work/hub", activity: "汇总结果")
    let sibling = task("sub-other", agent: .codex, title: "无关子代理", cwd: "/work/hub", activity: "空闲",
                       child: true, parent: "main-1")
    let hitChild = task("sub-hit", agent: .codex, title: "子代理审核", cwd: "/work/hub", activity: "等你确认：写文件",
                        waiting: true, child: true, parent: "main-1")
    let unrelated = task("main-2", agent: .claude, title: "其他主任务", cwd: "/work/other")
    let tree = [unrelated, parent, sibling, hitChild]
    check("命中子代理时自动保留活跃父任务并维持原始顺序",
          PanelFilter(query: "审核").apply(to: tree).map(\.id) == ["main-1", "sub-hit"]
          && PanelFilter(attentionOnly: true).apply(to: tree).map(\.id) == ["main-1", "sub-hit"])

    // 12. Multi-level nested subagent retains ancestor chain; missing parent stays safe
    let midSub = task("sub-mid", agent: .codex, title: "中层代理", cwd: "/work/hub", child: true, parent: "main-1")
    let leafSub = task("sub-leaf", agent: .codex, title: "底层检索", cwd: "/work/hub", activity: "扫描日志",
                       child: true, parent: "sub-mid")
    let detached = task("sub-detached", agent: .codex, title: "离线子代理", cwd: "/work/hub", activity: "扫描日志",
                        child: true, parent: "missing-parent")
    let nested = [parent, midSub, leafSub, detached, unrelated]
    check("多级子代理命中时保留整条祖先链，缺失上级时仅保留命中子代理",
          PanelFilter(query: "扫描日志").apply(to: nested).map(\.id) == ["main-1", "sub-mid", "sub-leaf", "sub-detached"])

    // 13. Cycle protection on subagent parentThreadID
    let selfCycle = task("cyc-self", agent: .codex, title: "自环子代理", child: true, parent: "cyc-self")
    let pairA = task("cyc-a", agent: .codex, title: "循环甲", child: true, parent: "cyc-b")
    let pairB = task("cyc-b", agent: .codex, title: "循环乙", child: true, parent: "cyc-a")
    check("子代理父级链接成环时防环终止并返回正确集合",
          PanelFilter(query: "自环").apply(to: [selfCycle, pairA, pairB]).map(\.id) == ["cyc-self"]
          && PanelFilter(query: "循环甲").apply(to: [selfCycle, pairA, pairB]).map(\.id) == ["cyc-a", "cyc-b"])

    // 14. No match returns empty; clear() resets state
    var active = PanelFilter(query: "不存在的关键词", attentionOnly: true)
    let none = active.apply(to: base)
    active.clear()
    check("无匹配时返回空列表，clear 重置所有筛选状态",
          none.isEmpty && !active.isActive && active.query.isEmpty && !active.attentionOnly
          && active.apply(to: base) == base)
}
