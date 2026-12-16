# TaskPulse 的 iPhone 和 Apple Watch 端

在同一局域网内查看 Mac 上 TaskPulse 监控到的任务。协议与安全设计详见 [架构与协议说明](../docs/architecture.md#局域网协议与安全边界)。

| 目录 | 内容 | 状态 |
| --- | --- | --- |
| `TaskPulseKit/` | 共享 Swift 包：协议模型、Bonjour 发现、配对与钥匙串、轮询和 SSE 客户端、耗时格式 | macOS 目标 `swift build` 与 `taskpulsekit-check` 全部通过 |
| `TaskPulseiOS/` | iPhone 应用（SwiftUI） | 源码完备，需使用 Xcode 编译安装 |
| `TaskPulseWatch/` | 独立 watchOS 应用（SwiftUI） | 源码完备，需使用 Xcode 编译安装 |
| `Shared/` | 两端共用的「午夜」配色和每秒走动的耗时组件 | 随 iOS / watchOS 目标编译 |
| `project.yml` | XcodeGen 工程描述文件 | 用于生成 `TaskPulseMobile.xcodeproj` |

## 装到 iPhone 和 Apple Watch 上

1. 从 App Store 安装 Xcode（16 或更新），打开一次，安装好 iOS 和 watchOS 平台组件，然后执行 `sudo xcode-select -s /Applications/Xcode.app`。
2. 安装 XcodeGen：`brew install xcodegen`。
3. 生成工程：
   ```sh
   cd Apple
   xcodegen
   open TaskPulseMobile.xcodeproj
   ```
4. 签名：在 Xcode 中分别选中 `TaskPulse` 和 `TaskPulseWatch` 两个目标，在「Signing & Capabilities」里选择你的开发团队。免费 Apple ID 也可以使用（签名的应用 7 天后需重新安装）。如果提示 Bundle ID 已被占用，将 `project.yml` 中的 `local.taskpulse.ios` 替换为你自己的前缀（例如 `com.yourname.taskpulse`），手表的 ID 须以 iPhone 的 ID 开头并追加 `.watchkitapp`，修改后重新运行 `xcodegen`。
5. 用数据线连接 iPhone，在 iPhone 上开启「设置 › 隐私与安全性 › 开发者模式」。选择 `TaskPulse` 方案与你的 iPhone 后点击运行。手表应用会随 iPhone 应用一并安装，也可在 iPhone 的 Watch 应用中手动安装（手表同样需要打开开发者模式）。
6. 首次打开 iPhone 应用时，系统会询问本地网络权限，请选择「允许」。如果此前点了拒绝，可在「设置 › 隐私与安全性 › 本地网络」重新开启。

## 使用方法

- **Mac 端**：运行 TaskPulse（`make run`），面板底部会显示「手机/手表配对码 123 456」。
- **iPhone 端**：应用会自动发现同一 Wi-Fi 下运行 TaskPulse 的 Mac。点选目标 Mac 并输入 6 位配对码即可；若列表未显示，可点「手动输入地址」填写 Mac 的局域网 IP（`ipconfig getifaddr en0`）和端口 `47821`。
- **Apple Watch 端**：iPhone 配对完成后，手表会自动同步配对信息，无需在手表上重复输入配对码。
- **复制与重置配对码**：在 Mac 面板点击配对码可复制。如需更换配对码，点击旁边的循环箭头并点击同一行的「确认重置」。这会生成新配对码并吊销所有已配对设备的访问权限，手机和手表需使用新配对码重新配对。确认前点「取消」、按 `Esc` 或收起面板均可放弃重置。

## 没有 Xcode 时的本地验证

```sh
make kit-check     # 构建共享包，运行 taskpulsekit-check
make check         # 运行 Mac 端检查，包含局域网服务和共享包客户端之间的真实回环通信
make lan-check     # 在上一步基础上，额外验证 Bonjour 广播、发现、解析地址和配对
make lan-e2e       # 对正在运行的 build/TaskPulse.app 使用 dns-sd 和 curl 做端到端验证
```

## 已知限制

- Mac 局域网服务使用明文 HTTP，请仅在可信局域网内使用；配对码具备限速保护，Token 可随时重置吊销，且接口严格只读。
- 手表通过 `URLSession` 直连 Mac 的局域网地址；连不上 Mac 时会自动回退显示 iPhone 最近一次同步的数据并注明更新时间。
- iPhone 应用仅在前台时主动刷新；切到后台后，手表显示的数据会停留在最近一次推送的状态。
- 表盘复杂功能（WidgetKit）与锁屏实时活动（Live Activities）暂未实现。
