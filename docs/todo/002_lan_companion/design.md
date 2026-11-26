# 002 iPhone 与 Apple Watch 在局域网内查看 Mac 上的任务

**目标**　离开电脑时，看一眼 iPhone 或 Apple Watch 就知道 Mac 上有几项任务在跑、哪项在等你确认、各跑了多久。口径与 001 相同：只显示 Mac 实际读到的数据，不估算进度。负责人原话：「完成 iwatch 和 iPhone 端的开发，在局域网下可以生态支持」。

**完成信号**　iPhone 与 Mac 连同一 Wi-Fi。iPhone 应用列出这台 Mac，输入 Mac 面板底部的 6 位配对码后，显示的任务数、等待项和耗时与 Mac 面板一致，耗时每秒走动。Mac 上一项任务结束后，iPhone 在 2 秒内更新。手表不需要输入配对码，打开就能看到总数、等待数和每项的标题与耗时。

**起步计划**　先在 Mac 应用里加只读的局域网服务（Bonjour 广播加 HTTP JSON 接口，用配对码换 token），并用本机能跑的检查验证配对、限速和字段口径。再写 iPhone 与手表共用的客户端包，在本机用它对真实服务做回环和 Bonjour 实测。最后写 iPhone 和手表的 SwiftUI 界面及 XcodeGen 工程。本机没有 Xcode，界面部分等装好 Xcode 后再编译和装机。

## 结构

```
Mac TaskPulse.app ──Monitor 每 2 秒的快照──▶ LANServer（Network.framework）
   │  Bonjour _taskpulse._tcp，端口优先 47821
   ▼
iPhone 应用 ──Bonjour 发现，配对，SSE 实时更新──▶ Mac
   │  WatchConnectivity：配对记录 + 最新快照
   ▼
Apple Watch 应用 ──用 iPhone 同步的 token 直连 Mac（每 5 秒）；不通时显示 iPhone 推送的副本
```

| 部分 | 位置 | 说明 |
| --- | --- | --- |
| 局域网服务 | `Sources/TaskPulseLAN/`（`LANServer`、`PairingAuthority`、`HTTP`、`LocalNetwork`） | 独立目标，便于检查程序直接调用。不另起采集，只转发 Monitor 的快照 |
| 应用接入 | `Sources/TaskPulse/LANService.swift`、`PairingFooter.swift`；`TaskPulseApp.swift` 的 AppDelegate 中加了 4 行，`PanelView.swift` 的 footer 中加了 1 行 | 面板底部显示配对码和重置按钮 |
| 共享客户端包 | `Apple/TaskPulseKit/` | 协议模型、Bonjour 发现、配对与钥匙串、轮询和 SSE、耗时格式、活动拆分。Mac 端也依赖它，保证两端使用同一份模型 |
| iPhone 与手表 | `Apple/TaskPulseiOS/`、`Apple/TaskPulseWatch/`、`Apple/Shared/`、`Apple/project.yml` | 安装步骤见 [Apple/README.md](../../../Apple/README.md) |

## 协议（版本 1）

服务只读，基于 HTTP/1.1，返回 JSON。每次请求后关闭连接，事件流除外。

| 接口 | 鉴权 | 返回 |
| --- | --- | --- |
| `GET /v1/info` | 无 | `{version, name, id}`。`id` 是 Mac 首次启动时生成的随机 id，保存在偏好设置中 |
| `POST /v1/pair`，正文为 `{code, device}` | 配对码 | 200 返回 `{token, serverId, name}`；配对码错误返回 401 `pairing_code_invalid`；尝试过多返回 429 `rate_limited`，带 `Retry-After` 头 |
| `GET /v1/snapshot` | `Authorization: Bearer <token>` | 见下方说明；首轮采集完成前返回 503 `not_ready` |
| `GET /v1/stream` | 同上 | Server-Sent Events：连接后立即推送一条 `event: snapshot`，此后 Mac 快照每变化一次推送一条；每 10 秒发一行 `: ping` 心跳 |
| 其他路径或方法 | | 404，或 405 并带 `Allow` 头。服务不提供任何写操作 |

快照与 `TaskPulse --snapshot` 口径相同：`{version, macName, count, waitingCount, sessionsReadable, serverTime, tasks: [{id, agent, title, source, hosting, cwd, activity, waiting, startedAt, lastEventAt, orphanReasons}]}`。

- 会话记录不可读时，`count` 为 `null`，表示数量未知，不是 0。
- `cwd` 只给目录名。标题、活动和原因文字里出现的家目录路径写成 `~`。
- 不返回 `pid`、`controls` 和异常中断区。远程操作留作后续，需要负责人另行确认。
- `agent` 取值为 `codex` 或 `claude`，对应 003 的契约。`orphanReasons` 对应 004 的契约，手机和手表据此显示「可能被遗忘」。
- `serverTime` 是 Mac 写出响应时的时钟。客户端用它抵消设备之间的时钟差，耗时才不会因为手机时钟快几秒而跳动。

Bonjour 服务类型为 `_taskpulse._tcp`，实例名是 Mac 的电脑名。TXT 记录为 `v=1`、`name=<Mac 名称>`、`id=<服务器 id>`。端口优先使用 47821（可用环境变量 `TASKPULSE_LAN_PORT` 改），被占用时随机分配，实际端口由 Bonjour 告知客户端。如果不想开这项服务，执行 `defaults write local.taskpulse lanEnabled -bool false`。

## 安全

- **配对码**　首次启动时生成 6 位数字，用系统的密码学随机数，保存在 `UserDefaults` 的 `lanPairingCode` 中，Mac 重启后不变，方便 iPhone 随时配对。面板底部的重置按钮会换一个新码，并**吊销所有已配对设备**。
- **token**　256 位随机数，base64url 编码后共 43 个字符。Mac 只保存它的 SHA-256 摘要，最多保留 16 个，超出时淘汰最早的。
- **限速**　每 60 秒内最多允许 5 次错误配对，所有来源合计，换地址也不能多试。限速期间即使输入正确的码也不比对，直接返回 429。6 位码按这个速度平均需要两个多月才能试中，而且随时可以重置。
- **只接受局域网**　连接建立时和路由时各检查一次对方地址，只放行本机回环、10/8、172.16/12、192.168/16、169.254/16、IPv6 链路本地（fe80::/10）和唯一本地地址（fc00::/7），其余直接断开（包括 100.64/10 的 CGNAT 和公网地址）。不开点对点网络。
- **资源上限**　最多同时 32 个连接、8 条事件流；请求头不超过 16 KB，正文不超过 4 KB，不接受分块传输；10 秒内没收完请求就断开。响应带 `Cache-Control: no-store`。
- **不加密**　服务只提供 HTTP。同一局域网内能抓包的人可以看到任务标题和 token。考虑到接口全部只读、token 可以吊销，首版接受这个风险。如果以后要加 TLS，需要先确定证书固定的方案，并放进配对流程。
- iPhone 把配对记录（含 token）存在钥匙串，访问级别为「首次解锁后、仅本设备」。手表只通过 WatchConnectivity 从 iPhone 收到配对记录，不在网络上明文分享。

## 界面

沿用 Mac 的「午夜」主题，色值抄自 Mac 的 Theme，见 `Apple/Shared/MidnightTheme.swift`：近黑偏蓝的底色、白色低透明度的卡片和细描边。薄荷青表示在跑，香槟金表示等你确认。

- **Mac 面板**　底部分隔线下多一行小字：「手机/手表配对码 123 456」，旁边是重置按钮，鼠标悬停时提示「换一个配对码，已配对的手机和手表需要重新配对」。服务启动失败时这一行改为「手机/手表连接未启动：端口不可用」。
- **iPhone 首次使用**　列出局域网内发现的 Mac。点一台后弹出 6 格配对码输入，输满 6 位自动提交，支持系统的验证码自动填充。找不到 Mac 时可以展开「手动输入地址」。没有本地网络权限时，提示用户去哪里打开。
- **iPhone 任务页**
  - 顶部显示大号任务数和「项任务进行中」，有等待时加香槟金的「N 项等你确认」；环境光随状态变色，与 Mac 一致。
  - 每项一张卡片：来源图标和状态点、标题、「Codex/Claude · 目录 · 来源」、右侧大号耗时（每秒走动）、活动行（图标、动词、等宽命令胶囊、「N 分钟无新记录」）。等待项用香槟金描边和底色，置顶，并注明「回到 Mac 的终端窗口确认后继续」。被 004 标为可能被遗忘的任务，加一行「可能被遗忘：原因」。
  - 状态：空状态显示「此刻很安静」；Mac 会话记录不可读时，计数显示「?」并说明原因；Mac 连不上时，列表变暗，耗时停在最后一次更新的时刻，顶部显示「Mac 暂时连不上 · 最后更新 N 秒前」；配对失效时显示香槟金的「配对已失效」卡片和「重新配对」按钮。支持下拉刷新。右上角菜单里可以取消配对。
  - Mac 的 IP 变了时，Bonjour 仍按服务器 id 认得这台 Mac，iPhone 会自动更新地址。
- **手表**　顶部显示大号总数，下面是「N 项等你确认」。每项一行：标题（最多两行）、耗时、Codex/Claude；等待项用香槟金底色并写「等你确认」。底部说明数据来自「直连 Mac」还是「经由 iPhone」，以及最后更新时间。数据旧了就变暗并停住耗时。没配对时提示到 iPhone 上配对。

## 验收

| 场景 | 预期 | 本机能否验证 |
| --- | --- | --- |
| `make check` 的局域网部分 | 配对成功与失败、限速、无 token 和伪造 token 被拒、重置后旧 token 失效、字段齐全、cwd 只给目录名、无家目录路径、无 pid 和 controls、首轮采集前返回 503、事件流推送变化、非局域网来源返回 403、写操作返回 405 | 能，已通过 |
| `make lan-check` | 用共享包的 `MacBrowser` 经 Bonjour 发现服务，解析出局域网 IP，再用这个地址配对 | 能，已通过 |
| `make lan-e2e` | 对正在运行的 app：`dns-sd` 能发现，curl 走 Mac 的局域网 IP 完成配对，取到快照和事件流，计数与 `--snapshot` 一致 | 能，已通过 |
| iPhone 同 Wi-Fi 下发现 Mac、配对、显示列表，任务结束 2 秒内更新 | | 需要 Xcode 和真机 |
| Mac 上重置配对码 | iPhone 显示「配对已失效」 | 服务端已验证，界面需要真机 |
| 关掉 Mac 的 TaskPulse | iPhone 列表变暗，显示「最后更新」 | 需要真机 |
| 手表打开 | 不输配对码就能看到与 iPhone 一致的总数和等待项 | 需要真机 |

## 后续（本期未做）

- **表盘复杂功能和小组件（WidgetKit）**：显示任务数，有等待时显示举手图标。需要再加一个小组件扩展目标、App Group 共享数据，并安排时间线刷新。没有真机无法验证刷新频率和耗电，所以留到下期。**接受，不做**：要新增扩展目标和 App Group，并改动 iPhone 与手表工程；本机没有 Xcode 和真机，无法验证刷新频率和耗电。目前没有在途需求跟进。
- **iPhone 锁屏实时活动**：需要 ActivityKit 和后台刷新。后台的局域网请求受系统限制，要先在真机上验证可行性。**接受，不做**：本机没有真机，可行性无法先行验证；目前没有在途需求跟进。
- **TLS 或证书固定**：见「安全」一节。**接受，不做**：接口全部只读、token 可以吊销，首版接受明文传输的风险；要加 TLS 须先定证书固定方案并改配对流程和手机端。目前没有在途需求跟进。
- **远程操作**（中断、结束任务）：需要负责人另行确认。**接受，不做**：这会放开局域网写操作（目前写请求返回 405），且须满足 004 的二次确认和操作日志规则；负责人确认前不做。
- 在 Mac 面板上列出已配对的设备，并能单独吊销某一台。**接受，不做**：Mac 只保存 token 的摘要，没有设备名，单台吊销要改协议和面板；目前可用重置配对码一次吊销所有设备。目前没有在途需求跟进。

## 进展

- 2026-11-22　立项并完成首版实现（Claude 子会话）。内容：
  - Mac 端：新增 `TaskPulseLAN` 目标，实现局域网服务、配对、限速、地址过滤和快照映射。应用里加了 `LANService` 和 `PairingFooter`。Mac 的 `scripts/Info.plist` 补了 `NSLocalNetworkUsageDescription` 和 `NSBonjourServices`。
  - 共享包 `Apple/TaskPulseKit`。
  - iPhone 与手表源码，以及 `project.yml`。
  - Makefile 新增 `kit-check`、`lan-check`、`lan-e2e`。`check` 和 `lint` 也会构建共享包。
- 2026-11-22　开发中途按指挥会话的通知接入新契约：快照加入 `agent` 和 `orphanReasons`，不暴露 `pid` 和 `controls`。配对码按要求做成独立视图 `PairingFooter.swift`，`PanelView` 里只插一行调用。
- 2026-11-22　本机验证：
  - `make lint` 通过。
  - `make check`：共享包 24 项检查通过，`taskpulse-check` 共 175 项通过，其中局域网部分 43 项，另有 workflow 检查。
  - `make lan-check` 共 178 项通过。Bonjour 发现后解析到 `http://192.168.31.68:<随机端口>`。
  - `make app` 后重启应用。应用监听 `*:47821`；`dns-sd -L` 显示 TXT 记录为 `id=… v=1 name=Z7的MacBook Pro`，地址为 `Z7MacBook-Pro.local.:47821`。
  - `make lan-e2e` 全部通过：经 192.168.31.68 配对后取到 3 项任务，与 `--snapshot` 一致；事件流立即推送了快照。
  - 应用常驻 CPU 约 0.3%。
  - 未验证：iPhone 和手表的界面没有编译，本机只有命令行工具。面板底部配对码这一行没有截图，本进程没有屏幕录制权限。
