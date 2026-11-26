// DaemonClient now lives in TaskPulseCore (Sources/TaskPulseCore/DaemonClient.swift) so that
// taskpulse-check can drive it against a fake daemon with short, injected timeouts.
// This file is kept because scripts/check-workflow.py compiles it by name with Collector.swift.
