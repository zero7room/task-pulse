# 012 任务面板实时搜索与「仅看需关注」筛选

状态：已放行

**目标**　在多代理、多任务并行时提供轻量级的任务面板实时搜索和「仅看需关注（等你确认 + 可能被遗忘）」一键筛选，支持 `/` 或 `⌘F` 快捷聚焦、`Esc` 优先清空筛选，帮助开发者快速定位目标任务，同时不改变菜单栏计数且面板收起时不增加任何开销。

**完成信号**　`TaskPulseCore/PanelFilter.swift` 提供纯逻辑 `PanelFilter`（支持 `query` 与 `attentionOnly`、匹配标题/目录/路径/活动/来源/代理名、当子代理命中时自动保留其活跃父任务以维持分组结构）；`PanelView` 在有任务或筛选生效时展示紧凑搜索与「全部 / 需关注」切换条（带中文 `.accessibilityLabel`），菜单栏和顶部总计数保持真实全量，面板收起时自动重置或零开销；`PanelInteraction` 在输入框获得焦点时不拦截输入字符，`/` 与 `⌘F` 聚焦搜索，`Esc` 按「终端 → 确认 → 详情 → 清空筛选 → 关闭面板」逐层返回；新增 `FilterChecks.swift` 与 `BoardChecks.swift` 检查；`make check`、`make lint` 通过。

**起步计划**　先新建 `Sources/TaskPulseCore/PanelFilter.swift` 实现纯过滤规则；再扩展 `Sources/TaskPulse/UI/PanelInteraction.swift` 键盘处理与输入框焦点协调；接着更新 `Sources/TaskPulse/PanelView.swift` 接入紧凑筛选栏与无匹配空态；最后新增 `Sources/taskpulse-check/FilterChecks.swift`（在 `main.swift` 注册）与 `scripts/checks/BoardChecks.swift` 检查。

## 改动范围（touches）

- `Sources/TaskPulseCore/PanelFilter.swift`（新增）
- `Sources/TaskPulse/UI/PanelInteraction.swift`
- `Sources/TaskPulse/PanelView.swift`
- `Sources/taskpulse-check/FilterChecks.swift`（新增）
- `Sources/taskpulse-check/main.swift`（末尾追加注册调用）
- `scripts/checks/BoardChecks.swift`
- `docs/todo/012_panel_filter_search/design.md`

## 设计要点

1. **Core 过滤模型（`PanelFilter.swift`）**：
   - `public struct PanelFilter: Equatable`：
     - `public var query: String = ""`
     - `public var attentionOnly: Bool = false`
     - `public var isActive: Bool { attentionOnly || !trimmedQuery.isEmpty }`
     - `public mutating func clear()`
     - `public func matches(_ row: TaskRow) -> Bool`：
       - 若 `attentionOnly` 为真，要求 `row.waiting || !row.orphanReasons.isEmpty`。
       - 若 `trimmedQuery` 非空，按空白分词（支持多词 AND 匹配），每个词需大小写不敏感命中以下任一字段：`row.title`、`row.cwd`、`row.activity`、`row.source`、`row.agent.displayName`、`row.agent.rawValue`、`row.orphanReasons.joined(separator: " ")`。
     - `public func apply(to tasks: [TaskRow]) -> [TaskRow]`：
       - `!isActive` 时直接原样返回 `tasks`。
       - 否则先找出直接命中的行集合 `directIDs`；对于命中的子代理（`row.isSubagent`），沿 `parentThreadID` 向上保留其祖先主任务（避免破坏 `AgentColumn` 的父子层级显示，且保持原有顺序）。
2. **键盘与焦点协调（`PanelInteraction.swift`）**：
   - 新增：`var isEditingText: () -> Bool = { NSApp.keyWindow?.firstResponder is NSTextView }`（可注入便于测试）、`var hasActiveFilter = false`、`var onFocusFilter: (() -> Void)?`、`var onClearFilter: (() -> Void)?`。
   - `handle(_ event: NSEvent)` 中：
     - 当 `expanded == nil && consoleID == nil`：`/`（无修饰键且不在编辑文本）或 `⌘F`（无论是否在编辑文本）调用 `onFocusFilter?()` 并消费按键。
     - 当 `isEditingText()` 为真时：除 `Esc`（以及 `⌘F`）外不拦截键盘事件，让用户输入中文/英文搜索词、退格、方向键移动光标。
     - `Esc` 逐层回退顺序：`consoleID != nil` → `confirming != nil` → `expanded != nil` → `isEditingText() || hasActiveFilter`（调用 `onClearFilter?()` 并消费 `Esc`）→ 交给窗口收起面板。
3. **面板筛选条（`PanelView.swift`）**：
   - 在面板列表视图（`focused == nil`）且 `!tasks.isEmpty || filter.isActive` 时，在 `ResourceStrip` 下方、`board` 上方渲染一行紧凑的筛选条（仅约 32 点高，不喧宾夺主）：
     - 左侧：放大镜图标 + 搜索框（`@FocusState private var searchFocused: Bool`，占位符「搜索任务、目录或活动（/）」）+ 清除叉号按钮；
     - 右侧：紧凑分段切换「全部」/「需关注（N）」按钮（带中文 `.accessibilityLabel`），以及筛选生效时的「显示 X / Y 项」提示。
   - 重要边界：
     - 头部总数字与菜单栏计数仍始终展示 `snapshot` 真实全量（不因筛选改变计数口径）；
     - 筛选后三列都为空但原 `snapshot.tasks` 非空时，显示「没有匹配的任务」与「清除筛选」按钮，而不是误显示「没有进行中的任务」；
     - 面板关闭（`onDisappear`）时自动清空 `filter`；
     - `PanelPreview` 静态预览下若无筛选，保持既有渲染不受影响（`filter.isActive == false` 时若想不改变空态预览高度，仅在 `!tasks.isEmpty || filter.isActive` 时展示筛选条）。
4. **检查（`FilterChecks.swift` & `BoardChecks.swift`）**：
   - `FilterChecks.swift` 至少新增 12 项检查：空筛选直通、按标题/目录/活动/代理名大小写不敏感匹配、多关键词 AND 匹配、仅看需关注（含等你确认与可能被遗忘，排除正常运行）、组合条件、命中子代理时保留父任务并保持顺序、无匹配返回空。
   - `BoardChecks.swift` 补充检查：编辑文本时不拦截普通字符与方向键、`/` 与 `⌘F` 触发聚焦、`Esc` 优先清空筛选再交由面板关闭。

## 不做

- 不把筛选条件持久化到磁盘或同步到手机端。
- 不改变菜单栏数字和 `--snapshot` 输出。

## 进展

- 2026-12-01　立项，纳入 Wave 2 并发执行。
- 2026-12-01　完成 `PanelFilter` 纯过滤逻辑、`PanelInteraction` 输入框焦点与逐层 `Esc` 协调、`PanelView` 紧凑筛选栏与无匹配空态，并补充 `FilterChecks.swift`（14 项）与 `BoardChecks.swift` 键盘交互检查。
