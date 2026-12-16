# Changelog

All notable changes to TaskPulse are documented in this file.

## [0.3.2] - 2026-12-16

### Added
- **Provider Quota Dashboard (`U`)**: Unified overview of Codex, Claude Code (via statusline cache), Antigravity (`agy usage --json`), and optional CodexBar shared local usage, with opt-in online refresh and reset countdowns.
- **Expanded Execution Session View & Interactive Reply**: Categorized step timeline, live ECG pulse waveform, and quick reply helper (direct terminal send or copy-and-handoff to client).
- **Panel Search & Attention Filter**: Real-time search (`/` or `⌘F`) across title, directory, activity, source, agent, and orphan reasons, plus one-click "Needs Attention" filter.
- **Read-Only Session Console Filters**: Filter transcript entries by kind (input, reply, tool, output, status) and case-insensitive keyword search with zero extra disk reads.
- **Four-Category macOS Notifications**: Independent toggles for Waiting for Confirmation, Possibly Forgotten, Turn Completed, and Interrupted, with click-to-focus support.
- **Antigravity Monitoring**: Automatic detection of Google Antigravity Desktop and CLI (`agy`) sessions, subagents, waiting/canceling states, and 10-minute interrupted tracking.

### Changed
- Hardened session log parsing, concurrent file rewrite recovery, Claude statusline installer backup/safety checks, and pre-action PID/turn verification.
- Cleaned up repository layout, test artifacts, and open-source documentation (`README.md`, `README.en.md`, `LICENSE`, `CONTRIBUTING.md`, `docs/architecture.md`).

## [0.2.0] - 2026-11-27

### Added
- Three-column macOS dark glass panel for Codex, Claude Code, and Antigravity with collapsible subagent groups and live system resource strip (CPU, GPU, Memory, Disk).
- Safe task controls (`⌘.` interrupt turn, `⌘⌫` terminate process, `⌘O` reveal window) with double confirmation and audit logging.
- Read-only LAN companion service (Bonjour + HTTP + SSE) and shared `TaskPulseKit` package for iPhone and Apple Watch.

## [0.1.0] - 2026-11-22

### Added
- Initial macOS menu bar monitor for local Codex tasks with live running count, waiting indicator, and `--snapshot` JSON output.
