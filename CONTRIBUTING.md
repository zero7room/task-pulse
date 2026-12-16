# 贡献指南

感谢你关注并为 **TaskPulse** 做出贡献！本指南介绍开发环境、常用校验命令和提交规范。

## 开发环境

- **系统**：macOS 14.0（Sonoma）或更新版本
- **工具链**：Xcode Command Line Tools（Swift 5.9+）与系统自带 Python 3
- **移动端开发（可选）**：Xcode 16+ 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（仅在修改 `Apple/TaskPulseiOS` 或 `Apple/TaskPulseWatch` 时需要）

本项目坚持**零第三方依赖**，仅使用 Apple 系统框架与标准库。

## 常用开发命令

```sh
# 运行全部自动化校验（共享包 + 主检查套件 + 隔离工作流检查）
make check

# 严格模式编译检查（将所有编译警告视为错误）
make lint

# 仅验证跨端共享包 TaskPulseKit
make kit-check

# 构建 Release 版本应用包（输出至 build/TaskPulse.app）
make app

# 构建并打开应用
make run

# 输出当前采集快照 JSON（用于排查采集逻辑）
make snapshot

# 渲染各界面状态预览图（不依赖真实本地任务或录屏权限）
.build/debug/TaskPulse --render-preview build/preview

# 清理构建产物
make clean
```

## 设计与代码约定

在提交 Pull Request 前，请确认你的改动遵循以下核心约束：

1. **保持严格只读采集**：采集路径不得写入 Codex、Claude Code 或 Antigravity 的任何数据文件。
2. **不放宽安全护栏**：任务控制必须维持共享宿主保护、当前用户校验、PID 复用防线、二次确认与操作审计日志。
3. **零第三方依赖**：避免引入外部 Swift Package 或运行时依赖。
4. **保持低开销**：面板收起时不进行界面构建、系统资源采样、只读终端跟踪或供应商额度轮询。
5. **同步校验与文档**：新增或调整用户可见行为时，请同步更新 `README.md` / `README.en.md` 并在 `Sources/taskpulse-check/` 或 `scripts/checks/` 补充自动化校验。

## 提交流程

1. Fork 本仓库并从 `main` 创建特性分支。
2. 完成修改后，确保 `make check` 和 `make lint` 全部通过且无警告。
3. 提交 PR 时简明说明改动动机、影响范围以及本地验证结果。
