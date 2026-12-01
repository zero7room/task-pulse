# 011 只读终端按类型筛选与关键字搜索

状态：已放行

**目标**　在只读终端的会话记录视图中支持按消息类型（输入、回复、工具、输出、状态）筛选和大小写不敏感的关键字搜索，让用户在最多 100 条实时会话记录中迅速定位命令、报错或关键输出，同时保持零额外磁盘读取与只读约束。

**完成信号**　`TaskPulseCore/SessionConsole.swift` 新增纯逻辑过滤类型 `ConsoleFilter`（支持 `kinds: Set<ConsoleLine.Kind>`、`query: String`、`isActive`、`matches(_:)`、`apply(to:)`）；`SessionConsoleView` 在会话记录模式下提供紧凑的类型筛选胶囊、关键字输入框、命中数量展示与一键重置（所有控件带中文 `.accessibilityLabel`），不影响原终端模式、复制功能、自动跟随与「回到底部」；`ConsoleChecks.swift` 新增至少 10 项检查覆盖类型筛选、关键字匹配、组合过滤、空白与大小写处理及不触发额外读取；`make check`、`make lint` 通过。

**起步计划**　先在 `Sources/TaskPulseCore/SessionConsole.swift` 新增 `ConsoleFilter`；再在 `Sources/TaskPulse/UI/SessionConsoleView.swift` 接入筛选工具条与空匹配状态（以及复制当前过滤后可见记录）；最后在 `Sources/taskpulse-check/ConsoleChecks.swift` 补充完整检查。

## 改动范围（touches）

- `Sources/TaskPulseCore/SessionConsole.swift`
- `Sources/TaskPulse/UI/SessionConsoleView.swift`
- `Sources/taskpulse-check/ConsoleChecks.swift`
- `docs/todo/011_console_filter_search/design.md`

## 设计要点

1. **Core 过滤模型（`SessionConsole.swift`）**：
   - `ConsoleLine.Kind` 遵循 `CaseIterable, Hashable`（`input`, `reply`, `command`, `output`, `notice`）。
   - 新增 `package struct ConsoleFilter: Equatable`：
     - `package var kinds: Set<ConsoleLine.Kind> = []`（空集合表示「全部类型」，避免默认需要勾选全部；选中 1 个或多个类型时只保留对应类型）。
     - `package var query: String = ""`（去首尾空白后为空则不按关键字过滤；非空时使用 `.localizedCaseInsensitiveContains` 匹配 `line.text`）。
     - `package var isActive: Bool { !kinds.isEmpty || !trimmedQuery.isEmpty }`
     - `package mutating func toggle(_ kind: ConsoleLine.Kind)`：若已选中则移除，否则插入；若全部 `ConsoleLine.Kind.allCases` 均被选中则自动归为空集合（等价「全部」）。
     - `package mutating func clear()`：清空 `kinds` 与 `query`。
     - `package func matches(_ line: ConsoleLine) -> Bool`、`package func apply(to lines: [ConsoleLine]) -> [ConsoleLine]`。
2. **只读终端界面（`SessionConsoleView.swift`）**：
   - 仅在 `!original`（会话记录模式）时显示一行紧凑的筛选栏（高度约 32 点），包含：
     - 「全部」按钮 + 5 个类型胶囊（输入 / 回复 / 工具 / 输出 / 状态），高亮当前选中项，每个胶囊带中文 `.accessibilityLabel`；
     - 紧凑搜索输入框（提示「搜索当前记录…」）与清除按钮，支持关键字实时过滤内存中的 `lines`（不重新读文件、不重置订阅）；
     - 启用筛选时显示命中计数（例如「命中 4 / 36 条」）及「清除」按钮；无匹配时显示温和提示「没有匹配的记录」与「重置筛选」按钮。
   - 复制按钮（`copyOutput()`）在会话记录模式下复制当前筛选后的可见行（未筛选时即为全部 `lines`），并为 `ConsoleCopyButton`、`JumpToBottomButton` 补齐中文 `.accessibilityLabel`。
   - 切换会话时重置 `filter = ConsoleFilter()`。
3. **检查（`ConsoleChecks.swift`）**：
   - 保留现有全部检查，新增至少 10 项检查覆盖默认空筛选、单类型/多类型筛选、全选归零为全部、关键字大小写不敏感匹配、前后空白裁剪、中英文关键字、类型+关键字组合过滤、清除筛选以及 `SessionConsoleTail.bytesRead` 在筛选过程中保持不变（零额外 I/O）。

## 不做

- 不做正则表达式搜索，不读取超出 192 KiB / 100 条窗口的历史磁盘内容。
- 不对「原终端」纯文本抓屏做分类型过滤。

## 进展

- 2026-12-01　立项，纳入 Wave 2 并发执行。
- 2026-12-01　完成 `ConsoleFilter` 核心逻辑、`SessionConsoleView` 筛选工具条与空态/复制适配、以及 `ConsoleChecks.swift` 12 项新增检查，待主控合并验收。
