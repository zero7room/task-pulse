.PHONY: check app run install snapshot lint kit-check lan-check lan-e2e clean

APP_BUNDLE ?= build/TaskPulse.app

check: kit-check
	swift build
	.build/debug/taskpulse-check
	python3 scripts/check-workflow.py

lint:
	swift build -Xswiftc -warnings-as-errors
	swift build --package-path Apple/TaskPulseKit -Xswiftc -warnings-as-errors

# 002: shared iPhone/Watch client package (macOS target; iOS and watchOS need Xcode).
kit-check:
	swift build --package-path Apple/TaskPulseKit
	Apple/TaskPulseKit/.build/debug/taskpulsekit-check

# 002: everything in check plus Bonjour advertising, discovery and pairing over the LAN address.
lan-check:
	swift build
	.build/debug/taskpulse-check --bonjour

# 002: dns-sd and curl against the running build/TaskPulse.app.
lan-e2e:
	scripts/lan-e2e.sh

app:
	swift build -c release --product TaskPulse
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS" "$(APP_BUNDLE)/Contents/Resources"
	cp .build/release/TaskPulse "$(APP_BUNDLE)/Contents/MacOS/TaskPulse"
	cp scripts/Info.plist "$(APP_BUNDLE)/Contents/Info.plist"
	cp scripts/claude-statusline.py "$(APP_BUNDLE)/Contents/Resources/claude-statusline.py"
	codesign --force --sign - "$(APP_BUNDLE)"

run: app
	open build/TaskPulse.app

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(HOME)/Applications/TaskPulse.app"
	cp -R build/TaskPulse.app "$(HOME)/Applications/TaskPulse.app"

snapshot:
	@swift build --product TaskPulse >&2
	@.build/debug/TaskPulse --snapshot

clean:
	rm -rf .build Apple/TaskPulseKit/.build build
