# One command per check a reviewer reruns. `make ios-build` and `make ios-test`
# generate the project first, so a clean checkout works.

SIM_NAME ?= iPhone 17e
SIM ?= platform=iOS Simulator,name=$(SIM_NAME)
PROJECT = WeCooked.xcodeproj
SCHEME = WeCooked
# Where the UI tests write screenshots; the check points it under build/ so it never
# touches the committed ones.
SCREENSHOT_DIR ?= $(CURDIR)/docs/port/screenshots

.PHONY: check check-fast server-deploy page-probe ios-generate ios-build ios-test ios-ui-test ios-ui-test-unit5 ios-ui-test-unit6 ios-ui-test-unit7 ios-ui-test-unit8 ios-ui-test-unit9 ios-export ios-upload ios-ship-dry-run kit-test server-test

# Every check goes through scripts/check.sh; these are shortcuts. PART=server limits it.
check:
	scripts/check.sh $(if $(PART),--part $(PART))

check-fast:
	scripts/check.sh --fast $(if $(PART),--part $(PART))

ios-generate:
	xcodegen generate

ios-build: ios-generate
	xcodebuild build -project $(PROJECT) -scheme $(SCHEME) -destination '$(SIM)' | tail -20

# The app and package tests on a simulator, minus the UI tests: the shared check stage
# (ios.conf pins the simulator). scripts/check.sh --part ios also runs the UI suites.
ios-test:
	$(HOME)/Projects/skills/scripts/ios/check.sh

# Needs the dev server on :5173 with seeded recipes. Screenshots land in
# docs/port/screenshots: xcodebuild passes TEST_RUNNER_-prefixed variables from
# its own environment (not build settings) to the runner, prefix stripped.
# Units 5 to 9 need prep or an appearance switch, so each has its own target below.
ios-ui-test: ios-generate
	set -o pipefail; TEST_RUNNER_WC_SCREENSHOT_DIR=$(SCREENSHOT_DIR) \
		xcodebuild test -project $(PROJECT) -scheme $(SCHEME) -destination '$(SIM)' \
		-only-testing:WeCookedUITests $(foreach n,5 6 7 8 9,-skip-testing:WeCookedUITests/Unit$(n)Tests) | tail -40

# Unit 5's variation tests, each after its forged server state: spends up to 5 Claude calls.
ios-ui-test-unit5: ios-generate
	SIM='$(SIM)' SCREENSHOT_DIR='$(SCREENSHOT_DIR)' WeCookedUITests/run-unit5.sh

# Free by default; WC_CLAUDE=1 make ios-ui-test-unit6 adds the tests that spend Claude calls.
ios-ui-test-unit6: ios-generate
	SIM='$(SIM)' SCREENSHOT_DIR='$(SCREENSHOT_DIR)' WeCookedUITests/run-unit6.sh

# Free; each test runs after unit7-prep.mjs forges its trash state.
ios-ui-test-unit7: ios-generate
	SIM='$(SIM)' SCREENSHOT_DIR='$(SCREENSHOT_DIR)' WeCookedUITests/run-unit7.sh

# Free; each test runs after unit9-prep.mjs seeds a choosing generation.
ios-ui-test-unit9: ios-generate
	SIM='$(SIM)' SCREENSHOT_DIR='$(SCREENSHOT_DIR)' WeCookedUITests/run-unit9.sh

# Free and needs no prep. Runs twice, the simulator switched to light and then
# to dark, because iOS apps follow the phone and ignore launch arguments for it.
unit8 = TEST_RUNNER_WC_SCREENSHOT_DIR=$(SCREENSHOT_DIR) \
	xcodebuild test -project $(PROJECT) -scheme $(SCHEME) -destination '$(SIM)' $(1) 2>&1 \
	| grep -E "Test Case|error:|XCTAssert|Executed|\*\* TEST" | tail -60

ios-ui-test-unit8: ios-generate
	xcrun simctl bootstatus '$(SIM_NAME)' -b >/dev/null
	xcrun simctl ui '$(SIM_NAME)' appearance light
	set -o pipefail; $(call unit8,-only-testing:WeCookedUITests/Unit8Tests -skip-testing:WeCookedUITests/Unit8Tests/testRow69Dark)
	xcrun simctl ui '$(SIM_NAME)' appearance dark
	set -o pipefail; TEST_RUNNER_WC_APPEARANCE=dark $(call unit8,-only-testing:WeCookedUITests/Unit8Tests/testRow69Dark); \
		status=$$?; xcrun simctl ui '$(SIM_NAME)' appearance light; exit $$status

# TestFlight through the shared ship script (scripts/ios-export.sh wraps it; settings in
# ios.conf). The build number is the UTC time at archive, never committed. ios-upload
# refuses a dirty tree, a HEAD that is not origin/main, or a failing scripts/check.sh.
# NOTES=path/to/file sets the What to Test text; without it, the commit subjects since
# the previous tag. ios-ship-dry-run verifies credentials and checkout and changes nothing.
ios-export:
	scripts/ios-export.sh --no-upload

ios-upload:
	scripts/ios-export.sh $(if $(NOTES),--notes-file $(NOTES))

ios-ship-dry-run:
	scripts/ios-export.sh --dry-run

kit-test:
	cd WeCookedKit && swift test

server-test:
	cd server && npm test

# The only way to deploy: refuses a dirty tree, a HEAD that is not origin/main, or a failing
# server check, then runs fly deploy labelled with the commit. See scripts/server-deploy.sh.
server-deploy:
	scripts/server-deploy.sh

# The proof behind ADR-041: what a real WebKit at home gets from a recipe page.
# Pass URLs; prints status, JSON-LD Recipe, og:description and text length.
page-probe:
	mkdir -p build && swiftc -O scripts/page-probe.swift -o build/page-probe
	build/page-probe $(URLS)
