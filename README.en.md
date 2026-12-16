# TaskPulse

<p align="center">
  <strong>A native macOS menu bar mission control for AI coding agents</strong><br />
  Monitor <strong>Codex</strong>, <strong>Claude Code</strong>, and <strong>Antigravity</strong> sessions, subagents, context usage, provider quotas, and system resources at a glance.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" />
  <img alt="Swift 5.9+" src="https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white" />
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/Dependencies-Zero-2EA44F" />
  <img alt="License: MIT" src="https://img.shields.io/badge/License-MIT-blue.svg" />
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong> · <a href="Apple/README.md">iPhone / Apple Watch Companion</a> · <a href="docs/architecture.md">Architecture &amp; Protocol</a> · <a href="CONTRIBUTING.md">Contributing</a>
</p>

---

Running multiple Codex, Claude Code, and Antigravity sessions in parallel on one Mac makes it easy to lose track of which terminal is waiting for approval, which background agent has gone silent, or which provider window is running low.

**TaskPulse** is a lightweight, zero-dependency native macOS menu bar app built with SwiftUI and AppKit. It collects live status strictly read-only, organizes active main sessions and subagents in a three-column floating glass panel, and ships with restrained macOS notifications, guarded task controls, a provider quota overview, and an optional read-only iPhone / Apple Watch LAN companion.

<p align="center">
  <img src="docs/assets/board.png" alt="TaskPulse three-column task board and system metrics" width="900" />
</p>

<details>
<summary>More screenshots (Session detail timeline &amp; Provider quota dashboard)</summary>
<p align="center">
  <img src="docs/assets/detail.png" alt="TaskPulse session detail and execution timeline" width="900" />
  <br /><br />
  <img src="docs/assets/quotas.png" alt="TaskPulse provider quota dashboard" width="900" />
</p>
</details>

## Key Features

- **Three-Column Multi-Agent Board**: Dedicated columns for **Codex**, **Claude Code**, and **Antigravity**, with collapsible subagent groups, live search (`/` or `⌘F`), and a one-click **Needs Attention** filter.
- **Menu Bar Pulse & Global Hotkey**: Shows the live running task count in the menu bar and switches to a raised hand icon whenever any task waits for confirmation. Toggle anytime with `⌃⌥⌘T` without stealing focus from your active app.
- **Execution Details & Read-Only Console (`T`)**: Inspect categorized execution steps, context window progress, recent event recency, and a live read-only transcript viewer with kind filters and keyword search — or mirror the live Terminal.app / iTerm2 tab directly.
- **Provider Quota Overview (`U`)**: Local-first quota dashboard for Codex, Claude Code (via statusline cache), Antigravity (`agy usage --json`), and optional [CodexBar](https://github.com/steipete/CodexBar/blob/main/docs/cli.md#ssh-sessions-macos) shared usage. Online refresh is opt-in; credentials and browser cookies are never touched.
- **Four-Category System Notifications**: Independent toggles for **Waiting for Confirmation**, **Possibly Forgotten**, **Turn Completed**, and **Interrupted**. Baseline-aware on launch (no historical spam) and click-to-focus directly into the relevant task.
- **Live System Metrics**: Samples CPU, GPU, memory pressure, and disk free space / read-write throughput every 2 seconds while the panel is open, and pauses immediately when hidden.
- **Guarded Task Controls & Audit Log**: Interrupt turns (`⌘.`), terminate runaway processes (`⌘⌫`), or jump to client windows (`⌘O`). Enforces double confirmation, refuses to kill shared hosts (Desktop apps / app-server daemon), verifies PID birth time against PID reuse, and logs every action to `~/Library/Logs/TaskPulse/actions.log`.
- **iPhone & Apple Watch LAN Companion**: Read-only local HTTP/SSE service with Bonjour (`_taskpulse._tcp`), 6-digit pairing code, rate limiting, and instant token revocation.

## Requirements

- **macOS 14.0 (Sonoma) or newer**
- **Xcode Command Line Tools** (Swift 5.9+; install with `xcode-select --install`)
- **Zero external dependencies** — only Apple system frameworks
- **Optional (iOS / watchOS companion)**: Xcode 16+ and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (see [Apple/README.md](Apple/README.md))

## Installation & Quick Start

### Build and Run

```sh
git clone https://github.com/zero7room/task-pulse.git
cd task-pulse
make run
```

This compiles a release build, bundles `build/TaskPulse.app`, signs it locally, and opens it.

### Install to `~/Applications`

```sh
make install
```

Then launch `TaskPulse` from `~/Applications` or Spotlight. To launch at login, add `~/Applications/TaskPulse.app` under **System Settings › General › Login Items**.

> **Note**: macOS system notifications require running the packaged `TaskPulse.app` (`make run` or `make install`). Running the raw executable or `--snapshot` does not send notifications.

### Optional: Claude Code StatusLine Integration

To display exact Claude Code context percentages and quota windows reported by Claude's statusline hook, run:

```sh
/usr/bin/python3 ~/Applications/TaskPulse.app/Contents/Resources/claude-statusline.py --install
```

(Or point to `build/TaskPulse.app/Contents/Resources/claude-statusline.py` if running from the repository.)

The installer creates a private backup of `~/.claude/settings.json` before modifying it and forwards stdin untouched to any existing statusline command.

### CLI Snapshot & Preview Mode

```sh
# Print current task snapshot as formatted JSON
make snapshot

# Preview the live panel with sample tasks (no real processes affected)
TASKPULSE_UI_DEMO=1 .build/debug/TaskPulse

# Render static PNG previews of all UI states
.build/debug/TaskPulse --render-preview build/preview
```

### Uninstall

1. Right-click the TaskPulse menu bar icon and choose **Quit**.
2. Remove the app bundle: `rm -rf ~/Applications/TaskPulse.app`.
3. Optionally remove local preferences, cache, and logs:
   ```sh
   defaults delete local.taskpulse
   rm -rf ~/Library/Caches/local.taskpulse ~/Library/Logs/TaskPulse
   ```

## Keyboard Shortcuts

| Shortcut | Scope | Action |
| --- | --- | --- |
| `⌃⌥⌘T` | Global | Show or hide the TaskPulse panel |
| `←` / `→` | Board | Move between Codex / Claude Code / Antigravity columns |
| `↑` / `↓` | Board | Select previous / next task in the active column |
| `↩` or `Space` | Board | Open detail view for the selected task |
| `/` or `⌘F` | Board | Focus live search field |
| `U` | Board | Open Provider Quota dashboard |
| `T` | Detail | Open read-only session console |
| `⌘.` | Row / Detail | Interrupt current turn (where supported) |
| `⌘⌫` | Row / Detail | Open terminate confirmation |
| `⌘↩` | Confirm | Confirm termination |
| `⌘O` | Row / Detail | Reveal task in its host client window |
| `Esc` | Anywhere | Step back: Console → Confirm → Detail / Quotas → Clear Filter → Hide Panel |

## Privacy & Safety Design

- **Read-Only Collection**: TaskPulse never writes to Codex, Claude Code, or Antigravity session files or databases.
- **Offline by Default, Zero Telemetry**: No analytics, no remote servers. Optional online quota refresh is disabled by default and only invokes already signed-in local clients when enabled.
- **Strict Process Safeguards**: Task controls never signal shared hosts (desktop apps or `app-server` daemons), require current-user process ownership, verify exact PID + process start time to prevent PID reuse accidents, require explicit double confirmation for termination, and append every attempt to `~/Library/Logs/TaskPulse/actions.log`.
- **LAN Privacy**: The LAN companion service is strictly read-only, rejects non-LAN addresses (`403`), hides PIDs, controls, quotas, and full home directory paths, and can be disabled anytime with:
  ```sh
  defaults write local.taskpulse lanEnabled -bool false
  ```

## Development & Verification

```sh
make check       # Run TaskPulseKit checks, taskpulse-check suite, and workflow checks
make lint        # Strict build with -warnings-as-errors
make app         # Build and ad-hoc sign build/TaskPulse.app
make lan-check   # Run Bonjour advertising, discovery, and pairing checks
make lan-e2e     # End-to-end dns-sd + curl check against running build/TaskPulse.app
make clean       # Clean .build/ and build/ artifacts
```

See [docs/architecture.md](docs/architecture.md) and [CONTRIBUTING.md](CONTRIBUTING.md) for architecture details and contribution guidelines.

## License

Released under the [MIT License](LICENSE).
