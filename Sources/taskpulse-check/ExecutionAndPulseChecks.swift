import Foundation
import TaskPulseCore

/// Checks for the non-overlapping heartbeat waveform, live execution monitor, and Q&A parsing.
func checkExecutionAndPulse(_ scratch: URL) throws {
    // 1. PulseWaveform: dense bursts coalesce cleanly and never produce overlapping or backwards coordinates.
    let now: TimeInterval = 1_764_550_000
    let denseBurst: [TimeInterval] = [
        now - 52, now - 51.4, now - 50.8,
        now - 30, now - 29.5, now - 28.9, now - 28.2,
        now - 10, now - 9.2, now - 8.6, now - 4.0, now - 3.4, now - 2.9
    ]
    let beats = PulseWaveform.layout(pulses: denseBurst, now: now, window: 60, width: 340)
    let strictlyOrdered = zip(beats, beats.dropFirst()).allSatisfy { lhs, rhs in
        lhs.right <= rhs.left && lhs.x < rhs.x
    }
    check("心跳波形密集事件自动聚类，所有波峰严格单调且绝不重叠",
          !beats.isEmpty && beats.count < denseBurst.count && strictlyOrdered)
    check("心跳聚类后波峰幅值仍在合法区间内且右端不越界",
          beats.allSatisfy { $0.intensity > 0 && $0.intensity <= 1.0 && $0.left >= 0 && $0.right <= 334 })

    let expired = PulseWaveform.layout(pulses: [now - 120, now - 90], now: now, window: 60, width: 340)
    check("超出 60 秒窗口的旧脉冲不出现在波形里", expired.isEmpty)

    // 2. ExecutionCategory semantic classification.
    check("执行步骤按语义准确分类为探索、编辑、测试、Git、提问、子代理和技能",
          ExecutionCategory.classify(toolName: "Read", command: nil) == .explore
          && ExecutionCategory.classify(toolName: "Edit", command: nil) == .edit
          && ExecutionCategory.classify(toolName: "Bash", command: "make check") == .verify
          && ExecutionCategory.classify(toolName: "Bash", command: "git commit -m test") == .git
          && ExecutionCategory.classify(toolName: "AskUserQuestion", command: nil) == .question
          && ExecutionCategory.classify(toolName: "Agent", command: nil) == .subagent
          && ExecutionCategory.classify(toolName: "WebSearch", command: nil) == .skill)

    // 3. PendingQuestion parsing for Codex, Claude Code, and Antigravity.
    let codexArgs = #"{"questions":[{"id":"env","header":"环境","question":"选择发布环境","options":[{"label":"测试","description":"Staging"},{"label":"生产"}],"isOther":true}]}"#
    let codexQ = PendingQuestion.parseCodexTool(id: "call_1", name: "request_user_input", input: codexArgs, askedAt: now)
    check("Codex request_user_input 解析为带选项和自定义答案的结构化提问",
          codexQ?.kind == .question && codexQ?.items.count == 1
          && codexQ?.items.first?.options.map(\.label) == ["测试", "生产"]
          && codexQ?.items.first?.allowOther == true)

    let claudeInput: [String: Any] = [
        "questions": [[
            "question": "保留旧主题还是切换暗黑模式？",
            "header": "界面",
            "multiSelect": false,
            "options": [
                ["label": "切换暗黑模式", "description": "对齐 Auto Harness"],
                ["label": "保留旧主题"]
            ]
        ]]
    ]
    let claudeQ = PendingQuestion.parseClaudeAskUserQuestion(id: "toolu_1", object: claudeInput, askedAt: now)
    check("Claude AskUserQuestion 解析标题、选项说明和单选类型",
          claudeQ?.items.first?.header == "界面"
          && claudeQ?.items.first?.type == .singleSelect
          && claudeQ?.items.first?.options.first?.description == "对齐 Auto Harness")

    let agyArgs: [String: Any] = [
        "questions": [[
            "question": "需要一并构建发布包吗？",
            "is_multi_select": true,
            "options": ["构建 macOS App", "运行全量检查"]
        ]]
    ]
    let agyQ = PendingQuestion.parseAGYAskQuestion(id: "agy_1", args: agyArgs, askedAt: now)
    check("Antigravity ask_question 解析多选和字符串选项数组",
          agyQ?.items.first?.type == .multiSelect
          && agyQ?.items.first?.options.map(\.label) == ["构建 macOS App", "运行全量检查"])

    // 4. SessionExecutionTail incremental streaming + question resolution for Claude transcript.
    let claudeFile = scratch.appendingPathComponent("exec-claude.jsonl")
    let t0 = "2026-12-13T12:00:00Z"
    let t1 = "2026-12-13T12:00:02Z"
    let t2 = "2026-12-13T12:00:05Z"
    let t3 = "2026-12-13T12:00:09Z"
    let line1: [String: Any] = [
        "type": "user", "timestamp": t0, "turnPosition": ["promptIndex": 1, "turnIndex": 1],
        "message": ["content": "优化心跳动画"]
    ]
    let line2: [String: Any] = [
        "type": "assistant", "timestamp": t1,
        "message": ["content": [
            ["type": "tool_use", "id": "t_read", "name": "Read", "input": ["file_path": "/work/PulseStrip.swift"]],
            ["type": "tool_use", "id": "t_ask", "name": "AskUserQuestion", "input": claudeInput]
        ]]
    ]
    var initialData = Data()
    for obj in [line1, line2] {
        initialData.append(try JSONSerialization.data(withJSONObject: obj))
        initialData.append(10)
    }
    try initialData.write(to: claudeFile)

    var tail = SessionExecutionTail()
    let updated1 = try tail.update(claudeFile, agent: .claude)
    check("SessionExecutionTail 实时提取带分类的步骤与未回答提问",
          updated1 && tail.state.events.count == 2
          && tail.state.events[0].category == .explore
          && tail.state.events[1].category == .question
          && tail.state.pendingQuestion?.id == "t_ask")

    // Unchanged file triggers stat fast-path with no re-read.
    let updatedIdle = try tail.update(claudeFile, agent: .claude)
    check("文件未变化时 SessionExecutionTail 走 stat 快速路径不重复解析", !updatedIdle)

    // Appending tool_result resolves the pending question and records the result step.
    let line3: [String: Any] = [
        "type": "user", "timestamp": t2,
        "message": ["content": [
            ["type": "tool_result", "tool_use_id": "t_ask", "content": "切换暗黑模式"]
        ]]
    ]
    let line4: [String: Any] = [
        "type": "assistant", "timestamp": t3,
        "message": ["content": [
            ["type": "tool_use", "id": "t_test", "name": "Bash", "input": ["command": "make check"]]
        ]]
    ]
    var moreData = Data()
    for obj in [line3, line4] {
        moreData.append(try JSONSerialization.data(withJSONObject: obj))
        moreData.append(10)
    }
    try append(moreData, to: claudeFile)
    let updated2 = try tail.update(claudeFile, agent: .claude)
    check("收到 tool_result 后自动清除待答复提问并记录后续验证步骤",
          updated2 && tail.state.pendingQuestion == nil
          && tail.state.latestEvent?.category == .verify
          && tail.state.events.count == 4
          && tail.state.events[0].finishedAt != nil)
}
