import Foundation
import TaskPulseCore

/// 005: per-round work plan after a snapshot change, hidden versus shown panel.
/// Only a tally is injected: no window, LAN service or system notification is touched.
func checkPanelWork() {
    let hidden = PanelWork.plan(panelVisible: false)
    let shown = PanelWork.plan(panelVisible: true)
    check("面板收起时跳过展示模型", !hidden.buildPanelModel)
    check("面板收起时仍推送局域网并判定通知", hidden.pushLAN && hidden.evaluateNotifications)
    check("面板展开时构建展示模型", shown.buildPanelModel)
    check("面板展开时同样推送局域网并判定通知", shown.pushLAN && shown.evaluateNotifications)
    check("执行顺序为局域网、通知、展示模型", shown.items == [.pushLAN, .evaluateNotifications, .buildPanelModel]
          && hidden.items == [.pushLAN, .evaluateNotifications])

    var tally = PanelWorkTally()
    func snapshotRound(visible: Bool) { PanelWork.perform(PanelWork.plan(panelVisible: visible)) { tally.record($0) } }
    for _ in 0..<10 { snapshotRound(visible: false) }
    check("面板收起时连续 10 轮快照变化都跳过展示模型", tally.count(.buildPanelModel) == 0)
    check("收起状态连续 10 轮快照变化：局域网推送与通知判定各 10 次",
          tally.count(.pushLAN) == 10 && tally.count(.evaluateNotifications) == 10)
    snapshotRound(visible: true)
    check("展开后下一轮只构建一次展示模型",
          tally.count(.buildPanelModel) == 1
          && tally.count(.pushLAN) == 11 && tally.count(.evaluateNotifications) == 11)

    var empty = PanelWorkTally()
    PanelWork.perform(PanelWorkPlan(buildPanelModel: false, pushLAN: false, evaluateNotifications: false)) { empty.record($0) }
    check("全部关闭的计划不执行任何工作项", empty == PanelWorkTally() && PanelWorkItem.allCases.allSatisfy { empty.count($0) == 0 })
}
