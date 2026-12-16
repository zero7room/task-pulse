import Foundation

/// README sections that describe shipped, user-visible behavior. The README is read from the
/// repository (next to Fixtures/), never from the user's home directory.
func checkReadme() throws {
    let url = fixtures.deletingLastPathComponent().appendingPathComponent("README.md")
    let text = try String(contentsOf: url, encoding: .utf8)

    /// Body of a heading up to the next heading of the same or higher level; empty when missing.
    func section(_ heading: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: heading) else { return "" }
        let level = heading.prefix { $0 == "#" }.count
        var body = [String]()
        for line in lines[(start + 1)...] {
            let hashes = line.prefix { $0 == "#" }.count
            if hashes > 0, hashes <= level, line.dropFirst(hashes).hasPrefix(" ") { break }
            body.append(line)
        }
        return body.joined(separator: "\n")
    }
    func has(_ body: String, _ words: [String]) -> Bool {
        !body.isEmpty && words.allSatisfy { body.contains($0) }
    }

    let counting = section("## 计数口径")
    let codex = section("### Codex")
    let claude = section("### Claude Code")
    check("README 计数口径分 Codex 与 Claude Code 两节，各写计入与不计入",
          has(counting, ["### Codex", "### Claude Code"])
          && has(codex, ["计入", "不计入", "子代理", "临时对话", "异常中断", "10 分钟"])
          && has(claude, ["计入", "不计入", "~/.claude/sessions", "claude -p", "空闲"]))
    check("README 写明桌面端接手的残留轮次不计入数字、可在面板看到原因，以及 TaskPulse 启动晚于接手时的局限",
          has(codex, ["桌面端接手的残留轮次不计入数字", "仍留在面板的任务列表里", "2 秒以上", "--snapshot",
                      "本轮由已退出的进程发起，现在的进程只是重新打开了对话，本轮实际已停止",
                      "接手之后才启动", "30 分钟没有新记录"])
          && !codex.contains("目前仍计入数字"))

    let waiting = section("## 等待与读不到时的显示")
    check("README 说明等你确认、2 分钟与 30 分钟无新记录的提示",
          has(waiting, ["等你确认", "举手图标", "2 分钟", "无新记录", "30 分钟", "没有新记录"]))
    check("README 列出读不到审批或会话记录时的显示文案",
          has(waiting, ["客户端任务的命令审批无法读取", "带 -c 启动的终端任务审批无法读取", "终端审批状态不可读",
                        "此任务的命令审批状态无法读取", "读不到会话记录", "「?」", "Claude 会话状态不可读"]))

    let notify = section("## 「等你确认」通知")
    check("README 说明「等你确认」通知的时机、启动不通知和面板开关",
          has(notify, ["系统通知", "只通知一次", "启动时已经在等待的任务不通知", "任务等你确认时发通知", "默认开启",
                       "--snapshot"]))

    let orphans = section("## 孤岛原因")
    check("README 逐条解释孤岛原因并说明在面板中怎么查看",
          has(orphans, ["本轮由已退出的进程发起", "启动它的终端或程序已退出，进程已被系统收养（父进程为 launchd）",
                        "交互式终端已经没有控制终端，窗口可能已关闭",
                        "没有找到这个目录的 Codex 终端，窗口已关闭，任务仍在后台守护进程里运行",
                        "等你确认已 N 分钟", "N 分钟没有新记录", "可能被遗忘", "展开详情"]))

    let control = section("## 中断与结束任务")
    check("README 说明中断与结束的条件、二次确认和安全规则",
          has(control, ["中断本轮", "结束进程", "二次确认", "⌘↩", "共享宿主", "本人进程", "当前用户",
                        "PID 复用", "启动时间", "守护进程"]))

    let lan = section("## 手机配对与局域网")
    check("README 说明手机配对、重置配对和关闭局域网的方法",
          has(lan, ["手机/手表配对码", "配对码", "重置", "吊销所有已配对设备",
                    "defaults write local.taskpulse lanEnabled -bool false"]))

    let log = section("## 操作日志")
    check("README 写明操作日志的文件位置", has(log, ["~/Library/Logs/TaskPulse/actions.log", "refused"]))
    check("README 不写费用和限额", !text.contains("费用") && !text.contains("限额"))

    let panel = section("### 任务面板和本机性能")
    let quotas = section("### 供应商额度")
    check("README 写明供应商额度入口、数据源、刷新边界和过期处理",
          has(quotas, ["额度已用", "按 U", "Codex", "Claude Code", "agy usage --json", "shareUsageWithCLI",
                       "联网更新默认关闭", "停止轮询", "隐藏旧比例", "暂无数据"]))
    check("README 说明任务面板实时搜索（/、⌘F）、「仅看需关注」筛选与 Esc 逐层返回",
          has(panel, ["实时搜索", "仅看需关注", "/", "⌘F", "Esc", "清空筛选", "不影响菜单栏"]))
    check("README 说明详情卡片实时显示最近记录时间与可复制的会话标识",
          has(panel, ["最近", "刚刚有新记录", "N 分钟前有新记录", "durationText", "会话", "复制"]))

    let console = section("### 会话的只读终端")
    check("README 说明只读终端按消息类型筛选与关键字搜索，且仅过滤内存中的最近 100 条记录",
          has(console, ["输入", "回复", "工具", "输出", "状态", "关键字搜索", "最近 100 条", "不产生额外磁盘读取", "复制"]))

    let agy = section("### Antigravity")
    check("README 计数口径写明 Antigravity 宿主退出进入异常中断区与 10 分钟规则",
          has(counting, ["### Antigravity"])
          && has(agy, ["宿主进程意外退出", "异常中断", "10 分钟", "重新持锁", "空闲"]))

    check("README 说明四类系统通知、独立开关与点击通知打开面板聚焦对应任务",
          has(notify, ["等你确认", "可能被遗忘", "本轮结束", "异常中断", "四个独立开关", "不补发历史事件",
                       "点击", "聚焦展开"]))
}
