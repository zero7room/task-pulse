import Foundation
import TaskPulseCore

/// 005: per-round work plan after a snapshot change, hidden versus shown panel.
/// Only a tally is injected: no window, LAN service or system notification is touched.
func checkPanelWork() {
    let hidden = PanelWork.plan(panelVisible: false)
    let shown = PanelWork.plan(panelVisible: true)
    check("面板收起时不调整窗口、不构建展示模型", !hidden.fitWindow && !hidden.buildPanelModel)
    check("面板收起时仍推送局域网并判定通知", hidden.pushLAN && hidden.evaluateNotifications)
    check("面板展开时调整窗口并构建展示模型", shown.fitWindow && shown.buildPanelModel)
    check("面板展开时同样推送局域网并判定通知", shown.pushLAN && shown.evaluateNotifications)
    check("执行顺序为局域网、通知、展示模型、窗口", shown.items == [.pushLAN, .evaluateNotifications, .buildPanelModel, .fitWindow]
          && hidden.items == [.pushLAN, .evaluateNotifications])

    var tally = PanelWorkTally()
    func snapshotRound(visible: Bool) { PanelWork.perform(PanelWork.plan(panelVisible: visible)) { tally.record($0) } }
    for _ in 0..<10 { snapshotRound(visible: false) }
    check("收起状态连续 10 轮快照变化：展示模型与窗口调整均为 0 次",
          tally.count(.buildPanelModel) == 0 && tally.count(.fitWindow) == 0)
    check("收起状态连续 10 轮快照变化：局域网推送与通知判定各 10 次",
          tally.count(.pushLAN) == 10 && tally.count(.evaluateNotifications) == 10)
    snapshotRound(visible: true)
    check("展开后下一轮窗口调整恰好 1 次，展示模型构建 1 次",
          tally.count(.fitWindow) == 1 && tally.count(.buildPanelModel) == 1
          && tally.count(.pushLAN) == 11 && tally.count(.evaluateNotifications) == 11)

    var empty = PanelWorkTally()
    PanelWork.perform(PanelWorkPlan(fitWindow: false, buildPanelModel: false, pushLAN: false, evaluateNotifications: false)) { empty.record($0) }
    check("全部关闭的计划不执行任何工作项", empty == PanelWorkTally() && PanelWorkItem.allCases.allSatisfy { empty.count($0) == 0 })
}
