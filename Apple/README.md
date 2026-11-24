# TaskPulse 的 iPhone 和 Apple Watch 端

在同一局域网内查看 Mac 上 TaskPulse 看到的任务。协议、安全措施和验收方式见 [需求 002](../docs/todo/002_lan_companion/design.md)。

| 目录 | 内容 | 状态 |
| --- | --- | --- |
| `TaskPulseKit/` | 共享 Swift 包：协议模型、Bonjour 发现、配对与钥匙串、轮询和 SSE 客户端、耗时格式 | 本机 `swift build` 通过，`taskpulsekit-check` 全部通过（macOS 目标） |
| `TaskPulseiOS/` | iPhone 应用（SwiftUI） | 源码已写完，**未编译** |
| `TaskPulseWatch/` | 独立 watchOS 应用（SwiftUI） | 源码已写完，**未编译** |
| `Shared/` | 两端共用的「午夜」配色和每秒走动的耗时 | 未编译 |
| `project.yml` | XcodeGen 工程描述 | 未用 xcodegen 生成过 |

## 装到 iPhone 和手表上

1. 从 App Store 安装 Xcode（16 或更新），打开一次，装好 iOS 和 watchOS 平台组件。然后执行 `sudo xcode-select -s /Applications/Xcode.app`。
2. 安装 XcodeGen：`brew install xcodegen`。
3. 生成工程：
   ```sh
   cd Apple
   xcodegen
   open TaskPulseMobile.xcodeproj
   ```
4. 签名：在 Xcode 中分别选中 `TaskPulse` 和 `TaskPulseWatch` 两个目标，在「Signing & Capabilities」里选你的开发团队。免费 Apple ID 也可以，但装上的应用 7 天后会过期。如果提示 Bundle ID 已被占用，把 `project.yml` 里的 `local.taskpulse.ios` 换成你自己的前缀，例如 `com.yourname.taskpulse`。手表的 ID 必须以 iPhone 的 ID 开头，后面加 `.watchkitapp`。改完重新执行 `xcodegen`。
5. 用数据线连接 iPhone，在 iPhone 上打开「设置 › 隐私与安全性 › 开发者模式」。选择 `TaskPulse` 方案和你的 iPhone，然后点运行。手表应用会随 iPhone 应用一起安装；也可以在 iPhone 的 Watch 应用里手动安装。手表同样需要打开开发者模式。
6. 第一次打开 iPhone 应用时，系统会询问本地网络权限，请选「允许」。如果之前点了拒绝，到「设置 › 隐私与安全性 › 本地网络」重新打开。

## 使用

- Mac：运行 TaskPulse（`make run`）。面板底部会显示「手机/手表配对码 123 456」。
- iPhone：应用会列出同一 Wi-Fi 下的 Mac。点一台 Mac，输入配对码。如果列表里找不到，点「手动输入地址」，填 Mac 的 IP（`ipconfig getifaddr en0`）和端口 47821。
- 手表：iPhone 配对完成后，手表会自动收到配对信息，不需要在手表上输入配对码。
- 在 Mac 面板上点配对码旁的循环箭头，会换一个配对码，并让所有已配对的设备失效。

## 没有 Xcode 时能验证到哪一步

```sh
make kit-check     # 构建共享包，运行 taskpulsekit-check
make check         # 运行 Mac 端检查，包含局域网服务和共享包客户端之间的真实回环通信
make lan-check     # 在上一步基础上，再验证 Bonjour 广播、发现、解析地址和配对
make lan-e2e       # 对正在运行的 build/TaskPulse.app 用 dns-sd 和 curl 做端到端验证
```

## 已知限制

- Mac 只提供 HTTP，不加密。局域网内能抓包的人可以看到任务标题和 token。配对码限速，token 可以通过重置吊销，接口全部只读。
- 手表通过 URLSession 直连 Mac 的局域网地址。手表在连接 iPhone 时，网络请求可能经 iPhone 转发，这时能否访问局域网地址取决于系统，尚未在真机上验证。连不上 Mac 时，手表会改为显示 iPhone 最近一次推送的数据，并注明更新时间。
- iPhone 应用只在前台时刷新；切到后台后，手表上的数据会停在最后一次推送的状态。
- 表盘复杂功能（WidgetKit）和锁屏实时活动还没有做，见需求文档中的「后续」。
