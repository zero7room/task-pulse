.PHONY: check app run install snapshot lint kit-check lan-check lan-e2e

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
	mkdir -p build/TaskPulse.app/Contents/MacOS
	cp .build/release/TaskPulse build/TaskPulse.app/Contents/MacOS/TaskPulse
	cp scripts/Info.plist build/TaskPulse.app/Contents/Info.plist
	codesign --force --sign - build/TaskPulse.app

run: app
	open build/TaskPulse.app

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(HOME)/Applications/TaskPulse.app"
	cp -R build/TaskPulse.app "$(HOME)/Applications/TaskPulse.app"

snapshot:
	@swift build --product TaskPulse >&2
	@.build/debug/TaskPulse --snapshot
